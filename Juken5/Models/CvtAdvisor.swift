import Foundation

/// Setelan CVT saat tarikan direkam. 0 = belum diisi.
struct DynoCvt: Codable, Hashable {
    /// Berat rata-rata satu roller (gram).
    var rollerGram: Double = 0
    /// Per CVT (rpm), misalnya 1000, 1500, 2000.
    var mainSpringRpm: Double = 0
    /// Per kampas ganda (rpm).
    var clutchSpringRpm: Double = 0
}

struct CvtAdvice: Equatable, Identifiable {
    enum Kind: Equatable { case good, change, info }

    var kind: Kind
    var title: String
    var detail: String
    var id: String { title }
}

/// Fase geser: pulley sedang berubah rasio, jadi RPM relatif tertahan sementara kecepatan naik.
struct CvtShiftPhase: Equatable {
    var rpm: Double
    var fromKmh: Double
    var toKmh: Double
    /// Perubahan RPM dari awal sampai akhir fase geser.
    var rpmDrift: Double
    /// Rata-rata HP di ujung akhir fase geser.
    var endHp: Double
    /// Bagian setelah fase geser, saat rasio sudah mentok dan RPM naik lagi bersama kecepatan.
    var after: [DynoCurvePoint]
}

enum CvtAdvisor {
    /// Selisih RPM yang masih dianggap pas.
    static let rpmTolerance = 200.0
    static let limiterMargin = 300.0
    private static let minShiftKmh = 20.0
    private static let minPhaseWidthKmh = 10.0
    private static let windowKmh = 6.0

    static func shiftPhase(_ curve: [DynoCurvePoint]) -> CvtShiftPhase? {
        // Kemiringan relatif: 0 = RPM tertahan (rasio bergeser), 1 = RPM sebanding kecepatan (rasio tetap)
        let shifting = curve.map { p -> Bool in
            guard p.speedKmh >= minShiftKmh, p.rpm > 0,
                  let slope = rpmSlope(curve.filter { abs($0.speedKmh - p.speedKmh) <= windowKmh }) else { return false }
            return slope * p.speedKmh / p.rpm < 0.5
        }

        var best: Range<Int>?
        var i = 0
        while i < curve.count {
            guard shifting[i] else { i += 1; continue }
            var j = i
            while j < curve.count && shifting[j] { j += 1 }
            if j - i > (best?.count ?? 0) { best = i..<j }
            i = j
        }
        guard let range = best else { return nil }
        let phase = Array(curve[range])
        guard let first = phase.first, let last = phase.last,
              last.speedKmh - first.speedKmh >= minPhaseWidthKmh,
              let slope = rpmSlope(phase) else { return nil }
        let rpms = phase.map { $0.rpm }.sorted()
        let tail = phase.suffix(3)
        return CvtShiftPhase(
            rpm: rpms[rpms.count / 2],
            fromKmh: first.speedKmh, toKmh: last.speedKmh,
            rpmDrift: slope * (last.speedKmh - first.speedKmh),
            endHp: tail.reduce(0) { $0 + $1.hp } / Double(tail.count),
            after: Array(curve[range.upperBound...])
        )
    }

    /// Gaya dorong roller sebanding berat x RPM², jadi berat x RPM² dijaga tetap.
    static func rollerFor(targetRpm: Double, currentRpm: Double, currentGram: Double) -> Double {
        let ratio = currentRpm / targetRpm
        return currentGram * ratio * ratio
    }

    /// - Parameters:
    ///   - targetRpm: RPM tenaga puncak mesin dari pengguna; 0 = ditaksir dari data.
    ///   - limiterRpm: limiter ECU; nil bila map belum dibaca.
    static func advise(
        curve: [DynoCurvePoint], cvt: DynoCvt?, targetRpm: Double, limiterRpm: Double?
    ) -> [CvtAdvice] {
        guard let phase = shiftPhase(curve) else {
            return [CvtAdvice(
                kind: .info, title: "Fase geser CVT belum terlihat",
                detail: "Butuh tarikan gas penuh yang lebih panjang, misalnya dari 20 sampai 80 km/jam."
            )]
        }
        let shiftText = "\(Int(phase.fromKmh))-\(Int(phase.toKmh)) km/jam"
        var out = [rollerAdvice(phase, shiftText, cvt: cvt, targetRpm: targetRpm, limiterRpm: limiterRpm)]

        if phase.rpmDrift <= -400 {
            out.append(CvtAdvice(
                kind: .change, title: "RPM turun saat kecepatan naik",
                detail: "Turun sekitar \(round50(-phase.rpmDrift)) RPM di \(shiftText). Per CVT satu tingkat lebih keras biasanya menahan RPM di kecepatan atas."
            ))
        } else if phase.rpmDrift >= 600 {
            out.append(CvtAdvice(
                kind: .change, title: "RPM terus naik selama geser",
                detail: "Naik sekitar \(round50(phase.rpmDrift)) RPM di \(shiftText). Per CVT mungkin terlalu keras; coba satu tingkat lebih empuk."
            ))
        }
        return out
    }

    private static func rollerAdvice(
        _ phase: CvtShiftPhase, _ shiftText: String, cvt: DynoCvt?, targetRpm: Double, limiterRpm: Double?
    ) -> CvtAdvice {
        let now = "CVT menahan mesin di sekitar \(round50(phase.rpm)) RPM pada \(shiftText)."
        var target = targetRpm
        var reason = "Target dari kamu: \(round50(targetRpm)) RPM."
        if target <= 0 {
            let higher = phase.after.filter { $0.rpm > phase.rpm + rpmTolerance }
            guard higher.count >= 3, let best = higher.max(by: { $0.hp < $1.hp }) else {
                return CvtAdvice(
                    kind: .info, title: "RPM terbaik mesin belum diketahui",
                    detail: now + " Isi target RPM, atau rekam setelan lain dengan roller beda 1 gram lalu bandingkan HP-nya."
                )
            }
            guard best.hp > phase.endHp * 1.04 else {
                return CvtAdvice(
                    kind: .good, title: "Belum ada tanda perlu roller lebih ringan",
                    detail: now + " Di RPM lebih tinggi HP tidak bertambah. Untuk memastikan, bandingkan dengan roller 1 gram lebih berat."
                )
            }
            target = best.rpm
            reason = "HP masih bertambah sampai sekitar \(round50(best.rpm)) RPM."
        }

        var limiterNote = ""
        if let limiter = limiterRpm, limiter > 0, target > limiter - limiterMargin {
            target = limiter - limiterMargin
            limiterNote = " Target dibatasi \(round50(target)) RPM supaya tidak menyentuh limiter."
        }
        let diff = target - phase.rpm
        guard abs(diff) > rpmTolerance else {
            return CvtAdvice(kind: .good, title: "Roller sudah pas", detail: "\(now) \(reason)\(limiterNote)")
        }

        let lighter = diff > 0
        let title = lighter ? "Coba roller lebih ringan" : "Coba roller lebih berat"
        guard let gram = cvt?.rollerGram, gram > 0 else {
            return CvtAdvice(
                kind: .change, title: title,
                detail: "\(now) \(reason)\(limiterNote) Isi berat roller supaya angkanya bisa dihitung."
            )
        }
        let ideal = rollerFor(targetRpm: target, currentRpm: phase.rpm, currentGram: gram)
        let rounded = (ideal * 2).rounded() / 2
        guard abs(rounded - gram) >= 0.5 else {
            return CvtAdvice(kind: .good, title: "Roller sudah dekat", detail: "\(now) \(reason)\(limiterNote)")
        }
        // Perkiraan kasar: melangkah paling banyak 1 gram lalu ukur lagi
        let step = lighter ? max(rounded, gram - 1) : min(rounded, gram + 1)
        let further = step == rounded ? "" : " Hitungan kasarnya mengarah ke \(gramText(rounded)) g, tapi jangan langsung loncat."
        return CvtAdvice(
            kind: .change, title: "\(title): \(gramText(step)) g",
            detail: "\(now) \(reason)\(limiterNote) Ganti dari \(gramText(gram)) g ke \(gramText(step)) g, lalu tes ulang.\(further)"
        )
    }

    /// Kesimpulan per bagian kecepatan antara dua setelan; selisih di bawah 5% dianggap seri.
    static func compare(nameA: String, _ a: [DynoCurvePoint], nameB: String, _ b: [DynoCurvePoint]) -> [String] {
        let other = Dictionary(uniqueKeysWithValues: b.map { ($0.speedKmh, $0.hp) })
        let same: [(speed: Double, a: Double, b: Double)] = a.compactMap { p in
            other[p.speedKmh].map { (speed: p.speedKmh, a: p.hp, b: $0) }
        }
        guard same.count >= 6 else { return [] }
        let size = same.count / 3
        let parts = [("bawah", same[0..<size]), ("tengah", same[size..<(2 * size)]), ("atas", same[(2 * size)...])]
        return parts.compactMap { (label, part) -> String? in
            guard let first = part.first, let last = part.last else { return nil }
            let hpA = part.reduce(0) { $0 + $1.a }
            let hpB = part.reduce(0) { $0 + $1.b }
            guard hpA > 0, hpB > 0 else { return nil }
            let pct = (hpA / hpB - 1) * 100
            let range = "Kecepatan \(label) (\(Int(first.speed))-\(Int(last.speed)) km/jam)"
            if abs(pct) < 5 { return "\(range): seri, selisih di bawah 5%." }
            let winner = pct > 0 ? nameA : nameB
            let gain = pct > 0 ? pct : (hpB / hpA - 1) * 100
            return "\(range): \(winner) lebih kuat \(Int(gain.rounded()))%."
        }
    }

    // MARK: Bagian dalam

    /// Kemiringan RPM per km/jam (regresi linear).
    private static func rpmSlope(_ points: [DynoCurvePoint]) -> Double? {
        guard points.count >= 4 else { return nil }
        let n = Double(points.count)
        let mx = points.reduce(0) { $0 + $1.speedKmh } / n
        let my = points.reduce(0) { $0 + $1.rpm } / n
        var sxx = 0.0
        var sxy = 0.0
        for p in points {
            sxx += (p.speedKmh - mx) * (p.speedKmh - mx)
            sxy += (p.speedKmh - mx) * (p.rpm - my)
        }
        return sxx > 0 ? sxy / sxx : nil
    }

    private static func round50(_ v: Double) -> Int {
        Int((v / 50).rounded()) * 50
    }

    private static func gramText(_ g: Double) -> String {
        let tenths = Int((g * 10).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10),\(tenths % 10)"
    }
}
