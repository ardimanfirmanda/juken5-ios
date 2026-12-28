import Foundation

/// Catatan isi ECU yang ditulis aplikasi ini, terikat pada satu Golden Backup.
/// Golden Backup sendiri tidak pernah diubah, jadi "Kembalikan Map Asli" tetap bit-per-bit.
struct EcuWriteRecord: Codable, Equatable {
    var goldenCrcB1: UInt32 = 0
    var goldenCrcB2: UInt32 = 0
    var core: Int = 0

    /// Frame #B2# harian yang sudah memuat koreksi Auto Tune, tanpa efek Shortcut. nil = pakai Golden Backup.
    var tunedBaseB2: Data? = nil
    /// CRC #B2# di ECU tepat setelah tulis Auto Tune terakhir.
    var tunedEcuB2Crc: UInt32? = nil

    /// Tulis Auto Tune yang sudah di-commit tetapi belum dipastikan berhasil.
    var pendingTunedBaseB2: Data? = nil
    var pendingB2Crc: UInt32? = nil

    /// Tulis Shortcut / Restore terputus setelah commit: ECU mungkin baru berubah sebagian.
    var shortcutInterrupted: Bool = false

    init() {}

    init(golden: GoldenEcuBackup) {
        goldenCrcB1 = golden.crcB1
        goldenCrcB2 = golden.crcB2
        core = golden.activeCore
    }

    func belongs(to golden: GoldenEcuBackup) -> Bool {
        goldenCrcB1 == golden.crcB1 && goldenCrcB2 == golden.crcB2 && core == golden.activeCore
    }

    mutating func commitPendingTune() {
        tunedBaseB2 = pendingTunedBaseB2
        tunedEcuB2Crc = pendingB2Crc
        pendingTunedBaseB2 = nil
        pendingB2Crc = nil
    }

    mutating func finishShortcutWrite(wroteB2: Bool) {
        shortcutInterrupted = false
        pendingTunedBaseB2 = nil
        pendingB2Crc = nil
        if wroteB2 { tunedEcuB2Crc = nil }
    }

    /// Dasar Shortcut baru setelah tulis Auto Tune. nil bila map ECU sebelumnya bukan hasil aplikasi ini.
    func makeTunedBase(
        goldenB2: Data,
        state: ShortcutActiveState,
        previousEcuB2Crc: UInt32,
        writtenB2: Data
    ) -> (frame: Data, skippedCells: Int)? {
        let base = tunedBaseB2 ?? goldenB2
        guard previousEcuB2Crc == tunedEcuB2Crc
            || previousEcuB2Crc == JukenBinaryCodec.buildPatchedB2(from: base, state: state).crc else { return nil }
        return JukenBinaryCodec.mergeTunedFuelCorrection(base: base, state: state, writtenB2: writtenB2)
    }

    /// Perlukah blok ini ditulis? Melempar error bila isi ECU tidak dikenal, supaya map dari luar tidak tertimpa.
    static func needsWrite(
        ecuCrc: UInt32,
        prevCrc: UInt32,
        nextCrc: UInt32,
        otherKnownCrcs: [UInt32],
        allowUnknown: Bool
    ) throws -> Bool {
        if ecuCrc == nextCrc { return false }
        if allowUnknown || ecuCrc == prevCrc || otherKnownCrcs.contains(ecuCrc) { return true }
        // Blok diubah dari luar, tetapi Shortcut memang tidak perlu mengubahnya: biarkan apa adanya
        if prevCrc == nextCrc { return false }
        throw NSError(domain: "JukenWrite", code: -14, userInfo: [
            NSLocalizedDescriptionKey: "Map di ECU berbeda dari catatan aplikasi. ECU tidak diubah. Ambil ulang backup, atau kembalikan map asli."
        ])
    }
}
