import Foundation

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

    func format(_ v: Double) -> String {
        switch self {
        case .baseMap, .effectivePulse:
            return String(format: "%.2f", v)
        case .fuelCorrection, .injectorTiming:
            return String(format: "%.0f", v)
        case .ignitionTiming, .afrTarget:
            return String(format: "%.1f", v)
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
    var idleFuel: Int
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

struct LiveTelemetry: Equatable {
    var rpm: Int = 0
    var tps: Int = 0
    var afr: Double = 0.0
    var vBat: Double = 0.0
    var eot: Double = 0.0
    var iat: Double = 0.0
    var ignTiming: Double = 0.0
    var injPulseMs: Double = 0.0
    var packetHz: Int = 0

    var sensors: [String: SensorHealth] = [
        "tps": .notAvailable, "eot": .notAvailable, "iat": .notAvailable, "map": .notAvailable,
        "choke": .notAvailable, "coil": .notAvailable, "injector": .notAvailable, "pump": .notAvailable
    ]

    var activeTpsRow: Int { JukenAxes.nearestTpsRow(tps) }
    var activeRpmCol: Int { JukenAxes.nearestRpmCol(max(1000, rpm)) }

    var dutyCyclePct: Double {
        guard rpm > 300 else { return 0 }
        let cycleMs = 120_000.0 / Double(rpm)
        return min(100.0, max(0.0, (injPulseMs / cycleMs) * 100.0))
    }
}

struct LogSample: Codable, Equatable, Identifiable {
    var id: Int { tMs }
    var tMs: Int
    var rpm: Int
    var tps: Int
    var afr: Double
    var ign: Double
    var inj: Double
    var eot: Double
    var iat: Double
    var vBat: Double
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
