import Foundation

/// Pengaturan Auto Tune AFR (disamakan 1:1 dengan Juken PC v0.5).
struct AutoTuneSettings: Codable, Equatable {
    /// Target AFR saat gas kecil (TPS 0%) dan gas penuh (TPS 100%).
    /// Hanya dipakai bila sel Target AFR di map bernilai 0.
    var targetLowTps: Double = 14.0
    var targetWot: Double = 12.8
    var minEotC: Double = 70.0
    var minSamples: Int = 10
    /// Batas maksimal perubahan bensin per putaran Auto Tune (%).
    var maxStepPct: Double = 5.0
    /// Perkirakan sel kosong dari sel terukur di sekitarnya (maks 3 baris TPS / 1500 RPM).
    var fillEmpty: Bool = true

    func targetAfr(in map: JukenMapData, row: Int, col: Int) -> Double {
        targetAfr(stored: map.afrTarget[map.index(row: row, col: col)], row: row)
    }

    func targetAfr(stored: Double, row: Int) -> Double {
        if stored > 0.1 {
            return stored
        }
        let clampedRow = max(0, min(JukenAxes.rows - 1, row))
        let t = Double(JukenAxes.tps[clampedRow]) / 100.0
        return targetLowTps + (targetWot - targetLowTps) * t
    }
}

/// Statistik berjalan Welford (rerata & simpangan baku AFR per sel map).
struct AutoTuneCellStat: Equatable {
    var count: Int = 0
    var mean: Double = 0.0
    private var m2: Double = 0.0

    mutating func add(_ value: Double) {
        count += 1
        let delta = value - mean
        mean += delta / Double(count)
        m2 += delta * (value - mean)
    }

    var stdDev: Double {
        guard count >= 2 else { return 0.0 }
        return sqrt(m2 / Double(count - 1))
    }

    func isUsable(minSamples: Int) -> Bool {
        count >= max(1, minSamples) && stdDev <= AutoTuneEngine.maxStdDev
    }
}

/// Hasil pemeriksaan satu paket telemetri untuk Auto Tune.
enum AutoTuneVerdict: Equatable {
    case recorded
    case noMap
    case wrongCore
    case rpmOutOfRange
    case engineCold
    case decel
    case afrInvalid
    case settling

    var label: String {
        switch self {
        case .recorded:
            return "Merekam"
        case .noMap:
            return "Menunggu GET MAP"
        case .wrongCore:
            return "Core berbeda dari GET MAP"
        case .rpmOutOfRange:
            return "RPM di bawah 1000 atau di luar map"
        case .engineCold:
            return "Mesin belum panas"
        case .decel:
            return "Tutup gas (engine brake)"
        case .afrInvalid:
            return "AFR tidak wajar / sensor belum aktif"
        case .settling:
            return "Menunggu gas dan RPM stabil"
        }
    }
}

/// Identitas map yang sedang aktif di ECU ketika sampel AFR direkam.
struct AutoTuneMapKey: Equatable {
    let core: Int
    let b1Crc: UInt32
    let b2Crc: UInt32
}

/// Saran koreksi Fuel Correction per sel.
struct AutoTuneSuggestion: Equatable {
    let oldPct: Int
    let newPct: Int
    /// true = perkiraan dari sel terukur sekitar, bukan hasil pengukuran langsung.
    let estimated: Bool

    var deltaPct: Int { newPct - oldPct }
}

/// Mode tampilan tabel 21x61 pada layar Auto Tune.
enum AutoTuneTableMode: String, CaseIterable, Identifiable {
    case afr = "AFR Terukur"
    case suggestion = "Saran Fuel (%)"
    case samples = "Sampel"

    var id: String { rawValue }
}

/// Mesin Auto Tune AFR (porting presisi dari Juken PC v0.5 autotune.rs).
/// Tidak pernah mengirim data ke ECU secara otomatis; hanya menghitung dan menerapkan ke FILE DATA.
struct AutoTuneEngine {
    static let afrValidMin: Double = 9.5
    static let afrValidMax: Double = 19.5
    static let settleSec: Double = 1.0
    static let maxGapSec: Double = 2.0
    static let steadyTps: Int = 2
    static let steadyRpm: Int = 250
    static let maxStdDev: Double = 0.8
    static let deadbandPct: Double = 1.0
    static let fillRadius: Double = 3.0
    static let fillMinNeighbors: Int = 2
    static let fillMaxLeanPct: Double = 2.0

    var settings: AutoTuneSettings = AutoTuneSettings()
    var recording: Bool = false
    var lastVerdict: AutoTuneVerdict? = nil

    private var cells: [AutoTuneCellStat] = [AutoTuneCellStat](repeating: AutoTuneCellStat(), count: JukenAxes.cellCount)
    private var key: AutoTuneMapKey? = nil
    private var keyConfirmed: Bool = false
    private var anchor: (tps: Int, rpm: Int, since: TimeInterval, last: TimeInterval)? = nil

    var isReady: Bool { keyConfirmed }
    var boundCore: Int? { key?.core }
    var boundKey: AutoTuneMapKey? { key }

    mutating func bind(key newKey: AutoTuneMapKey) {
        if key != newKey {
            clear()
        }
        key = newKey
        keyConfirmed = true
        anchor = nil
    }

    mutating func unconfirm() {
        keyConfirmed = false
        anchor = nil
    }

    mutating func clear() {
        cells = [AutoTuneCellStat](repeating: AutoTuneCellStat(), count: JukenAxes.cellCount)
        anchor = nil
        lastVerdict = nil
    }

    func matchesMap(b2Crc: UInt32) -> Bool {
        key?.b2Crc == b2Crc
    }

    func cell(row: Int, col: Int) -> AutoTuneCellStat {
        let r = max(0, min(JukenAxes.rows - 1, row))
        let c = max(0, min(JukenAxes.cols - 1, col))
        return cells[r * JukenAxes.cols + c]
    }

    var totalSamples: Int {
        var sum = 0
        for c in cells { sum += c.count }
        return sum
    }

    var usableCellsCount: Int {
        var cnt = 0
        let minS = settings.minSamples
        for c in cells where c.isUsable(minSamples: minS) {
            cnt += 1
        }
        return cnt
    }

    /// Proses satu paket telemetri a603. Mengembalikan true bila ada perubahan status atau sampel.
    @discardableResult
    mutating func onTelemetry(_ sample: LiveTelemetry, timestampSec now: TimeInterval) -> Bool {
        guard recording else { return false }
        let verdict = judge(sample, now: now)
        if verdict == .recorded {
            let idx = sample.activeTpsRow * JukenAxes.cols + sample.activeRpmCol
            if idx >= 0 && idx < cells.count {
                cells[idx].add(sample.afr)
            }
        }
        let changed = (lastVerdict != verdict) || (verdict == .recorded)
        lastVerdict = verdict
        return changed
    }

    private mutating func judge(_ sample: LiveTelemetry, now: TimeInterval) -> AutoTuneVerdict {
        let tps = sample.tps
        let rpm = sample.rpm
        let since: TimeInterval
        if let prev = anchor,
           abs(tps - prev.tps) <= Self.steadyTps,
           abs(rpm - prev.rpm) <= Self.steadyRpm,
           now >= prev.last,
           (now - prev.last) <= Self.maxGapSec {
            anchor = (prev.tps, prev.rpm, prev.since, now)
            since = prev.since
        } else {
            anchor = (tps, rpm, now, now)
            since = now
        }

        let maxRpm = JukenAxes.rpm.last ?? 16000
        if !keyConfirmed {
            return .noMap
        } else if boundCore != sample.ecuCore {
            return .wrongCore
        } else if rpm < 1000 || rpm > maxRpm {
            return .rpmOutOfRange
        } else if sample.eot < settings.minEotC {
            return .engineCold
        } else if tps <= 1 && rpm > 2500 {
            return .decel
        } else if sample.afr < Self.afrValidMin || sample.afr > Self.afrValidMax {
            return .afrInvalid
        } else if (now - since) < Self.settleSec {
            return .settling
        } else {
            return .recorded
        }
    }

    private func measuredErrorsPct(for ecuMap: JukenMapData) -> [Double?] {
        var errors = [Double?](repeating: nil, count: JukenAxes.cellCount)
        let minS = settings.minSamples
        for i in 0..<JukenAxes.cellCount {
            let c = cells[i]
            if c.isUsable(minSamples: minS) {
                let target = settings.targetAfr(in: ecuMap, row: i / JukenAxes.cols, col: i % JukenAxes.cols)
                if target > 0.1 {
                    errors[i] = (c.mean / target - 1.0) * 100.0
                }
            }
        }
        return errors
    }

    /// Hitung saran Fuel Correction per sel berdasarkan baseline ecuMap saat rekaman berlangsung.
    func suggestions(for ecuMap: JukenMapData) -> [AutoTuneSuggestion?] {
        let errors = measuredErrorsPct(for: ecuMap)
        guard errors.contains(where: { $0 != nil }) else { return [] }
        let step = settings.maxStepPct
        var result = [AutoTuneSuggestion?](repeating: nil, count: JukenAxes.cellCount)

        for i in 0..<JukenAxes.cellCount {
            let err: Double
            let estimated: Bool
            if let measured = errors[i] {
                err = measured
                estimated = false
            } else if settings.fillEmpty,
                      let est = Self.estimateFromNeighbors(errors: errors, row: i / JukenAxes.cols, col: i % JukenAxes.cols) {
                err = max(est, -Self.fillMaxLeanPct)
                estimated = true
            } else {
                continue
            }

            let oldPct = ecuMap.fuelCorrection[i]
            let newPct: Int
            if abs(err) < Self.deadbandPct {
                newPct = oldPct
            } else {
                let clampedErr = max(-step, min(step, err))
                let factor = (1.0 + Double(oldPct) / 100.0) * (1.0 + clampedErr / 100.0)
                let computed = Int(((factor - 1.0) * 100.0).rounded())
                newPct = max(-50, min(50, computed))
            }

            result[i] = AutoTuneSuggestion(oldPct: oldPct, newPct: newPct, estimated: estimated)
        }
        return result
    }

    /// Terapkan saran hanya ke tabel Fuel Correction di target map. Mengembalikan jumlah sel yang berubah.
    func apply(ecuMap: JukenMapData, into target: inout JukenMapData) -> Int {
        let list = suggestions(for: ecuMap)
        var changed = 0
        for i in 0..<JukenAxes.cellCount {
            if let s = list[i], s.newPct != s.oldPct {
                if target.fuelCorrection[i] != s.newPct {
                    changed += 1
                }
                target.fuelCorrection[i] = s.newPct
            }
        }
        if changed > 0 {
            target.updatedAt = Date()
        }
        return changed
    }

    func exportCSV(for ecuMap: JukenMapData) -> String {
        var rows: [String] = ["tps_pct,rpm,sampel,afr_rata,afr_simpangan,afr_target"]
        for r in 0..<JukenAxes.rows {
            for c in 0..<JukenAxes.cols {
                let s = cell(row: r, col: c)
                if s.count > 0 {
                    let target = settings.targetAfr(in: ecuMap, row: r, col: c)
                    rows.append(
                        "\(JukenAxes.tps[r]),\(JukenAxes.rpm[c]),\(s.count),\(JukenFormat.fixed2(s.mean)),\(JukenFormat.fixed2(s.stdDev)),\(JukenFormat.fixed2(target))"
                    )
                }
            }
        }
        return rows.joined(separator: "\r\n")
    }

    private static func estimateFromNeighbors(errors: [Double?], row: Int, col: Int) -> Double? {
        let drMax = Int(fillRadius)
        let dcMax = drMax * 2
        let rLo = max(0, row - drMax)
        let rHi = min(JukenAxes.rows - 1, row + drMax)
        let cLo = max(0, col - dcMax)
        let cHi = min(JukenAxes.cols - 1, col + dcMax)

        var sum = 0.0
        var weights = 0.0
        var nearest = Double.infinity
        var n = 0

        for r in rLo...rHi {
            for c in cLo...cHi {
                guard let e = errors[r * JukenAxes.cols + c] else { continue }
                let d = hypot(Double(abs(r - row)), Double(abs(c - col)) / 2.0)
                if d <= 0.0 || d > fillRadius { continue }
                let w = 1.0 / (d * d)
                sum += e * w
                weights += w
                if d < nearest { nearest = d }
                n += 1
            }
        }

        guard n >= fillMinNeighbors, weights > 0.0 else { return nil }
        return (sum / weights) * (1.0 - nearest / (fillRadius + 1.0))
    }
}

/// Salinan data Auto Tune untuk ditampilkan. `id` berubah setiap kali isinya dihitung ulang.
struct AutoTuneSnapshot {
    let id: Int
    let revision: Int
    let recording: Bool
    let b1Crc: UInt32
    let b2Crc: UInt32
    let engine: AutoTuneEngine
    let afrTarget: [Double]
    let suggestions: [AutoTuneSuggestion?]
    let totalSamples: Int
    let usableCells: Int
    /// Saran yang mengubah nilai, dipisah antara hasil ukur dan perkiraan.
    let counts: (measured: Int, estimated: Int)

    init(
        id: Int, revision: Int, recording: Bool, b1Crc: UInt32, b2Crc: UInt32,
        engine: AutoTuneEngine, afrTarget: [Double], suggestions: [AutoTuneSuggestion?]
    ) {
        self.id = id
        self.revision = revision
        self.recording = recording
        self.b1Crc = b1Crc
        self.b2Crc = b2Crc
        self.engine = engine
        self.afrTarget = afrTarget
        self.suggestions = suggestions
        totalSamples = engine.totalSamples
        usableCells = engine.usableCellsCount
        var m = 0
        var e = 0
        for case let s? in suggestions where s.newPct != s.oldPct {
            if s.estimated { e += 1 } else { m += 1 }
        }
        counts = (m, e)
    }
}
