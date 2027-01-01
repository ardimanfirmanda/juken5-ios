import Foundation
import SwiftUI

// MARK: - Kontrol Emoticon GIF Layar Bulat GC9A01 (ESP32-S3)

enum CompanionDisplayMode: String, Codable, CaseIterable, Identifiable {
    case hud = "HUD"
    case clean = "CLEAN"
    case popup = "POPUP"
    case motec = "MOTEC"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hud: return "GIF + HUD"
        case .clean: return "GIF Penuh"
        case .popup: return "MoTeC + Popup"
        case .motec: return "MoTeC Saja"
        }
    }

    var subtitle: String {
        switch self {
        case .hud:
            return "Emoticon GIF di tengah layar bulat lengkap dengan LED RPM atas dan angka RPM, suhu, AFR, serta volt di bawah."
        case .clean:
            return "Animasi emoticon GIF besar memenuhi layar bulat GC9A01 tanpa teks HUD."
        case .popup:
            return "Tampilan utama MoTeC Matic saat normal, lalu otomatis memunculkan emoticon GIF saat redline, panas, brebet, atau diam lama."
        case .motec:
            return "Tampilan MoTeC Matic penuh tanpa popup emoticon GIF."
        }
    }
}

enum CompanionTintOption: String, Codable, CaseIterable, Identifiable {
    case auto = "AUTO"
    case white = "F8FAFC"
    case cyan = "22D3EE"
    case amber = "F59E0B"
    case red = "EF4444"
    case green = "10B981"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "Otomatis"
        case .white: return "Putih"
        case .cyan: return "Cyan"
        case .amber: return "Amber"
        case .red: return "Merah"
        case .green: return "Hijau"
        }
    }

    var swatchColor: Color {
        switch self {
        case .auto: return JukenTheme.cyan
        case .white: return Color.white
        case .cyan: return JukenTheme.cyan
        case .amber: return JukenTheme.amber
        case .red: return JukenTheme.red
        case .green: return JukenTheme.green
        }
    }
}

enum CompanionGifCategory: String, CaseIterable, Identifiable {
    case all = "Semua"
    case motor = "Motor"
    case wajah = "Wajah"
    case dasai = "Dasai"
    case anime = "Anime"

    var id: String { rawValue }
}

enum CompanionConditionId: String, Codable, CaseIterable, Identifiable {
    case boot
    case eculost
    case overheat
    case hot
    case brebet
    case redline
    case highrpm
    case rec
    case sleepy
    case normal

    var id: String { rawValue }

    var priority: Int {
        switch self {
        case .boot: return 0
        case .eculost: return 1
        case .overheat: return 2
        case .hot: return 3
        case .brebet: return 4
        case .redline: return 5
        case .highrpm: return 6
        case .rec: return 7
        case .sleepy: return 8
        case .normal: return 9
        }
    }

    var title: String {
        switch self {
        case .boot: return "Kontak ON / Boot"
        case .eculost: return "ECU Putus / Standby"
        case .overheat: return "Overheat Kritis"
        case .hot: return "Mesin Panas"
        case .brebet: return "Brebet / Lean / Volt"
        case .redline: return "Redline / Limiter"
        case .highrpm: return "Tarikan Kencang"
        case .rec: return "Rekam MicroSD"
        case .sleepy: return "Diam Lama / Ngantuk"
        case .normal: return "Langsam Normal"
        }
    }

    var triggerText: String {
        switch self {
        case .boot: return "3 detik awal menyala"
        case .eculost: return "ECU belum tersambung"
        case .overheat: return "Suhu EOT > 115 °C"
        case .hot: return "Suhu EOT > 105 °C"
        case .brebet: return "AFR > 15.5, < 11.7, Volt < 12V"
        case .redline: return "RPM >= 11000"
        case .highrpm: return "RPM >= 8000"
        case .rec: return "Rekam MicroSD aktif"
        case .sleepy: return "RPM 0 lebih dari 8 detik"
        case .normal: return "Kondisi mesin sehat"
        }
    }

    var defaultGifFile: String {
        switch self {
        case .boot: return "speed.gif"
        case .eculost: return "chong_mat.gif"
        case .overheat: return "xi_khoi.gif"
        case .hot: return "angry.gif"
        case .brebet: return "scared.gif"
        case .redline: return "xi_lua.gif"
        case .highrpm: return "angry3.gif"
        case .rec: return "devil_eyes.gif"
        case .sleepy: return "sleepy.gif"
        case .normal: return "mac_dinh.gif"
        }
    }

    var isAlertPopup: Bool {
        self != .rec && self != .normal
    }

    var accentColor: Color {
        switch self {
        case .boot, .normal: return JukenTheme.cyan
        case .eculost: return JukenTheme.textSecondary
        case .overheat, .brebet, .redline: return JukenTheme.red
        case .hot, .highrpm: return JukenTheme.amber
        case .rec: return JukenTheme.purple
        case .sleepy: return Color(red: 0.376, green: 0.647, blue: 0.980)
        }
    }

    var symbolName: String {
        switch self {
        case .boot: return "power.circle.fill"
        case .eculost: return "wifi.slash"
        case .overheat: return "flame.fill"
        case .hot: return "thermometer.medium"
        case .brebet: return "exclamationmark.triangle.fill"
        case .redline: return "bolt.fill"
        case .highrpm: return "speedometer"
        case .rec: return "record.circle.fill"
        case .sleepy: return "moon.zzz.fill"
        case .normal: return "face.smiling.fill"
        }
    }
}

struct CompanionGifItem: Identifiable, Hashable {
    let file: String
    var id: String { file }

    var key: String {
        file.hasSuffix(".gif") ? String(file.dropLast(4)) : file
    }

    var category: CompanionGifCategory {
        let k = key.lowercased()
        let motorPrefixes = ["speed", "turbo", "car", "wheels", "police", "den_giao", "den_pha", "xi_lua", "xi_khoi", "neon", "rain"]
        if motorPrefixes.contains(where: { k.hasPrefix($0) }) { return .motor }
        let dasaiPrefixes = ["dasai", "intro", "lb", "mochi", "mac_dinh"]
        if dasaiPrefixes.contains(where: { k.hasPrefix($0) }) { return .dasai }
        let wajahPrefixes = [
            "angry", "cry", "cuoi", "devil", "distracted", "gian", "hand_some",
            "happy", "hat_xi", "hehe", "keep_it", "leu", "love", "nheo", "nhin",
            "scared", "sleepy", "smile", "star", "uwu", "yelling", "chong_mat"
        ]
        if wajahPrefixes.contains(where: { k.hasPrefix($0) }) { return .wajah }
        return .anime
    }
}

struct CompanionQuickReaction: Identifiable {
    let id: String
    let label: String
    let gifFile: String
    let symbol: String
    let color: Color
}

enum CompanionGifCatalog {
    /// Daftar lengkap 71 file GIF asli 128x64 dari koleksi lokal pengguna.
    static let allFiles: [String] = [
        "angry.gif", "angry2.gif", "angry3.gif", "aot.gif", "bee.gif", "car.gif",
        "chong_mat.gif", "cry.gif", "cry2.gif", "cuoi_khinh_bi.gif", "dasai.gif",
        "dasai2.gif", "demon_slayer.gif", "den_giao_thong.gif", "den_pha.gif",
        "devil.gif", "devil_2.gif", "devil_eyes.gif", "distracted.gif", "egg.gif",
        "gian_du.gif", "gundam.gif", "hand_some.gif", "happy_2.gif", "hat_xi.gif",
        "hat_xi_2.gif", "hehe.gif", "intro.gif", "intro_3.gif", "keep_it_up.gif",
        "LB.gif", "LB_intro.gif", "LB_Star.gif", "leu_leu.gif", "love.gif",
        "love2.gif", "mac_dinh.gif", "mochi.gif", "mochidoo.gif", "music.gif",
        "neon.gif", "nheo_mat.gif", "nhin_ben_phai.gif", "nhin_ben_trai.gif",
        "nhin_xuong.gif", "noname.gif", "police.gif", "pong.gif", "rain.gif",
        "sakura.gif", "samurai.gif", "scared.gif", "sleepy.gif", "smile.gif",
        "speed.gif", "speed2.gif", "speed3.gif", "star.gif", "sung_nuoc.gif",
        "sung_nuoc_2.gif", "sushi.gif", "thong_long.gif", "thu_nho.gif",
        "turbo.gif", "up_size_down.gif", "UwU.gif", "wheels.gif", "xi_khoi.gif",
        "xi_lua.gif", "yakura.gif", "yelling.gif"
    ]

    static let allItems: [CompanionGifItem] = allFiles.map { CompanionGifItem(file: $0) }

    static let quickReactions: [CompanionQuickReaction] = [
        CompanionQuickReaction(id: "love", label: "Love", gifFile: "love.gif", symbol: "heart.fill", color: JukenTheme.red),
        CompanionQuickReaction(id: "happy", label: "Senang", gifFile: "happy_2.gif", symbol: "face.smiling.fill", color: JukenTheme.green),
        CompanionQuickReaction(id: "angry", label: "Marah", gifFile: "angry.gif", symbol: "flame.fill", color: JukenTheme.amber),
        CompanionQuickReaction(id: "devil", label: "Devil", gifFile: "devil_eyes.gif", symbol: "eye.fill", color: JukenTheme.purple),
        CompanionQuickReaction(id: "speed", label: "Gaspol", gifFile: "speed2.gif", symbol: "bolt.fill", color: JukenTheme.amber),
        CompanionQuickReaction(id: "xilua", label: "Api", gifFile: "xi_lua.gif", symbol: "sparkles", color: JukenTheme.red),
        CompanionQuickReaction(id: "sleepy", label: "Ngantuk", gifFile: "sleepy.gif", symbol: "moon.zzz.fill", color: JukenTheme.cyan),
        CompanionQuickReaction(id: "dasai", label: "Dasai", gifFile: "dasai.gif", symbol: "star.fill", color: JukenTheme.cyan)
    ]
}

struct CompanionGifConfig: Codable, Equatable {
    var displayMode: CompanionDisplayMode = .hud
    var tint: CompanionTintOption = .auto
    var mappings: [String: String]

    init(
        displayMode: CompanionDisplayMode = .hud,
        tint: CompanionTintOption = .auto,
        mappings: [String: String]? = nil
    ) {
        self.displayMode = displayMode
        self.tint = tint
        if let custom = mappings {
            var merged = Self.defaultMappings
            for (k, v) in custom where CompanionGifCatalog.allFiles.contains(v) {
                merged[k] = v
            }
            self.mappings = merged
        } else {
            self.mappings = Self.defaultMappings
        }
    }

    static var defaultMappings: [String: String] {
        var dict: [String: String] = [:]
        for cond in CompanionConditionId.allCases {
            dict[cond.rawValue] = cond.defaultGifFile
        }
        return dict
    }

    func gifFile(for cond: CompanionConditionId) -> String {
        mappings[cond.rawValue] ?? cond.defaultGifFile
    }

    mutating func setGifFile(_ file: String, for cond: CompanionConditionId) {
        mappings[cond.rawValue] = file
    }

    func exportMappingJSON() -> String {
        var lines: [String] = ["{"]
        let all = CompanionConditionId.allCases
        for (idx, cond) in all.enumerated() {
            let comma = idx < all.count - 1 ? "," : ""
            lines.append("  \"\(cond.rawValue)\": \"\(gifFile(for: cond))\"\(comma)")
        }
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    /// Evaluasi kondisi aktif berdasarkan data telemetri langsung (identik dengan simulator HTML).
    static func evaluateLiveCondition(
        ecuConnected: Bool,
        live: LiveTelemetry,
        espRecording: Bool
    ) -> CompanionConditionId {
        if !ecuConnected { return .eculost }
        if live.eot > 115.0 { return .overheat }
        if live.eot > 105.0 { return .hot }
        let running = live.rpm >= 1200
        // AFR sensor mati (20,0) dan AFR miskin saat engine brake bukan gejala brebet
        let decel = live.tps <= 1 && live.rpm > 2500
        var faultAfr = false
        if running, let afr = live.validAfr {
            faultAfr = afr < 11.7 || (live.tps >= 15 && afr > 15.0) || (!decel && afr > 15.5)
        }
        let faultVolt = live.vBat > 5.0 && (live.vBat < 12.0 || live.vBat > 15.0)
        if faultAfr || faultVolt { return .brebet }
        if live.rpm >= 11000 { return .redline }
        if live.rpm >= 8000 { return .highrpm }
        if espRecording { return .rec }
        if live.rpm == 0 { return .sleepy }
        return .normal
    }
}

enum CompanionFirmwareLinkStatus: Equatable {
    case unknown
    case supported(activeGif: String)
    case unsupported

    var badgeText: String {
        switch self {
        case .unknown: return "BELUM DICEK"
        case .supported: return "ESP32 SIAP GIF"
        case .unsupported: return "SIAP SYNC v5+"
        }
    }
}
