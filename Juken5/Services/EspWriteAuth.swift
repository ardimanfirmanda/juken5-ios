import Foundation
import Security

/// Status otorisasi tulis ECU pada firmware ESP32-S3 v5.
///
/// Firmware v5 hanya menerima `@ESP:W_BEGIN/W_CHUNK/W_COMMIT` dari koneksi yang sudah
/// terotorisasi: link BLE yang sudah pairing passkey (PIN), atau koneksi apa pun yang sudah
/// mengirim `@ESP:AUTH;<PIN>`. Firmware v4 tidak mengenal perintah ini (tidak membalas).
enum EspWriteAuthState: Equatable {
    case unknown            // belum dicek pada koneksi ini
    case legacyFirmware     // firmware v4: tidak butuh PIN
    case authorized         // slot ini boleh tulis ECU
    case required           // perlu PIN
    case locked(Int)        // terlalu banyak PIN salah, terkunci N detik

    var label: String {
        switch self {
        case .unknown: return "BELUM DICEK"
        case .legacyFirmware: return "FIRMWARE v4 (TANPA PIN)"
        case .authorized: return "TEROTORISASI"
        case .required: return "PERLU PIN"
        case .locked(let s): return "TERKUNCI \(s) DTK"
        }
    }
}

/// Penyimpanan PIN perangkat di Keychain iOS (bukan UserDefaults) — hanya di perangkat ini,
/// tidak ikut backup iCloud.
enum EspPinKeychain {
    private static let service = "id.juken5logger.app.esp-pin"
    private static let account = "juken5-esp32-device-pin"

    static func isValid(_ pin: String) -> Bool {
        pin.count == 6 && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let pin = String(data: data, encoding: .utf8),
              isValid(pin) else { return nil }
        return pin
    }

    @discardableResult
    static func save(_ pin: String) -> Bool {
        guard isValid(pin), let data = pin.data(using: .utf8) else { return false }
        delete()
        let attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
