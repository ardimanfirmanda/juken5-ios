import Foundation

// Uji DynoEngine.swift dengan tarikan simulasi yang tenaga aslinya diketahui.
// Jalankan di Mac: swiftc Juken5/Models/DynoEngine.swift Juken5/Models/CvtAdvisor.swift Tests/DynoCheck/main.swift -o /tmp/dyno && /tmp/dyno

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

// 6. Saran CVT. Kurva buatan: RPM tertahan di `hold` sampai `top` km/jam, lalu rasio tetap.
func cvtCurve(hold: Double, top: Double, peakRpm: Double, drift: Double = 0, to: Double = 96) -> [DynoCurvePoint] {
    stride(from: 20.0, through: to, by: 2).map { v in
        let end = hold + drift
        let rpm = v <= top ? hold + drift * (v - 20) / (top - 20) : end * v / top
        return DynoCurvePoint(speedKmh: v, hp: 9 * (1 - pow((rpm - peakRpm) / 4000, 2)), rpm: rpm + 40 * sin(v))
    }
}
let roller12 = DynoCvt(rollerGram: 12)
let low = cvtCurve(hold: 7000, top: 70, peakRpm: 8500)
let phase = CvtAdvisor.shiftPhase(low)
check(abs((phase?.rpm ?? 0) - 7000) < 100 && abs((phase?.toKmh ?? 0) - 70) <= 6, "fase geser terbaca (\(phase?.rpm ?? 0) RPM sampai \(phase?.toKmh ?? 0))")
check(abs(CvtAdvisor.rollerFor(targetRpm: 8000, currentRpm: 7500, currentGram: 12) - 10.55) < 0.01, "rumus berat roller")

let auto = CvtAdvisor.advise(curve: low, cvt: roller12, targetRpm: 0, limiterRpm: nil)
check(auto.first?.title == "Coba roller lebih ringan: 11 g", "RPM terlalu rendah: \(auto.first?.title ?? "-")")
check(auto.count == 1, "RPM stabil: tidak ada saran per CVT")
let heavy = CvtAdvisor.advise(curve: cvtCurve(hold: 9000, top: 70, peakRpm: 8000), cvt: roller12, targetRpm: 8000, limiterRpm: nil)
check(heavy.first?.title == "Coba roller lebih berat: 13 g", "RPM terlalu tinggi: \(heavy.first?.title ?? "-")")
let fit = CvtAdvisor.advise(curve: cvtCurve(hold: 8400, top: 70, peakRpm: 8500), cvt: roller12, targetRpm: 8500, limiterRpm: nil)
check(fit.first?.kind == .good, "RPM pas: \(fit.first?.title ?? "-")")
let over = CvtAdvisor.advise(curve: cvtCurve(hold: 8600, top: 70, peakRpm: 8200), cvt: roller12, targetRpm: 0, limiterRpm: nil)
check(over.first?.kind == .good, "HP turun di RPM atas: tidak disuruh lebih ringan")
let capped = CvtAdvisor.advise(curve: low, cvt: roller12, targetRpm: 9500, limiterRpm: 7400)
check(capped.first?.kind == .good && capped.first?.detail.contains("limiter") == true, "target dibatasi limiter")
let unknown = CvtAdvisor.advise(curve: cvtCurve(hold: 7000, top: 70, peakRpm: 8500, to: 68), cvt: roller12, targetRpm: 0, limiterRpm: nil)
check(unknown.first?.kind == .info, "data kurang: tidak menebak")
let noGram = CvtAdvisor.advise(curve: low, cvt: nil, targetRpm: 0, limiterRpm: nil)
check(noGram.first?.title == "Coba roller lebih ringan", "roller kosong: arah saja")
check(CvtAdvisor.advise(curve: Array(low.prefix(4)), cvt: roller12, targetRpm: 0, limiterRpm: nil).first?.kind == .info, "tarikan pendek: minta data lagi")
check(CvtAdvisor.advise(curve: [], cvt: nil, targetRpm: 0, limiterRpm: nil).count == 1, "kurva kosong aman")
let droop = CvtAdvisor.advise(curve: cvtCurve(hold: 8500, top: 70, peakRpm: 8200, drift: -800), cvt: roller12, targetRpm: 8100, limiterRpm: nil)
check(droop.contains { $0.detail.contains("lebih keras") }, "RPM turun: per CVT lebih keras")
let rise = CvtAdvisor.advise(curve: cvtCurve(hold: 7600, top: 70, peakRpm: 8200, drift: 900), cvt: roller12, targetRpm: 8100, limiterRpm: nil)
check(rise.contains { $0.detail.contains("lebih empuk") }, "RPM naik: per CVT lebih empuk")
let strong = low.map { DynoCurvePoint(speedKmh: $0.speedKmh, hp: $0.hp * ($0.speedKmh < 46 ? 1.1 : 1), rpm: $0.rpm) }
let lines = CvtAdvisor.compare(nameA: "A", strong, nameB: "B", low)
check(lines.count == 3 && lines[0].contains("A lebih kuat 10%") && lines[2].contains("seri"), "kesimpulan dua setelan")
// Lewat jalur lengkap: kurva dari analisa tarikan tidak boleh membuat saran macet
if let p = pull(simulate(seed: 21)) {
    check(!CvtAdvisor.advise(curve: p.curve, cvt: roller12, targetRpm: 0, limiterRpm: 11000).isEmpty, "saran dari tarikan simulasi")
}
let oldJson = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","date":0,"setup":"A","config":{"bikeKg":112,"riderKg":70,"cda":0.6},"durationSec":5,"startKmh":20,"endKmh":60,"gpsSigmaMs":0.3,"gpsLagSec":0,"points":[]}"#
check((try? JSONDecoder().decode(DynoPull.self, from: Data(oldJson.utf8)))?.setup == "A", "tarikan v3.5.0 tetap terbaca")

print(failures == 0 ? "SEMUA LULUS" : "GAGAL: \(failures)")
exit(failures == 0 ? 0 : 1)
