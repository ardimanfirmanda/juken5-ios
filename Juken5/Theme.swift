import Foundation
import SwiftUI

enum JukenTheme {
    static let bg = Color(red: 0.035, green: 0.051, blue: 0.078)
    static let surface = Color(red: 0.071, green: 0.098, blue: 0.141)
    static let surfaceElevated = Color(red: 0.106, green: 0.141, blue: 0.200)
    static let border = Color(red: 0.165, green: 0.216, blue: 0.298)

    static let green = Color(red: 0.063, green: 0.725, blue: 0.506)   // BRT Racing Emerald
    static let amber = Color(red: 0.961, green: 0.620, blue: 0.043)   // Racing Amber
    static let red = Color(red: 0.937, green: 0.267, blue: 0.267)     // Redline
    static let cyan = Color(red: 0.024, green: 0.714, blue: 0.831)    // Telemetry Cyan
    static let purple = Color(red: 0.659, green: 0.333, blue: 0.969)  // Ignition Violet

    static let textPrimary = Color(red: 0.965, green: 0.976, blue: 0.988)
    static let textSecondary = Color(red: 0.580, green: 0.639, blue: 0.722)
    static let textMuted = Color(red: 0.392, green: 0.455, blue: 0.545)

    /// Warna sel heatmap 2D berdasarkan jenis tabel (0.0 .. 1.0 atau nilai bertanda).
    static func heatmapColor(kind: Map2DKind, value: Double) -> Color {
        switch kind {
        case .fuelCorrection:
            if abs(value) < 0.5 {
                return Color(red: 0.10, green: 0.15, blue: 0.22)
            } else if value > 0 {
                let t = min(1.0, value / 25.0)
                return Color(red: 0.10 + 0.75 * t, green: 0.28 + 0.22 * (1.0 - t), blue: 0.16)
            } else {
                let t = min(1.0, abs(value) / 25.0)
                return Color(red: 0.08, green: 0.22 + 0.25 * t, blue: 0.38 + 0.48 * t)
            }
        case .baseMap, .effectivePulse:
            let t = max(0.0, min(1.0, (value - 0.9) / 9.8))
            return rampColor(t)
        case .ignitionTiming:
            let t = max(0.0, min(1.0, (value - 8.0) / 36.0))
            return rampColor(t)
        case .injectorTiming:
            let t = max(0.0, min(1.0, value / 360.0))
            return rampColor(t)
        case .afrTarget:
            if value <= 0.1 { return Color(red: 0.10, green: 0.14, blue: 0.20) }
            if value < 12.2 { return Color(red: 0.12, green: 0.36, blue: 0.68) }
            if value <= 13.4 { return Color(red: 0.08, green: 0.52, blue: 0.36) }
            if value <= 14.8 { return Color(red: 0.58, green: 0.42, blue: 0.08) }
            return Color(red: 0.68, green: 0.18, blue: 0.20)
        }
    }

    static func afrColor(_ afr: Double) -> Color {
        if afr < 12.2 { return cyan }
        if afr <= 13.4 { return green }
        if afr <= 14.9 { return amber }
        return red
    }

    static func afrZoneLabel(_ afr: Double) -> String {
        if afr < 12.2 { return "RICH" }
        if afr <= 13.4 { return "POWER" }
        if afr <= 14.9 { return "STOICH" }
        return "LEAN"
    }

    /// Normalisasi logaritmik agar sel yang baru dilewati 1–3 kali tetap tampak jelas
    /// meskipun sel langsam memiliki ratusan hitungan.
    static func trailIntensity(hits: Int, maxHits: Int) -> Double {
        guard hits > 0 else { return 0.0 }
        let denom = log1p(Double(max(12, maxHits)))
        guard denom > 0 else { return 1.0 }
        return max(0.05, min(1.0, log1p(Double(hits)) / denom))
    }

    /// Gradasi merah berkontras tinggi (rasio kontras >= 5.1:1 terhadap teks putih)
    /// dari merah marun gelap (jarang dilewati) hingga merah pekat (sering dilewati).
    static func trailFillColor(intensity rawT: Double) -> Color {
        let t = max(0.0, min(1.0, rawT))
        let r = 0.42 + 0.44 * t
        let g = 0.11 - 0.05 * t
        let b = 0.14 - 0.05 * t
        return Color(red: r, green: g, blue: b)
    }

    static func trailBorderColor(intensity rawT: Double) -> Color {
        let t = max(0.0, min(1.0, rawT))
        return Color(red: 1.0, green: 0.30 - 0.10 * t, blue: 0.32 - 0.10 * t)
            .opacity(0.45 + 0.45 * t)
    }

    private static func rampColor(_ t: Double) -> Color {
        if t < 0.35 {
            let k = t / 0.35
            return Color(red: 0.07 + 0.04 * k, green: 0.16 + 0.30 * k, blue: 0.30 + 0.18 * k)
        } else if t < 0.70 {
            let k = (t - 0.35) / 0.35
            return Color(red: 0.11 + 0.55 * k, green: 0.46 - 0.04 * k, blue: 0.48 - 0.36 * k)
        } else {
            let k = (t - 0.70) / 0.30
            return Color(red: 0.66 + 0.22 * k, green: 0.42 - 0.24 * k, blue: 0.12)
        }
    }
}

struct JukenCard<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(JukenTheme.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(JukenTheme.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct StatusPill: View {
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.14))
        .overlay(Capsule().stroke(color.opacity(0.4), lineWidth: 1))
        .clipShape(Capsule())
    }
}
