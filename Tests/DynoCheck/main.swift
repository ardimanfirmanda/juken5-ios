import Foundation

// Uji DynoEngine.swift dengan tarikan simulasi yang tenaga aslinya diketahui.
// Jalankan di Mac: swiftc Juken5/Models/DynoEngine.swift Tests/DynoCheck/main.swift -o /tmp/dyno && /tmp/dyno

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "LULUS  \(what)" : "GAGAL  \(what)")
    if !ok { failures += 1 }
}

struct Rng {
    var s: UInt64
    mutating func uniform() -> Double {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double(s >> 11) / Double(1 << 53)
    }
    mutating func gauss() -> Double {
        (-2 * log(max(1e-12, uniform()))).squareRoot() * cos(2 * .pi * uniform())
    }
}

let config = DynoConfig()

/// HP roda asli: naik sampai 9 HP di 60 km/jam lalu turun.
func truth(_ v: Double, _ scale: Double) -> Double {
    let k = v * 3.6
    let shape = k > 35 ? 1 - pow((k - 60) / 110, 2) : 1 - pow(25.0 / 110, 2)
    return scale * 9 * min(1, k / 35) * shape
}

struct Run {
    var imu: [DynoImu] = []
    var gps: [DynoGps] = []
    var ecu: [DynoEcu] = []
    var start = 3.0
    var end = 0.0
    var t60: Double?
}

func simulate(
    seed: UInt64, v0: Double = 20 / 3.6, scale: Double = 1, seconds: Double = 12,
    lag: Double = 0, bias: Double = 0.3, course: Double = 90, gpsWhenStopped: Bool = true
) -> Run {
    var r = Rng(s: seed &* 7919 &+ 17)
    var run = Run()
    run.end = run.start + seconds
    let heading = r.uniform() * 2 * .pi
    var v = v0, next = r.uniform()
    var speeds: [Double] = []
    for i in 0..<Int((run.end + 4) * 100) {
        let t = Double(i) * 0.01
        var a = 0.0
        if t >= run.start && t < run.end {
            let u = max(v, 0.5)
            let force = truth(u, scale) * DynoMath.wattPerHp / u
            let drag = 0.5 * DynoMath.airDensity * config.cda * v * v
            let roll = DynoMath.rollingCoef * config.totalKg * DynoMath.gravity
            a = min(3, (force - drag - roll) / (config.totalKg + DynoMath.wheelInertiaKg))
        } else if t >= run.end {
            a = -1
        }
        v = max(0, v + a * 0.01)
        speeds.append(v)
        if run.t60 == nil && v * 3.6 >= 60 { run.t60 = t - run.start }
        let fwd = a + bias + 2.5 * sin(2 * .pi * 37.3 * t) + 0.4 * r.gauss()
        let side = 0.4 * r.gauss()
        run.imu.append(DynoImu(t: t, x: fwd * cos(heading) - side * sin(heading), y: fwd * sin(heading) + side * cos(heading)))
        if i % 10 == 0 { run.ecu.append(DynoEcu(t: t, rpm: 7000 + Int(v * 50))) }
        if t >= next {
            next += 1
            let s = speeds[max(0, speeds.count - 1 - Int(lag * 100))]
            if s > 0 || gpsWhenStopped {
                run.gps.append(DynoGps(t: t, speedMs: max(0, s + 0.15 * r.gauss()), sigmaMs: 0.3, courseDeg: course))
            }
        }
    }
    return run
}

func analyze(_ r: Run, setup: String = "A") -> Result<DynoPull, DynoReject> {
    DynoMath.analyze(imu: r.imu, gps: r.gps, ecu: r.ecu, start: r.start, end: r.end, setup: setup, config: config, date: Date())
}

func pull(_ r: Run) -> DynoPull? {
    if case .success(let p) = analyze(r) { return p }
    return nil
}

func reject(_ r: Run) -> DynoReject? {
    if case .failure(let e) = analyze(r) { return e }
    return nil
}

// 1. Ketelitian puncak dan kurva, dengan dan tanpa GPS telat
for lag in [0.0, 0.5, 1.0] {
    var peaks: [Double] = [], curveErr: [Double] = [], lags: [Double] = []
    for seed in 1...20 {
        guard let p = pull(simulate(seed: UInt64(seed), lag: lag)), let peak = p.peak else { continue }
        peaks.append(peak.hp / 9 - 1)
        lags.append(p.gpsLagSec)
        let c = p.curve.filter { $0.speedKmh >= 30 }
        curveErr.append(c.reduce(0) { $0 + abs($1.hp - truth($1.speedKmh / 3.6, 1)) } / Double(max(1, c.count)))
    }
    check(peaks.count == 20, "telat \(lag): semua tarikan diterima")
    let n = Double(max(1, peaks.count))
    let mean = peaks.reduce(0, +) / n
    let worst = peaks.map { abs($0) }.max() ?? 9
    print("       puncak rata-rata \(mean * 100)%, terburuk \(worst * 100)%, kurva \(curveErr.reduce(0, +) / n) HP, telat ditaksir \(lags.reduce(0, +) / n)")
    check(abs(mean) < 0.05 && worst < 0.12, "telat \(lag): puncak HP")
    check(curveErr.reduce(0, +) / n < 0.4, "telat \(lag): bentuk kurva")
    check(abs(lags.reduce(0, +) / n - lag) < 0.2, "telat \(lag): taksiran telat GPS")
}

// 2. Dari diam: waktu 0-60, juga saat GPS tidak memberi kecepatan selama berhenti
for stopped in [true, false] {
    let r = simulate(seed: 5, v0: 0, seconds: 14, gpsWhenStopped: stopped)
    let p = pull(r)
    let err = abs((p?.time0to60 ?? 99) - (r.t60 ?? 0))
    print("       0-60 asli \(r.t60 ?? -1), terbaca \(p?.time0to60 ?? -1)")
    check(err < 0.6, "0-60 dari diam (GPS saat berhenti: \(stopped))")
}
check(pull(simulate(seed: 6))?.time0to60 == nil, "0-60 kosong bila tidak mulai dari berhenti")
let rolling = pull(simulate(seed: 6))
check((rolling?.points.first?.rpm ?? 0) > 7200, "RPM ikut tersimpan")

// 3. Penolakan
check(reject(simulate(seed: 1, seconds: 2)) == .tooShort, "tarikan pendek ditolak")
var noGps = simulate(seed: 1); noGps.gps = []
check(reject(noGps) == .gpsMissing, "tanpa GPS ditolak")
var gap = simulate(seed: 1); gap.imu.removeAll { $0.t > 6 && $0.t < 7 }
check(reject(gap) == .gpsMissing, "sensor gerak putus ditolak")
var weak = simulate(seed: 1)
weak.gps = weak.gps.map { var g = $0; g.sigmaMs = 3; return g }
check(reject(weak) == .gpsWeak, "GPS lemah ditolak")
var still = simulate(seed: 1, v0: 0, scale: 0, bias: 0.3)
still.gps = still.gps.map { var g = $0; g.speedMs = 0; return g }
check(reject(still) != nil, "motor diam (mode demo) ditolak")

// 4. Deteksi tarikan
var d = DynoPullDetector()
check(d.feed(t: 0, tps: 50) == nil && d.start == nil, "gas setengah bukan tarikan")
_ = d.feed(t: 1, tps: 90)
check(d.start == 1, "mulai saat gas penuh")
check(d.feed(t: 1.5, tps: 75) == nil && d.start == 1, "gas goyang sedikit tidak memutus")
let closed = d.feed(t: 2.2, tps: 20)
check(closed?.start == 1 && closed?.end == 2.2 && d.start == nil, "selesai saat gas ditutup")
_ = d.feed(t: 3, tps: 95)
let lost = d.tick(t: 4.5)
check(lost?.end == 3 && d.start == nil, "ECU putus menutup tarikan di data terakhir")

// 5. Rata-rata, dua arah, dan simpan-baca
if let a = pull(simulate(seed: 11, course: 90)), let b = pull(simulate(seed: 12, course: 268)),
   let c = pull(simulate(seed: 13, scale: 1.1, course: 88)) {
    check(DynoMath.hasBothDirections([a, b]) && !DynoMath.hasBothDirections([a, c]), "deteksi dua arah")
    let avg = DynoMath.averageCurve([a, b])
    check(!avg.isEmpty && avg.count <= min(a.curve.count, b.curve.count), "rata-rata kurva")
    let gain = (DynoMath.peak(c.curve)?.hp ?? 0) / (DynoMath.peak(avg)?.hp ?? 1)
    check(gain > 1.03 && gain < 1.17, "beda 10% antar setelan terlihat (\(gain))")
    let back = try? JSONDecoder().decode(DynoPull.self, from: JSONEncoder().encode(a))
    check(back?.points.count == a.points.count && back?.id == a.id, "simpan dan baca ulang")
} else {
    check(false, "tarikan pembanding")
}
check(DynoMath.averageCurve([]).isEmpty && DynoMath.peak([]) == nil, "data kosong aman")

print(failures == 0 ? "SEMUA LULUS" : "GAGAL: \(failures)")
exit(failures == 0 ? 0 : 1)
