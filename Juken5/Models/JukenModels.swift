import Foundation
import CoreTransferable
import UniformTypeIdentifiers

/// Ekspor CSV malas (lazy): tidak pernah memformat ribuan baris atau menulis file ke disk saat View.body dirender,
/// melainkan hanya dijalankan saat pengguna benar-benar menekan tombol Bagikan CSV.
struct LazyCSVExport: Transferable {
    enum Payload {
        case map(JukenMapData)
        case log(DataLogSession)
        case autoTune(AutoTuneEngine, JukenMapData)
    }

    let fileName: String
    let payload: Payload

    static func forMap(_ map: JukenMapData) -> LazyCSVExport {
        LazyCSVExport(fileName: map.name, payload: .map(map))
    }

    static func forLog(_ session: DataLogSession) -> LazyCSVExport {
        LazyCSVExport(fileName: session.id, payload: .log(session))
    }

    static func forAutoTune(engine: AutoTuneEngine, ecuMap: JukenMapData) -> LazyCSVExport {
        LazyCSVExport(fileName: "AutoTune_\(ecuMap.ecuModelName)", payload: .autoTune(engine, ecuMap))
    }

    private func buildCSVString() -> String {
        switch payload {
        case .map(let map):
            return JukenBinaryCodec.exportSpreadsheetCSV(map)
        case .log(let session):
            return session.csvText
        case .autoTune(let engine, let ecuMap):
            return engine.exportCSV(for: ecuMap)
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { item in
            let safe = item.fileName
                .replacingOccurrences(of: " ", with: "_")
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = safe.isEmpty ? "Juken_Export" : safe
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(finalName).csv")
            if let data = item.buildCSVString().data(using: .utf8) {
                try data.write(to: url, options: .atomic)
            }
            return SentTransferredFile(url)
        }
    }
}

/// Pemformat desimal integer murni tanpa overhead bridging Objective-C String(format:)
/// sehingga redraw Canvas 1.281 sel & ekspor CSV berjalan sangat ringan.
enum JukenFormat {
    static func fixed1(_ v: Double) -> String {
        let t = Int((v * 10.0).rounded())
        if t < 0 {
            let a = abs(t)
            return "-\(a / 10).\(a % 10)"
        }
        return "\(t / 10).\(t % 10)"
    }

    static func fixed2(_ v: Double) -> String {
        let h = Int((v * 100.0).rounded())
        let a = abs(h)
        let whole = a / 100
        let frac = a % 100
        let fracStr = frac < 10 ? "0\(frac)" : "\(frac)"
        return h < 0 ? "-\(whole).\(fracStr)" : "\(whole).\(fracStr)"
    }
}

struct MapSummaryStats: Equatable {
    var maxBaseMapMs: Double = 0
    var minFuelCorr: Int = 0
    var maxFuelCorr: Int = 0
    var firstInjTiming: Int = 0
    var maxInjTiming: Int = 0
    var maxIgnTiming: Double = 0
    var maxIgnWarmUp: Double = 0

    static func compute(from map: JukenMapData) -> MapSummaryStats {
        var maxBase = 0.0
        var minCorr = Int.max
        var maxCorr = Int.min
        var maxInj = 0
        var maxIgn = 0.0

        for i in 0..<map.baseMapMs.count {
            let b = map.baseMapMs[i]
            if b > maxBase { maxBase = b }
            let c = map.fuelCorrection[i]
            if c < minCorr { minCorr = c }
            if c > maxCorr { maxCorr = c }
            let inj = map.injectorTiming[i]
            if inj > maxInj { maxInj = inj }
            let ign = map.ignitionTiming[i]
            if ign > maxIgn { maxIgn = ign }
        }
        var maxWarm = -99.0
        for w in map.ignWarmUpDeg where w > maxWarm { maxWarm = w }

        return MapSummaryStats(
            maxBaseMapMs: maxBase,
            minFuelCorr: minCorr == Int.max ? 0 : minCorr,
            maxFuelCorr: maxCorr == Int.min ? 0 : maxCorr,
            firstInjTiming: map.injectorTiming.first ?? 0,
            maxInjTiming: maxInj,
            maxIgnTiming: maxIgn,
            maxIgnWarmUp: maxWarm < -90 ? 0 : maxWarm
        )
    }
}

enum JukenAxes {
    static let tps: [Int] = [0, 2, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 100]
    static let rpm: [Int] = (0..<61).map { 1000 + $0 * 250 } // 1000 .. 16000
    static let temp: [Int] = (0..<16).map { $0 * 10 }         // 0 .. 150 °C
    static let rows = 21
    static let cols = 61
    static let cellCount = rows * cols // 1281

    static func nearestTpsRow(_ tpsVal: Int) -> Int {
        let clamped = max(0, min(100, tpsVal))
        var bestIdx = 0
        var bestDist = Int.max
        for (i, v) in tps.enumerated() {
            let d = abs(v - clamped)
            if d < bestDist {
                bestDist = d
                bestIdx = i
            }
        }
        return bestIdx
    }

    static func nearestRpmCol(_ rpmVal: Int) -> Int {
        let clamped = max(1000, min(16000, rpmVal))
        return max(0, min(cols - 1, Int((Double(clamped - 1000) / 250.0).rounded())))
    }

    static func nearestTempIdx(_ tempC: Double) -> Int {
        let clamped = max(0.0, min(150.0, tempC))
        return max(0, min(temp.count - 1, Int((clamped / 10.0).rounded())))
    }
}

/// Salinan jejak sel yang dilewati mesin. `id` berubah setiap kali isinya diperbarui.
struct MapTrailSnapshot {
    var id = 0
    var hits = [Int](repeating: 0, count: JukenAxes.cellCount)
    var maxHits = 0
    var rowVisited = [Bool](repeating: false, count: JukenAxes.rows)
    var colVisited = [Bool](repeating: false, count: JukenAxes.cols)
}

enum MapSource: String, CaseIterable, Identifiable {
    case ecuData = "ECU DATA"
    case fileData = "FILE DATA"
    var id: String { rawValue }
}

enum ConnectionMode: String, CaseIterable, Identifiable {
    case wifiOnly = "Wi-Fi Only"
    case btOnly = "BT Only"
    case both = "Keduanya"

    var id: String { rawValue }

    var usesWiFi: Bool {
        self == .wifiOnly || self == .both
    }

    var usesBT: Bool {
        self == .btOnly || self == .both
    }

    var subtitle: String {
        switch self {
        case .wifiOnly:
            return "Hanya koneksi cepat Wi-Fi AP ESP32 (Juken5-Logger · 192.168.4.1). Bluetooth BLE iPhone dimatikan."
        case .btOnly:
            return "Hanya koneksi Bluetooth BLE ESP32 (Juken5-iOS) tanpa perlu mengganti Wi-Fi iPhone."
        case .both:
            return "Wi-Fi & Bluetooth BLE aktif bersamaan: prioritas kecepatan tinggi Wi-Fi dengan cadangan otomatis BT."
        }
    }
}

enum ActiveLinkChannel: String {
    case none = "TERPUTUS"
    case wifi = "WI-FI"
    case ble = "BT BLE"
}

enum Map2DKind: String, CaseIterable, Identifiable {
    case baseMap = "BASE MAP"
    case fuelCorrection = "FUEL CORRECTION"
    case ignitionTiming = "IGNITION TIMING"
    case injectorTiming = "INJECTOR TIMING"
    case effectivePulse = "EFFECTIVE BENSIN"
    case afrTarget = "TARGET AFR"

    var id: String { rawValue }

    var unit: String {
        switch self {
        case .baseMap, .effectivePulse: return "ms"
        case .fuelCorrection: return "%"
        case .ignitionTiming, .injectorTiming: return "°"
        case .afrTarget: return "AFR"
        }
    }

    var subtitle: String {
        switch self {
        case .baseMap: return "Durasi semprotan dasar injektor (ms)"
        case .fuelCorrection: return "Koreksi persentase bensin (-50% s/d +50%)"
        case .ignitionTiming: return "Sudut pengapian sebelum TMA (° BTDC)"
        case .injectorTiming: return "Sudut semprotan injektor (0° s/d 720°)"
        case .effectivePulse: return "Base Map × (1 + Koreksi%) — hasil nyata ke injektor"
        case .afrTarget: return "Target rasio udara-bensin (Auto Correction)"
        }
    }

    var isEditable: Bool {
        switch self {
        case .effectivePulse: return false
        default: return true
        }
    }

    var stepSmall: Double {
        switch self {
        case .baseMap, .effectivePulse: return 0.05
        case .fuelCorrection: return 1.0
        case .ignitionTiming: return 0.5
        case .injectorTiming: return 5.0
        case .afrTarget: return 0.1
        }
    }

    var stepLarge: Double {
        switch self {
        case .baseMap, .effectivePulse: return 0.25
        case .fuelCorrection: return 3.0
        case .ignitionTiming: return 2.0
        case .injectorTiming: return 15.0
        case .afrTarget: return 0.5
        }
    }

    var decimals: Int {
        switch self {
        case .baseMap, .effectivePulse: return 2
        case .fuelCorrection, .injectorTiming: return 0
        case .ignitionTiming, .afrTarget: return 1
        }
    }

    var minAllowed: Double {
        switch self {
        case .baseMap, .effectivePulse: return 0.0
        case .fuelCorrection: return -50.0
        case .ignitionTiming: return 0.0
        case .injectorTiming: return 0.0
        case .afrTarget: return 10.0
        }
    }

    var maxAllowed: Double {
        switch self {
        case .baseMap, .effectivePulse: return 18.0
        case .fuelCorrection: return 50.0
        case .ignitionTiming: return 90.0
        case .injectorTiming: return 720.0
        case .afrTarget: return 18.0
        }
    }

    func format(_ v: Double) -> String {
        switch self {
        case .baseMap, .effectivePulse:
            return JukenFormat.fixed2(v)
        case .fuelCorrection, .injectorTiming:
            return "\(Int(v.rounded()))"
        case .ignitionTiming, .afrTarget:
            return JukenFormat.fixed1(v)
        }
    }
}

struct JukenMapData: Codable, Equatable {
    var name: String
    var notes: String
    var ecuModelName: String
    var firmwareVersion: String
    var updatedAt: Date

    // 2D Maps (21 TPS x 61 RPM = 1281 sel, row-major: row * 61 + col)
    var baseMapMs: [Double]
    var fuelCorrection: [Int]
    var ignitionTiming: [Double]
    var injectorTiming: [Int]
    var afrTarget: [Double]

    // 1D Curves
    var fuelStartMs: [Double]    // 16 titik suhu (0..150 °C)
    var fuelWarmUpMs: [Double]   // 16 titik suhu (0..150 °C)
    var ignWarmUpDeg: [Double]   // 16 titik suhu (0..150 °C)
    var dwellMs: [Double]        // 61 titik RPM (1000..16000)

    // Parameter Mesin & Kalibrasi (#B1#)
    var limiterRpm: Int
    var vvaRpm: Int
    var ignitionStartDeg: Double
    /// Setpoint idle RPM (#B1#). nil = file dari versi < 3.4.4 yang salah membacanya sebagai "Idle Fuel %".
    var idleRpmSet: Int? = nil
    var decelFuelTime: Double
    var ismStep: Int
    var jetFuelPump: Int
    var jetFuelWidth: Double
    var fanTempC: Int
    var overheatRetardTempC: Int
    var overheatRetardDeg: Double
    var tpsMinRaw: Int
    var tpsMaxRaw: Int

    var crcB1: UInt32
    var crcB2: UInt32
    var rawB1: Data?
    var rawB2: Data?

    var idleRpm: Int {
        get { idleRpmSet ?? 1500 }
        set { idleRpmSet = newValue }
    }

    func index(row: Int, col: Int) -> Int {
        max(0, min(JukenAxes.rows - 1, row)) * JukenAxes.cols + max(0, min(JukenAxes.cols - 1, col))
    }

    func cellValue(kind: Map2DKind, row: Int, col: Int) -> Double {
        let idx = index(row: row, col: col)
        switch kind {
        case .baseMap: return baseMapMs[idx]
        case .fuelCorrection: return Double(fuelCorrection[idx])
        case .ignitionTiming: return ignitionTiming[idx]
        case .injectorTiming: return Double(injectorTiming[idx])
        case .effectivePulse:
            return baseMapMs[idx] * (1.0 + Double(fuelCorrection[idx]) / 100.0)
        case .afrTarget: return afrTarget[idx]
        }
    }

    func dutyCyclePct(row: Int, col: Int) -> Double {
        let rpm = Double(JukenAxes.rpm[max(0, min(JukenAxes.cols - 1, col))])
        let cycleMs = 120_000.0 / rpm
        let pw = cellValue(kind: .effectivePulse, row: row, col: col)
        return min(100.0, max(0.0, (pw / cycleMs) * 100.0))
    }

    mutating func setCellValue(kind: Map2DKind, row: Int, col: Int, value: Double) {
        let idx = index(row: row, col: col)
        switch kind {
        case .baseMap:
            baseMapMs[idx] = (max(0.0, min(18.0, value)) * 100.0).rounded() / 100.0
        case .fuelCorrection:
            fuelCorrection[idx] = max(-50, min(50, Int(value.rounded())))
        case .ignitionTiming:
            ignitionTiming[idx] = (max(0.0, min(90.0, value)) * 10.0).rounded() / 10.0
        case .injectorTiming:
            injectorTiming[idx] = max(0, min(720, Int(value.rounded())))
        case .afrTarget:
            afrTarget[idx] = (max(10.0, min(18.0, value)) * 10.0).rounded() / 10.0
        case .effectivePulse:
            break
        }
        updatedAt = Date()
    }

    mutating func adjustCells(kind: Map2DKind, rows: ClosedRange<Int>, cols: ClosedRange<Int>, delta: Double) {
        guard kind.isEditable else { return }
        for r in rows {
            for c in cols {
                let current = cellValue(kind: kind, row: r, col: c)
                setCellValue(kind: kind, row: r, col: c, value: current + delta)
            }
        }
    }
}

enum SensorHealth: String, Codable {
    case ok = "OK"
    case engineOff = "OFF"
    case error = "ERROR"
    case notAvailable = "NA"
}

/// AFR di luar rentang ini bukan campuran sebenarnya: ECU mengirim 20,0 saat sensor wideband
/// tidak terpasang/mati, dan controller wideband mentok di batas atas saat engine brake.
/// Begitu wideband mengirim angka nyata, semua tampilan AFR hidup sendiri.
enum AfrSignal {
    static let validRange: ClosedRange<Double> = 9.5...19.5

    static func isValid(_ afr: Double) -> Bool { validRange.contains(afr) }
}

/// Nilai SETELAN dari map ECU pada sel TPS x RPM yang sedang aktif. Bukan hasil ukur.
struct LiveMapCell: Equatable {
    var ignitionDeg: Double
    var pulseMs: Double
    var dutyPct: Double
}

struct LiveTelemetry: Equatable {
    var rpm: Int = 0
    var tps: Int = 0
    var ecuCore: Int = 0 // 0 = belum terbaca, 1/2 = core aktif dari paket a603
    var afr: Double = 0.0
    var vBat: Double = 0.0
    var eot: Double = 0.0
    var iat: Double = 0.0
    /// Token 9 & 10 paket a603, mentah (ipump x1000 & iinj x1000 menurut parser Juken PC).
    /// BUKAN derajat pengapian dan BUKAN milidetik injektor.
    var ipumpRaw: Double = 0.0
    var iinjRaw: Double = 0.0
    /// 0 = ECU tidak mengirim data sensor MAP.
    var mapKpa: Double = 0.0
    var packetHz: Int = 0

    var sensors: [String: SensorHealth] = [
        "tps": .notAvailable, "eot": .notAvailable, "iat": .notAvailable, "map": .notAvailable,
        "choke": .notAvailable, "coil": .notAvailable, "injector": .notAvailable, "pump": .notAvailable
    ]

    var activeTpsRow: Int { JukenAxes.nearestTpsRow(tps) }
    var activeRpmCol: Int { JukenAxes.nearestRpmCol(max(1000, rpm)) }

    /// nil = sensor AFR mati atau pembacaannya di luar rentang.
    var validAfr: Double? { AfrSignal.isValid(afr) ? afr : nil }
}

struct LogSample: Codable, Equatable, Identifiable {
    var id: Int { tMs }
    var tMs: Int
    var rpm: Int
    var tps: Int
    var afr: Double
    var ipumpRaw: Double
    var iinjRaw: Double
    var eot: Double
    var iat: Double
    var vBat: Double
    /// nil = log lama yang belum merekam MAP.
    var mapKpa: Double? = nil

    /// Kunci "ign" dan "inj" dipertahankan supaya file .j5log lama tetap terbaca.
    enum CodingKeys: String, CodingKey {
        case tMs, rpm, tps, afr, eot, iat, vBat, mapKpa
        case ipumpRaw = "ign"
        case iinjRaw = "inj"
    }
}

struct LogMarker: Codable, Equatable, Identifiable {
    var id: String { "\(tMs)_\(label)" }
    var tMs: Int
    var label: String
    var rpm: Int
    var tps: Int
    var afr: Double
}

struct DataLogSession: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var notes: String
    var source: String
    var ecuModel: String
    var limiterRpm: Int
    var startedAt: Date
    var durationMs: Int
    var peakRpm: Int
    var minAfr: Double
    var maxAfr: Double
    var peakEot: Double
    var samples: [LogSample]
    var markers: [LogMarker]

    /// Format kolom sama dengan log MicroSD firmware v5, supaya bisa dibuka di Juken Log Analis.
    var csvText: String {
        var rows: [String] = []
        rows.reserveCapacity(samples.count + 2)
        rows.append("time_ms,rpm,tps_pct,afr,ipump_x1000,iinj_x1000,eot_c,iat_c,vbat_v,map_kpa")
        for s in samples {
            let cols: [String] = [
                "\(s.tMs)", "\(s.rpm)", "\(s.tps)",
                JukenFormat.fixed1(s.afr), JukenFormat.fixed1(s.ipumpRaw), JukenFormat.fixed2(s.iinjRaw),
                JukenFormat.fixed1(s.eot), JukenFormat.fixed1(s.iat), JukenFormat.fixed1(s.vBat),
                JukenFormat.fixed1(s.mapKpa ?? 0.0)
            ]
            rows.append(cols.joined(separator: ","))
        }
        rows.append("")
        return rows.joined(separator: "\r\n")
    }
}

struct EspPocketStatus: Equatable {
    var recording: Bool = false
    var autoRecordOnEngine: Bool = true
    var currentSamples: Int = 0
    var currentDurationMs: Int = 0
    var freeKb: Int = 0
    var usedKb: Int = 0
    var ecuConnected: Bool = false
    var demoMode: Bool = false
    var ecuBaud: Int = 57600
    var radioMode: String = "BOTH"
    var bleConnected: Bool = false
    var hc05Connected: Bool = false
}

struct EspPocketLogSummary: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var startedAt: Int64
    var durationMs: Int
    var sampleCount: Int
    var peakRpm: Int
    var minAfr: Double?
    var maxAfr: Double?
    var peakEot: Double?
    var sizeBytes: Int?
    var limiterRpm: Int?
}

struct SerialTraceEntry: Identifiable, Equatable {
    let id: Int
    let time: String
    let dir: String // "TX" / "RX"
    let summary: String
}

// MARK: - Shortcut Cockpit Models (Ala aRacer / UMA Racing)

enum BackfireLevel: String, Codable, CaseIterable, Identifiable {
    case off = "OFF"
    case mild = "RINGAN"
    case medium = "SEDANG"
    case brutal = "AGRESIF"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .off:
            return "Standar harian tanpa letupan knalpot saat lepas gas."
        case .mild:
            return "Crackle halus saat tutup gas (TPS 0%, Ign 5.5°, Bensin +7%)."
        case .medium:
            return "Pop & Bang tegas khas motor balap (TPS 0–2%, Ign 2.5°, Bensin +14%)."
        case .brutal:
            return "Letupan padat agresif (TPS 0–2%, Ign 0.5°, Bensin +22%). Gunakan secukupnya."
        }
    }
}

enum TimingKudaLevel: String, Codable, CaseIterable, Identifiable {
    case off = "OFF"
    case smooth = "HALUS"
    case medium = "KENCANG"
    case extreme = "EKSTREM"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .off:
            return "Langsam halus standar harian."
        case .smooth:
            return "Ayunan langsam ritmis ringan (1000–2250 RPM, TPS 0–2%)."
        case .medium:
            return "Irama kuda tegas khas road race tanpa mengganggu tarikan atas."
        case .extreme:
            return "Ayunan langsam galak seperti noken as durasi ekstrem (1000–2500 RPM)."
        }
    }
}

struct GoldenEcuBackup: Codable, Equatable {
    var ecuModelName: String
    var firmwareVersion: String
    var capturedAt: Date
    var activeCore: Int
    var rawB1: Data
    var rawB2: Data
    var crcB1: UInt32
    var crcB2: UInt32
    var origLimiterRpm: Int
    var origIdleRpm: Int
    var origMapNo: Int
    var origFanTempC: Double
    var origDecelSec: Double
}

struct ShortcutActiveState: Codable, Equatable {
    var backfire: BackfireLevel = .off
    var backfireMinRpm: Int = 4500
    var backfireMaxRpm: Int = 9000
    var timingKuda: TimingKudaLevel = .off

    var hasAnyActiveModification: Bool {
        backfire != .off || timingKuda != .off
    }

    var requiresB2Write: Bool {
        backfire != .off || timingKuda != .off
    }
}
