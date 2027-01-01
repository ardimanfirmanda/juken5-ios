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

    /// "--" bila sensor AFR mati atau pembacaannya di luar rentang.
    static func afrText(_ afr: Double) -> String {
        AfrSignal.isValid(afr) ? JukenFormat.fixed1(afr) : "--"
    }

    static func afrColor(_ afr: Double) -> Color {
        guard AfrSignal.isValid(afr) else { return textMuted }
        if afr < 12.2 { return cyan }
        if afr <= 13.4 { return green }
        if afr <= 14.9 { return amber }
        return red
    }

    static func afrZoneLabel(_ afr: Double) -> String {
        guard AfrSignal.isValid(afr) else { return "TIDAK TERBACA" }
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

    /// Gradasi merah berkontras tinggi (rasio kontras >= 5.7:1 terhadap teks putih tunggal)
    /// dari merah marun gelap (jarang dilewati) hingga merah pekat (sering dilewati).
    static func trailFillColor(intensity rawT: Double) -> Color {
        let t = max(0.0, min(1.0, rawT))
        let r = 0.42 + 0.39 * t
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

// MARK: - Info Versi Aplikasi (dibaca dari Info.plist, tidak perlu ditulis manual di setiap halaman)

enum AppInfo {
    static var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "-"
    }
}

// MARK: - Banner Koneksi Bersama (dipakai di tab Shortcut & Pro Tuning saat belum terhubung)

struct DisconnectedBanner: View {
    @EnvironmentObject private var store: JukenStore
    let onOpenSettings: () -> Void

    var body: some View {
        JukenCard(padding: 10) {
            HStack(spacing: 10) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(JukenTheme.red)
                    .frame(width: 30, height: 30)
                    .background(JukenTheme.red.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text("BELUM TERHUBUNG KE ESP32")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.textPrimary)
                    Text(store.connectionStage)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(JukenTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    store.connectSelectedMode()
                } label: {
                    Text("SAMBUNG")
                        .font(.system(size: 11, weight: .black))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(JukenTheme.amber)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 14, weight: .bold))
                        .padding(8)
                        .background(JukenTheme.surfaceElevated)
                        .foregroundColor(JukenTheme.textSecondary)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.border, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }
}

// MARK: - Komponen Ketik Angka Manual Universal (Tap-to-Type)

struct NumericEditSpec: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let unit: String
    let initialValue: Double
    let minValue: Double
    let maxValue: Double
    let decimals: Int
    let onCommit: (Double) -> Void

    var allowsNegative: Bool { minValue < 0 }

    func formatValue(_ v: Double) -> String {
        switch decimals {
        case 0: return "\(Int(v.rounded()))"
        case 1: return JukenFormat.fixed1(v)
        default: return JukenFormat.fixed2(v)
        }
    }
}

struct EditableValuePill: View {
    let text: String
    let isEditable: Bool
    var fontSize: CGFloat = 15
    var accent: Color = JukenTheme.textPrimary
    var onWhiteTrail: Bool = false
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                Text(text)
                    .font(.system(size: fontSize, weight: .black, design: .monospaced))
                    .foregroundColor(onWhiteTrail ? .white : accent)
                    .lineLimit(1)
                if isEditable {
                    Image(systemName: "pencil")
                        .font(.system(size: max(9, fontSize * 0.62), weight: .bold))
                        .foregroundColor(onWhiteTrail ? JukenTheme.amber : JukenTheme.amber.opacity(0.9))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(onWhiteTrail ? Color.black.opacity(0.36) : JukenTheme.surfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isEditable ? JukenTheme.amber.opacity(0.55) : JukenTheme.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}

struct ManualNumericSheet: View {
    let spec: NumericEditSpec
    @Environment(\.dismiss) private var dismiss
    @State private var inputText: String = ""
    @FocusState private var isFocused: Bool

    private var parsedValue: Double? {
        let normalized = inputText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty, normalized != "-", normalized != "." else { return nil }
        return Double(normalized)
    }

    private var clampedValue: Double? {
        guard let v = parsedValue else { return nil }
        return max(spec.minValue, min(spec.maxValue, v))
    }

    private var isOutOfBounds: Bool {
        guard let v = parsedValue else { return false }
        return v < spec.minValue - 0.0001 || v > spec.maxValue + 0.0001
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(spec.title)
                        .font(.system(size: 14, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    if !spec.subtitle.isEmpty {
                        Text(spec.subtitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(JukenTheme.textSecondary)
                    }
                }
                Spacer()
                Text("Rentang \(spec.formatValue(spec.minValue)) – \(spec.formatValue(spec.maxValue))\(spec.unit.isEmpty ? "" : " \(spec.unit)")")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(JukenTheme.surfaceElevated)
                    .foregroundColor(JukenTheme.cyan)
                    .clipShape(Capsule())
            }

            HStack(spacing: 8) {
                if spec.allowsNegative {
                    Button {
                        toggleMinusSign()
                    } label: {
                        Text("±")
                            .font(.system(size: 20, weight: .black, design: .monospaced))
                            .frame(width: 46, height: 48)
                            .background(inputText.hasPrefix("-") ? JukenTheme.red.opacity(0.28) : JukenTheme.surfaceElevated)
                            .foregroundColor(inputText.hasPrefix("-") ? JukenTheme.red : JukenTheme.textPrimary)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(JukenTheme.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }

                HStack(spacing: 6) {
                    TextField(spec.formatValue(spec.initialValue), text: $inputText)
                        .keyboardType(spec.decimals == 0 ? .numberPad : .decimalPad)
                        .focused($isFocused)
                        .font(.system(size: 24, weight: .black, design: .monospaced))
                        .foregroundColor(JukenTheme.textPrimary)

                    if !spec.unit.isEmpty {
                        Text(spec.unit)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                    }

                    if !inputText.isEmpty {
                        Button {
                            inputText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundColor(JukenTheme.textMuted)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 48)
                .background(JukenTheme.surfaceElevated)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(JukenTheme.amber.opacity(0.65), lineWidth: 1.3))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            if isOutOfBounds, let clamped = clampedValue {
                Text("Nilai di luar batas aman, otomatis disesuaikan ke \(spec.formatValue(clamped))\(spec.unit.isEmpty ? "" : " \(spec.unit)").")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(JukenTheme.amber)
            } else {
                Text("Nilai sebelumnya: \(spec.formatValue(spec.initialValue))\(spec.unit.isEmpty ? "" : " \(spec.unit)")")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(JukenTheme.textMuted)
            }

            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Text("BATAL")
                        .font(.system(size: 13, weight: .heavy))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(JukenTheme.surfaceElevated)
                        .foregroundColor(JukenTheme.textSecondary)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                Button {
                    if let finalVal = clampedValue {
                        spec.onCommit(finalVal)
                        dismiss()
                    }
                } label: {
                    Text("SIMPAN ANGKA")
                        .font(.system(size: 13, weight: .heavy))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(clampedValue != nil ? JukenTheme.green : JukenTheme.surfaceElevated)
                        .foregroundColor(clampedValue != nil ? .black : JukenTheme.textMuted)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .disabled(clampedValue == nil)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(JukenTheme.bg.ignoresSafeArea())
        .presentationDetents([.height(260)])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .onAppear {
            inputText = spec.formatValue(spec.initialValue)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                isFocused = true
            }
        }
    }

    private func toggleMinusSign() {
        let trimmed = inputText.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("-") {
            inputText = String(trimmed.dropFirst())
        } else if trimmed.isEmpty {
            inputText = "-"
        } else {
            inputText = "-" + trimmed
        }
    }
}
