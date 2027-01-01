import Foundation

// Hitungan GPS dyno. Murni Foundation (tanpa sensor/UI) supaya bisa diuji di luar aplikasi: Tests/DynoCheck.
//
// Tenaga roda = (massa x akselerasi + hambatan angin + gesekan ban) x kecepatan.
// Kecepatan datang dari GPS (~1 Hz), akselerasi dari sensor gerak (100 Hz). Keduanya digabung dengan
// Kalman filter yang juga menaksir bias sensor gerak, jadi GPS mengoreksi penyimpangan akselerasi.

struct DynoConfig: Codable, Hashable {
    var bikeKg: Double = 112.0
    var riderKg: Double = 70.0
    /// Luas hambatan angin (Cd x A) motor + rider, m². Perkiraan; duduk tegak lebih besar, menunduk lebih kecil.
    var cda: Double = 0.60

    var totalKg: Double { bikeKg + riderKg }
}

/// Akselerasi mendatar pada kerangka dunia (m/s²); arah sumbu x/y bebas asal tetap selama tarikan.
struct DynoImu {
    var t: Double
    var x: Double
    var y: Double
}

struct DynoGps {
    var t: Double
    var speedMs: Double
    var sigmaMs: Double
    /// Arah laju 0..<360; nil bila tidak terbaca.
    var courseDeg: Double?
}

struct DynoEcu {
    var t: Double
    var rpm: Int
}

struct DynoPoint: Codable, Equatable {
    var t: Double
    var speedKmh: Double
    var hp: Double
    var rpm: Double
}

struct DynoCurvePoint: Equatable, Identifiable {
    var speedKmh: Double
    var hp: Double
    var rpm: Double
    var id: Double { speedKmh }
}

struct DynoPull: Codable, Equatable, Identifiable {
    var id: UUID
    var date: Date
    var setup: String
    var config: DynoConfig
    var durationSec: Double
    var startKmh: Double
    var endKmh: Double
    var gpsSigmaMs: Double
    /// Keterlambatan GPS yang ditaksir dari sensor gerak dan sudah dikoreksi.
    var gpsLagSec: Double
    var courseDeg: Double?
    /// Dihitung sejak gas dibuka penuh; nil bila tarikan tidak dimulai dari berhenti.
    var time0to60: Double?
    var time60to80: Double?
    var points: [DynoPoint]
    /// nil = tarikan dari versi sebelum ada setelan CVT.
    var cvt: DynoCvt? = nil

    var curve: [DynoCurvePoint] { DynoMath.curve(points) }
    var peak: DynoCurvePoint? { DynoMath.peak(curve) }
}

enum DynoReject: Error, Equatable {
    case tooShort
    case gpsMissing
    case gpsWeak
    case noAcceleration
    case speedGainTooSmall

    var message: String {
        switch self {
        case .tooShort: return "Tarikan terlalu pendek (minimal 3 detik gas penuh)"
        case .gpsMissing: return "Data GPS atau sensor gerak kurang selama tarikan"
        case .gpsWeak: return "Sinyal GPS terlalu lemah, hasil dibuang"
        case .noAcceleration: return "Akselerasi tidak terbaca"
        case .speedGainTooSmall: return "Kecepatan naik kurang dari 10 km/jam"
        }
    }
}

/// Awal dan akhir tarikan dari bukaan gas ECU.
struct DynoPullDetector {
    static let openTps = 85
    static let closeTps = 70
    static let maxPullSec = 40.0
    static let ecuTimeoutSec = 1.0

    private(set) var start: Double?
    private var lastEcu: Double = 0

    /// Mengembalikan (awal, akhir) tepat saat tarikan selesai.
    mutating func feed(t: Double, tps: Int) -> (start: Double, end: Double)? {
        if let finished = tick(t: t) {
            lastEcu = t
            return finished
        }
        defer { lastEcu = t }
        guard let s = start else {
            if tps >= Self.openTps { start = t }
            return nil
        }
        guard tps < Self.closeTps || t - s >= Self.maxPullSec else { return nil }
        start = nil
        return (s, t)
    }

    /// Dipanggil berkala: menutup tarikan bila data ECU berhenti datang.
    mutating func tick(t: Double) -> (start: Double, end: Double)? {
        guard let s = start, t - lastEcu > Self.ecuTimeoutSec else { return nil }
        start = nil
        return (s, lastEcu)
    }

    mutating func reset() {
        start = nil
    }
}

/// Kalman 2 keadaan: kecepatan dan bias sensor gerak.
struct DynoKalman {
    private static let accelNoise = 0.5   // m/s² per akar-detik
    private static let biasDrift = 0.15   // m/s² per akar-detik

    var v: Double
    var b: Double = 0
    var p00: Double
    var p01: Double = 0
    var p11: Double = 0.25

    init(speed: Double, sigma: Double) {
        v = speed
        p00 = sigma * sigma
    }

    mutating func predict(accel: Double, dt: Double) {
        v += (accel - b) * dt
        p00 += dt * (dt * p11 - 2 * p01) + Self.accelNoise * Self.accelNoise * dt
        p01 -= dt * p11
        p11 += Self.biasDrift * Self.biasDrift * dt
    }

    mutating func update(speed: Double, sigma: Double) {
        let s = p00 + sigma * sigma
        let k0 = p00 / s
        let k1 = p01 / s
        let r = speed - v
        v += k0 * r
        b += k1 * r
        p11 -= k1 * p01
        p01 *= (1 - k0)
        p00 *= (1 - k0)
    }
}

enum DynoMath {
    static let airDensity = 1.165       // kg/m³, sekitar 30 °C di permukaan laut
    static let gravity = 9.81
    static let rollingCoef = 0.015
    /// Roda yang ikut berputar terasa seperti tambahan massa (perkiraan).
    static let wheelInertiaKg = 5.0
    static let wattPerHp = 745.7

    /// Data sebelum dan sesudah tarikan yang ikut dipakai supaya ujung kurva stabil.
    static let marginSec = 1.5
    static let minDurationSec = 3.0
    static let minSpeedGainKmh = 10.0
    static let maxGpsSigmaMs = 1.5
    private static let edgeTrimSec = 0.3
    private static let smoothHalfSec = 0.2
    private static let binKmh = 2.0

    static func wheelHp(speedMs v: Double, accel: Double, config: DynoConfig) -> Double {
        let inertia = (config.totalKg + wheelInertiaKg) * accel
        let drag = 0.5 * airDensity * config.cda * v * v
        let rolling = rollingCoef * config.totalKg * gravity
        return (inertia + drag + rolling) * v / wattPerHp
    }

    static func analyze(
        imu allImu: [DynoImu], gps allGps: [DynoGps], ecu: [DynoEcu],
        start: Double, end: Double,
        setup: String, config: DynoConfig, date: Date
    ) -> Result<DynoPull, DynoReject> {
        guard end - start >= minDurationSec else { return .failure(.tooShort) }

        let lo = start - marginSec
        let hi = end + marginSec
        let imu = allImu.filter { $0.t >= lo && $0.t <= hi }
        guard allGps.filter({ $0.t >= start && $0.t <= end }).count >= 3,
              Double(imu.count) >= (end - start) * 20,
              let firstImu = imu.first, let lastImu = imu.last,
              firstImu.t <= start, lastImu.t >= end,
              largestGap(imu) <= 0.5 else { return .failure(.gpsMissing) }

        // Arah maju = arah rata-rata akselerasi selama gas penuh di jalan lurus
        var sx = 0.0, sy = 0.0, n = 0.0
        for s in imu where s.t >= start && s.t <= end {
            sx += s.x; sy += s.y; n += 1
        }
        let norm = (sx * sx + sy * sy).squareRoot()
        guard n > 0, norm / n > 0.2 else { return .failure(.noAcceleration) }
        let fx = sx / norm, fy = sy / norm
        let along = imu.map { $0.x * fx + $0.y * fy }

        // GPS HP melaporkan kecepatan agak terlambat. Tanpa koreksi, telat 1 detik melebihkan HP belasan persen.
        let lag = estimateGpsLag(imu: imu, along: along, gps: allGps, lo: lo, hi: hi)
        let gps = shifted(allGps, by: lag, lo: lo, hi: hi)
        let gpsIn = gps.filter { $0.t >= start && $0.t <= end }
        guard let firstGps = gps.first, gpsIn.count >= 3 else { return .failure(.gpsMissing) }
        let sigma = gpsIn.map { $0.sigmaMs }.reduce(0, +) / Double(gpsIn.count)
        guard sigma <= maxGpsSigmaMs else { return .failure(.gpsWeak) }

        let (speed, bias) = smooth(imu: imu, along: along, gps: gps, first: firstGps)
        let t = imu.map { $0.t }
        let net = zip(along, bias).map { $0 - $1 }
        let accel = movingAverage(t, movingAverage(t, net, half: smoothHalfSec), half: smoothHalfSec)

        guard let i0 = t.firstIndex(where: { $0 >= start }),
              let i1 = t.lastIndex(where: { $0 <= end }), i1 > i0 else { return .failure(.gpsMissing) }
        let startKmh = max(0, speed[i0]) * 3.6
        let endKmh = max(0, speed[i1]) * 3.6
        guard endKmh - startKmh >= minSpeedGainKmh else { return .failure(.speedGainTooSmall) }

        var points: [DynoPoint] = []
        var next = start + edgeTrimSec
        var e = 0
        for i in i0...i1 where t[i] >= next && t[i] <= end - edgeTrimSec {
            next += 0.1
            let v = max(0, speed[i])
            points.append(DynoPoint(
                t: t[i] - start,
                speedKmh: v * 3.6,
                hp: wheelHp(speedMs: v, accel: accel[i], config: config),
                rpm: rpm(at: t[i], in: ecu, from: &e)
            ))
        }

        return .success(DynoPull(
            id: UUID(), date: date, setup: setup, config: config,
            durationSec: end - start, startKmh: startKmh, endKmh: endKmh,
            gpsSigmaMs: sigma, gpsLagSec: lag, courseDeg: meanCourse(gpsIn),
            time0to60: startKmh <= 5 ? crossing(t, speed, 60 / 3.6, since: start, until: end).map { $0 - start } : nil,
            time60to80: rollingTime(t, speed, fromKmh: 60, toKmh: 80, since: start, until: end),
            points: points
        ))
    }

    // MARK: Kurva

    /// Rata-rata per 2 km/jam supaya dua tarikan bisa ditumpuk pada kecepatan yang sama.
    static func curve(_ points: [DynoPoint]) -> [DynoCurvePoint] {
        var bins: [Int: (hp: Double, rpm: Double, n: Double)] = [:]
        for p in points {
            let k = Int((p.speedKmh / binKmh).rounded())
            let old = bins[k] ?? (0, 0, 0)
            bins[k] = (old.hp + p.hp, old.rpm + p.rpm, old.n + 1)
        }
        let raw: [DynoCurvePoint] = bins.keys.sorted().compactMap { (k: Int) -> DynoCurvePoint? in
            guard let b = bins[k] else { return nil }
            return DynoCurvePoint(speedKmh: Double(k) * binKmh, hp: b.hp / b.n, rpm: b.rpm / b.n)
        }
        // Haluskan HP dengan tetangganya supaya puncak tidak diambil dari satu lonjakan getaran
        return raw.indices.map { (i: Int) -> DynoCurvePoint in
            let near = raw[max(0, i - 1)...min(raw.count - 1, i + 1)]
            var p = raw[i]
            p.hp = near.reduce(0) { $0 + $1.hp } / Double(near.count)
            return p
        }
    }

    static func peak(_ curve: [DynoCurvePoint]) -> DynoCurvePoint? {
        curve.max { $0.hp < $1.hp }
    }

    /// Rata-rata beberapa tarikan, hanya di kecepatan yang dilewati semuanya.
    static func averageCurve(_ pulls: [DynoPull]) -> [DynoCurvePoint] {
        let curves = pulls.map { $0.curve }
        guard let first = curves.first else { return [] }
        guard curves.count > 1 else { return first }
        let maps = curves.map { c in Dictionary(uniqueKeysWithValues: c.map { ($0.speedKmh, $0) }) }
        return first.compactMap { (p: DynoCurvePoint) -> DynoCurvePoint? in
            let same = maps.compactMap { $0[p.speedKmh] }
            guard same.count == maps.count else { return nil }
            let n = Double(same.count)
            return DynoCurvePoint(
                speedKmh: p.speedKmh,
                hp: same.reduce(0) { $0 + $1.hp } / n,
                rpm: same.reduce(0) { $0 + $1.rpm } / n
            )
        }
    }

    /// true bila ada dua tarikan yang arahnya berlawanan (tanjakan dan angin saling meniadakan).
    static func hasBothDirections(_ pulls: [DynoPull]) -> Bool {
        let c = pulls.compactMap { $0.courseDeg }
        for i in c.indices {
            for j in c.indices where j > i {
                let d = abs(c[i] - c[j]).truncatingRemainder(dividingBy: 360)
                if min(d, 360 - d) > 135 { return true }
            }
        }
        return false
    }

    // MARK: Bagian dalam

    private static func largestGap(_ imu: [DynoImu]) -> Double {
        var gap = 0.0
        for i in imu.indices.dropFirst() { gap = max(gap, imu[i].t - imu[i - 1].t) }
        return gap
    }

    private static func shifted(_ gps: [DynoGps], by lag: Double, lo: Double, hi: Double) -> [DynoGps] {
        gps.compactMap { (g: DynoGps) -> DynoGps? in
            var s = g
            s.t -= lag
            return s.t >= lo && s.t <= hi ? s : nil
        }
    }

    /// Keadaan di sampel pertama: kecepatan GPS pertama ditarik mundur dengan sensor gerak. Saat berhenti
    /// iPhone kadang tidak memberi kecepatan, jadi data GPS pertama bisa baru datang setelah motor jalan.
    private static func initialState(imu: [DynoImu], along: [Double], first: DynoGps) -> DynoKalman {
        var gained = 0.0
        for i in imu.indices.dropFirst() where imu[i].t <= first.t {
            gained += along[i] * (imu[i].t - imu[i - 1].t)
        }
        return DynoKalman(speed: max(0, first.speedMs - gained), sigma: max(2.0, first.sigmaMs))
    }

    /// Mencoba telat 0-1,2 detik dan memilih yang paling cocok dengan sensor gerak.
    private static func estimateGpsLag(
        imu: [DynoImu], along: [Double], gps: [DynoGps], lo: Double, hi: Double
    ) -> Double {
        var best = (score: Double.infinity, lag: 0.0)
        for step in 0...12 {
            let lag = Double(step) * 0.1
            let fixes = shifted(gps, by: lag, lo: lo, hi: hi)
            guard let first = fixes.first else { continue }
            var kf = initialState(imu: imu, along: along, first: first)
            var score = 0.0
            var g = 0
            for i in imu.indices {
                if i > 0 { kf.predict(accel: along[i], dt: imu[i].t - imu[i - 1].t) }
                while g < fixes.count && fixes[g].t <= imu[i].t {
                    let sigma = max(0.3, fixes[g].sigmaMs)
                    let s = kf.p00 + sigma * sigma
                    let r = fixes[g].speedMs - kf.v
                    score += r * r / s + log(s)
                    kf.update(speed: fixes[g].speedMs, sigma: sigma)
                    g += 1
                }
            }
            guard g > 0 else { continue }
            score /= Double(g)
            if score < best.score { best = (score, lag) }
        }
        return best.lag
    }

    /// Kalman maju lalu perhalus mundur (Rauch-Tung-Striebel).
    private static func smooth(
        imu: [DynoImu], along: [Double], gps: [DynoGps], first: DynoGps
    ) -> (speed: [Double], bias: [Double]) {
        let count = imu.count
        var kf = initialState(imu: imu, along: along, first: first)
        var predicted: [DynoKalman] = []
        var filtered: [DynoKalman] = []
        predicted.reserveCapacity(count)
        filtered.reserveCapacity(count)
        var g = 0
        for i in 0..<count {
            if i > 0 {
                kf.predict(accel: along[i], dt: imu[i].t - imu[i - 1].t)
            }
            predicted.append(kf)
            while g < gps.count && gps[g].t <= imu[i].t {
                kf.update(speed: gps[g].speedMs, sigma: max(0.3, gps[g].sigmaMs))
                g += 1
            }
            filtered.append(kf)
        }

        var v = filtered.map { $0.v }
        var b = filtered.map { $0.b }
        guard count > 1 else { return (v, b) }
        for i in stride(from: count - 2, through: 0, by: -1) {
            let dt = imu[i + 1].t - imu[i].t
            let f = filtered[i]
            let p = predicted[i + 1]
            let det = p.p00 * p.p11 - p.p01 * p.p01
            guard det > 1e-15 else { continue }
            // C = Pf * F^T * inv(Pp), F = [1 -dt; 0 1]
            let a00 = f.p00 - dt * f.p01
            let a10 = f.p01 - dt * f.p11
            let c00 = (a00 * p.p11 - f.p01 * p.p01) / det
            let c01 = (f.p01 * p.p00 - a00 * p.p01) / det
            let c10 = (a10 * p.p11 - f.p11 * p.p01) / det
            let c11 = (f.p11 * p.p00 - a10 * p.p01) / det
            let dv = v[i + 1] - p.v
            let db = b[i + 1] - p.b
            v[i] = f.v + c00 * dv + c01 * db
            b[i] = f.b + c10 * dv + c11 * db
        }
        return (v, b)
    }

    private static func movingAverage(_ t: [Double], _ x: [Double], half: Double) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(x.count)
        var lo = 0, hi = 0
        var sum = 0.0
        for i in x.indices {
            while hi < x.count && t[hi] <= t[i] + half { sum += x[hi]; hi += 1 }
            while t[lo] < t[i] - half { sum -= x[lo]; lo += 1 }
            out.append(sum / Double(hi - lo))
        }
        return out
    }

    private static func rpm(at t: Double, in ecu: [DynoEcu], from e: inout Int) -> Double {
        guard !ecu.isEmpty else { return 0 }
        while e + 1 < ecu.count && ecu[e + 1].t <= t { e += 1 }
        let a = ecu[e]
        guard e + 1 < ecu.count, t > a.t else { return Double(a.rpm) }
        let b = ecu[e + 1]
        let k = (t - a.t) / max(1e-6, b.t - a.t)
        return Double(a.rpm) + k * Double(b.rpm - a.rpm)
    }

    private static func meanCourse(_ gps: [DynoGps]) -> Double? {
        let c = gps.compactMap { $0.courseDeg }
        guard !c.isEmpty else { return nil }
        let s = c.reduce(0) { $0 + sin($1 * .pi / 180) }
        let k = c.reduce(0) { $0 + cos($1 * .pi / 180) }
        let d = atan2(s, k) * 180 / .pi
        return d < 0 ? d + 360 : d
    }

    private static func rollingTime(
        _ t: [Double], _ v: [Double], fromKmh: Double, toKmh: Double, since: Double, until: Double
    ) -> Double? {
        guard let a = crossing(t, v, fromKmh / 3.6, since: since, until: until),
              let b = crossing(t, v, toKmh / 3.6, since: a, until: until) else { return nil }
        return b - a
    }

    /// Saat pertama kecepatan melewati target dari bawah.
    private static func crossing(_ t: [Double], _ v: [Double], _ target: Double, since: Double, until: Double) -> Double? {
        for i in v.indices.dropFirst() where t[i - 1] >= since && t[i] <= until {
            if v[i - 1] < target && v[i] >= target {
                return t[i - 1] + (target - v[i - 1]) / (v[i] - v[i - 1]) * (t[i] - t[i - 1])
            }
        }
        return nil
    }
}
