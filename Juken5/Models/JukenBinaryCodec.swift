import Foundation

enum JukenBinaryCodec {
    static let b1FrameSize = 1022
    static let b1PayloadSize = 1012
    static let b2FrameSize = 10258
    static let b2PayloadSize = 10248

    static let headerB1 = Data([0x23, 0x42, 0x31, 0x23]) // "#B1#"
    static let headerB2 = Data([0x23, 0x42, 0x32, 0x23]) // "#B2#"
    static let trailer  = Data([0x2A, 0x65, 0x45, 0x2A, 0x0D, 0x0A]) // "*eE*\r\n"

    // Offsets terverifikasi pada frame #B2# (10258 B)
    private static let b2BaseOffset = 4
    private static let b2InjOffset  = 2566
    private static let b2IgnOffset  = 5128
    private static let b2CorrOffset = 7690
    private static let b2AfrOffset  = 8971

    // Offsets terverifikasi pada frame #B1# (1022 B)
    private static let b1FuelStartOffset = 8     // 16 x uint16 (/1000 ms)
    private static let b1FuelWarmOffset  = 40    // 16 x int16  (/1000 ms)
    private static let b1IgnWarmOffset   = 72    // 16 x int16  (/100 deg)
    private static let b1DwellOffset     = 216   // 61 x uint16 (/1000 ms)
    private static let b1ScalarsOffset   = 582   // 128 x uint16

    // Tabel lookup 256-entri CRC-32 polinomial 0x04C11DB7 (identik bit-per-bit dengan hardware STM32, ~10x lebih cepat)
    private static let stm32CrcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i) << 24
            for _ in 0..<8 {
                if (c & 0x8000_0000) != 0 {
                    c = (c << 1) ^ 0x04C1_1DB7
                } else {
                    c <<= 1
                }
            }
            table[i] = c
        }
        return table
    }()

    /// STM32 Hardware CRC-32 (word little-endian, polinomial 0x04C11DB7).
    static func stm32CRC32(_ bytes: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        bytes.withUnsafeBytes { rawBuf in
            guard let ptr = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let alignedCount = rawBuf.count - (rawBuf.count % 4)
            var i = 0
            while i < alignedCount {
                crc = (crc << 8) ^ stm32CrcTable[Int(((crc >> 24) ^ UInt32(ptr[i + 3])) & 0xFF)]
                crc = (crc << 8) ^ stm32CrcTable[Int(((crc >> 24) ^ UInt32(ptr[i + 2])) & 0xFF)]
                crc = (crc << 8) ^ stm32CrcTable[Int(((crc >> 24) ^ UInt32(ptr[i + 1])) & 0xFF)]
                crc = (crc << 8) ^ stm32CrcTable[Int(((crc >> 24) ^ UInt32(ptr[i])) & 0xFF)]
                i += 4
            }
        }
        return crc
    }

    static func hexCRC(_ crc: UInt32) -> String {
        String(format: "%08X", crc)
    }

    private static func readU16(_ d: Data, _ offset: Int) -> UInt16 {
        let base = d.startIndex + offset
        guard base + 1 < d.endIndex else { return 0 }
        return UInt16(d[base]) | (UInt16(d[base + 1]) << 8)
    }

    private static func readI16(_ d: Data, _ offset: Int) -> Int16 {
        Int16(bitPattern: readU16(d, offset))
    }

    private static func writeU16(_ d: inout Data, _ offset: Int, _ val: UInt16) {
        let base = d.startIndex + offset
        guard base + 1 < d.endIndex else { return }
        d[base] = UInt8(val & 0xFF)
        d[base + 1] = UInt8((val >> 8) & 0xFF)
    }

    static func isValidFrame(_ frame: Data, expectedSize: Int, header: Data) -> Bool {
        guard frame.count == expectedSize else { return false }
        let s = frame.startIndex
        for k in 0..<4 where frame[s + k] != header[k] { return false }
        let tStart = s + expectedSize - 6
        for k in 0..<6 where frame[tStart + k] != trailer[k] { return false }
        return true
    }

    /// Decode frame #B1# (1022 B) dari ECU ke dalam JukenMapData.
    static func decodeB1(_ frame: Data, into map: inout JukenMapData) -> Bool {
        guard isValidFrame(frame, expectedSize: b1FrameSize, header: headerB1) else { return false }
        map.rawB1 = Data(frame)
        let payload = frame.subdata(in: (frame.startIndex + 4)..<(frame.startIndex + 4 + b1PayloadSize))
        map.crcB1 = stm32CRC32(payload)

        for i in 0..<16 {
            let fs = Double(readU16(frame, b1FuelStartOffset + i * 2)) / 1000.0
            if fs >= 0 && fs <= 30 { map.fuelStartMs[i] = fs }
            let fw = Double(readI16(frame, b1FuelWarmOffset + i * 2)) / 1000.0
            if fw >= -30 && fw <= 30 { map.fuelWarmUpMs[i] = fw }
            let iw = Double(readI16(frame, b1IgnWarmOffset + i * 2)) / 100.0
            if iw >= -20 && iw <= 60 { map.ignWarmUpDeg[i] = iw }
        }

        for c in 0..<JukenAxes.cols {
            let dw = Double(readU16(frame, b1DwellOffset + c * 2)) / 1000.0
            if dw >= 0.5 && dw <= 12.0 { map.dwellMs[c] = dw }
        }

        let tpsMin = Int(readU16(frame, b1ScalarsOffset + 0 * 2))
        let tpsMax = Int(readU16(frame, b1ScalarsOffset + 1 * 2))
        if tpsMax > tpsMin && tpsMax <= 4095 {
            map.tpsMinRaw = tpsMin
            map.tpsMaxRaw = tpsMax
        }
        let lim = Int(readU16(frame, b1ScalarsOffset + 2 * 2))
        if lim >= 5000 && lim <= 16500 { map.limiterRpm = lim }

        let vva = Int(readU16(frame, b1ScalarsOffset + 3 * 2))
        if vva >= 2000 && vva <= 15000 { map.vvaRpm = vva }

        map.idleRpm = Int(readU16(frame, b1ScalarsOffset + 11 * 2))
        let dec = Double(readU16(frame, b1ScalarsOffset + 12 * 2)) / 2.0
        if dec >= 0 && dec <= 30 { map.decelFuelTime = dec }
        map.ismStep = Int(readU16(frame, b1ScalarsOffset + 13 * 2))

        let retT = Int((Double(readU16(frame, b1ScalarsOffset + 30 * 2)) / 10.0).rounded())
        if retT >= 60 && retT <= 160 { map.overheatRetardTempC = retT }
        let retA = Double(readI16(frame, b1ScalarsOffset + 31 * 2)) / 100.0
        if retA >= 0 && retA <= 20 { map.overheatRetardDeg = retA }

        map.jetFuelPump = Int(readU16(frame, b1ScalarsOffset + 38 * 2))
        let jfw = Double(readU16(frame, b1ScalarsOffset + 39 * 2)) / 10.0
        if jfw >= 0 && jfw <= 30 { map.jetFuelWidth = jfw }

        let ignStart = Double(readU16(frame, b1ScalarsOffset + 48 * 2)) / 100.0
        if ignStart >= -10 && ignStart <= 35 { map.ignitionStartDeg = ignStart }

        let fan = Int((Double(readU16(frame, b1ScalarsOffset + 10 * 2)) / 10.0).rounded())
        if fan >= 60 && fan <= 130 { map.fanTempC = fan }

        map.updatedAt = Date()
        return true
    }

    /// Decode frame #B2# (10258 B) dari ECU ke dalam JukenMapData.
    static func decodeB2(_ frame: Data, into map: inout JukenMapData) -> Bool {
        guard isValidFrame(frame, expectedSize: b2FrameSize, header: headerB2) else { return false }
        map.rawB2 = Data(frame)
        let payload = frame.subdata(in: (frame.startIndex + 4)..<(frame.startIndex + 4 + b2PayloadSize))
        map.crcB2 = stm32CRC32(payload)

        let base = frame.startIndex
        for idx in 0..<JukenAxes.cellCount {
            let bm = Double(readU16(frame, b2BaseOffset + idx * 2)) / 1000.0
            map.baseMapMs[idx] = (bm * 100.0).rounded() / 100.0

            let inj = Int(readU16(frame, b2InjOffset + idx * 2))
            map.injectorTiming[idx] = max(0, min(720, inj))

            let ign = Double(readU16(frame, b2IgnOffset + idx * 2)) / 10.0
            map.ignitionTiming[idx] = (ign * 10.0).rounded() / 10.0

            let corrByte = Int(Int8(bitPattern: frame[base + b2CorrOffset + idx]))
            map.fuelCorrection[idx] = max(-50, min(50, corrByte))

            let afrRaw = frame[base + b2AfrOffset + idx]
            if afrRaw == 0 {
                map.afrTarget[idx] = 0.0
            } else {
                let afrByte = Double(afrRaw) / 10.0
                if afrByte >= 9.0 && afrByte <= 20.0 {
                    map.afrTarget[idx] = afrByte
                }
            }
        }
        map.updatedAt = Date()
        return true
    }

    static func encodeB1(_ map: JukenMapData) -> Data {
        var out = map.rawB1?.count == b1FrameSize ? Data(map.rawB1!) : Data(count: b1FrameSize)
        out.replaceSubrange(0..<4, with: headerB1)
        out.replaceSubrange((b1FrameSize - 6)..<b1FrameSize, with: trailer)
        // ECU ID header default bila buat dari awal
        if readU16(out, 4) == 0 && readU16(out, 6) == 0 {
            writeU16(&out, 4, 0x10AD)
            writeU16(&out, 6, 0x4A35)
        }
        for i in 0..<16 {
            writeU16(&out, b1FuelStartOffset + i * 2, UInt16(max(0, min(30000, Int((map.fuelStartMs[i] * 1000.0).rounded())))))
            let fw = Int16(max(-30000, min(30000, Int((map.fuelWarmUpMs[i] * 1000.0).rounded()))))
            writeU16(&out, b1FuelWarmOffset + i * 2, UInt16(bitPattern: fw))
            let iw = Int16(max(-2000, min(6000, Int((map.ignWarmUpDeg[i] * 100.0).rounded()))))
            writeU16(&out, b1IgnWarmOffset + i * 2, UInt16(bitPattern: iw))
        }
        for c in 0..<JukenAxes.cols {
            writeU16(&out, b1DwellOffset + c * 2, UInt16(max(500, min(12000, Int((map.dwellMs[c] * 1000.0).rounded())))))
        }
        writeU16(&out, b1ScalarsOffset + 0 * 2, UInt16(max(0, min(4095, map.tpsMinRaw))))
        writeU16(&out, b1ScalarsOffset + 1 * 2, UInt16(max(0, min(4095, map.tpsMaxRaw))))
        writeU16(&out, b1ScalarsOffset + 2 * 2, UInt16(max(5000, min(16000, map.limiterRpm))))
        writeU16(&out, b1ScalarsOffset + 3 * 2, UInt16(max(2000, min(15000, map.vvaRpm))))
        writeU16(&out, b1ScalarsOffset + 11 * 2, UInt16(max(0, min(5000, map.idleRpm))))
        writeU16(&out, b1ScalarsOffset + 12 * 2, UInt16(max(0, min(60, Int((map.decelFuelTime * 2.0).rounded())))))
        writeU16(&out, b1ScalarsOffset + 13 * 2, UInt16(max(0, min(250, map.ismStep))))
        writeU16(&out, b1ScalarsOffset + 30 * 2, UInt16(max(60, min(150, map.overheatRetardTempC)) * 10))
        writeU16(&out, b1ScalarsOffset + 31 * 2, UInt16(max(0, min(2000, Int((map.overheatRetardDeg * 100.0).rounded())))))
        writeU16(&out, b1ScalarsOffset + 38 * 2, UInt16(max(0, min(500, map.jetFuelPump))))
        writeU16(&out, b1ScalarsOffset + 39 * 2, UInt16(max(0, min(300, Int((map.jetFuelWidth * 10.0).rounded())))))
        writeU16(&out, b1ScalarsOffset + 48 * 2, UInt16(max(0, min(3500, Int((map.ignitionStartDeg * 100.0).rounded())))))
        writeU16(&out, b1ScalarsOffset + 10 * 2, UInt16(max(60, min(130, map.fanTempC)) * 10))
        return out
    }

    static func encodeB2(_ map: JukenMapData) -> Data {
        var out = map.rawB2?.count == b2FrameSize ? Data(map.rawB2!) : Data(count: b2FrameSize)
        out.replaceSubrange(0..<4, with: headerB2)
        out.replaceSubrange((b2FrameSize - 6)..<b2FrameSize, with: trailer)
        out.withUnsafeMutableBytes { rawBuf in
            guard let ptr = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for idx in 0..<JukenAxes.cellCount {
                let bm = UInt16(max(0, min(18000, Int((map.baseMapMs[idx] * 1000.0).rounded()))))
                ptr[b2BaseOffset + idx * 2] = UInt8(bm & 0xFF)
                ptr[b2BaseOffset + idx * 2 + 1] = UInt8((bm >> 8) & 0xFF)

                let inj = UInt16(max(0, min(720, map.injectorTiming[idx])))
                ptr[b2InjOffset + idx * 2] = UInt8(inj & 0xFF)
                ptr[b2InjOffset + idx * 2 + 1] = UInt8((inj >> 8) & 0xFF)

                let ign = UInt16(max(0, min(900, Int((map.ignitionTiming[idx] * 10.0).rounded()))))
                ptr[b2IgnOffset + idx * 2] = UInt8(ign & 0xFF)
                ptr[b2IgnOffset + idx * 2 + 1] = UInt8((ign >> 8) & 0xFF)

                let corr = Int8(max(-50, min(50, map.fuelCorrection[idx])))
                ptr[b2CorrOffset + idx] = UInt8(bitPattern: corr)

                let afrVal = map.afrTarget[idx]
                let afr: UInt8 = afrVal <= 0.1 ? 0 : UInt8(max(90, min(200, Int((afrVal * 10.0).rounded()))))
                ptr[b2AfrOffset + idx] = afr
            }
        }
        return out
    }

    /// File .j5map dari versi < 3.4.4 menyimpan kurva #B1# dengan skala keliru.
    /// Bila frame mentahnya masih utuh (idle RPM wajar), baca ulang nilainya dari sana.
    static func repairLegacyB1Fields(_ map: inout JukenMapData) {
        guard map.idleRpmSet == nil, let raw = map.rawB1, raw.count == b1FrameSize else { return }
        let idle = Int(readU16(raw, rawB1IdleRpmFrameOff))
        guard idle >= 500 && idle <= 5000 else { return }
        let savedAt = map.updatedAt
        _ = decodeB1(raw, into: &map)
        map.updatedAt = savedAt
    }

    static func refreshCRCs(_ map: inout JukenMapData) {
        let b1 = encodeB1(map)
        let b2 = encodeB2(map)
        map.rawB1 = b1
        map.rawB2 = b2
        map.crcB1 = stm32CRC32(b1.subdata(in: 4..<(4 + b1PayloadSize)))
        map.crcB2 = stm32CRC32(b2.subdata(in: 4..<(4 + b2PayloadSize)))
    }

    /// Ekspor map ke CSV yang bisa langsung dibuka di Excel / Numbers (format tabel seperti mapping.xlsx).
    static func exportSpreadsheetCSV(_ map: JukenMapData) -> String {
        var lines: [String] = []
        let cols41 = 41 // 1000..11000 (atau 61 untuk 16000)
        let rpmHeader = ([""] + JukenAxes.rpm.prefix(cols41).map(String.init)).joined(separator: ",")

        func dumpSection(_ title: String, _ kind: Map2DKind) {
            lines.append(title)
            lines.append(rpmHeader)
            for r in 0..<JukenAxes.rows {
                var cells = [String(JukenAxes.tps[r])]
                for c in 0..<cols41 {
                    cells.append(kind.format(map.cellValue(kind: kind, row: r, col: c)))
                }
                lines.append(cells.joined(separator: ","))
            }
            lines.append("")
        }

        dumpSection("BASE MAP", .baseMap)
        dumpSection("FUEL CORRECTION", .fuelCorrection)
        dumpSection("INJECTOR TIMING", .injectorTiming)
        dumpSection("IGNITION TIMING", .ignitionTiming)

        let tempHdr = (["Temp"] + JukenAxes.temp.map(String.init)).joined(separator: ",")
        lines.append("FUEL START")
        lines.append(tempHdr)
        lines.append((["Add Value (ms)"] + map.fuelStartMs.map { String(format: "%.2f", $0) }).joined(separator: ","))
        lines.append("")

        lines.append("FUEL WARM UP")
        lines.append(tempHdr)
        lines.append((["Add Value (ms)"] + map.fuelWarmUpMs.map { String(format: "%.2f", $0) }).joined(separator: ","))
        lines.append("")

        lines.append("IGNITION WARM UP")
        lines.append(tempHdr)
        lines.append((["Add Value (deg)"] + map.ignWarmUpDeg.map { String(format: "%.1f", $0) }).joined(separator: ","))
        lines.append("")

        lines.append("ENGINE PARAMETERS")
        lines.append("Limiter RPM,\(map.limiterRpm),Ignition Start,\(String(format: "%.1f", map.ignitionStartDeg)),Fan Temp,\(map.fanTempC),TPS Min,\(map.tpsMinRaw),TPS Max,\(map.tpsMaxRaw)")
        return lines.joined(separator: "\r\n")
    }

    // MARK: - Surgical Raw-Byte Patcher untuk Shortcut Cockpit (100% Presisi Offset b1_cal.rs & b2_map.rs)
    //
    // Frame #B1# = 1022 B ("#B1#" 4 B + 1012 B payload + "*eE*\r\n" 6 B). Offset frame F = P + 4:
    //   - rpm_limit      (u16, RPM)     : P = 582 -> F = 586
    //   - fan_temp_ddeg  (u16, 0.1 °C)  : P = 598 -> F = 602
    //   - rpm_idle_set   (u16, RPM)     : P = 600 -> F = 604
    //   - dec_time       (u16, s * 2)   : P = 602 -> F = 606
    //   - map_no         (u16, 1..2)    : P = 648 -> F = 652
    private static let rawB1LimiterFrameOff = 586
    private static let rawB1FanTempFrameOff = 602
    private static let rawB1IdleRpmFrameOff = 604
    private static let rawB1DecTimeFrameOff = 606
    private static let rawB1MapNoFrameOff   = 652

    static func readRawB1Summary(_ frame: Data) -> (limiterRpm: Int, idleRpm: Int, mapNo: Int, fanTempC: Double, decelSec: Double) {
        guard frame.count == b1FrameSize else {
            return (11200, 1500, 1, 92.0, 3.0)
        }
        let lim = Int(readU16(frame, rawB1LimiterFrameOff))
        let fanRaw = Int(readU16(frame, rawB1FanTempFrameOff))
        let idle = Int(readU16(frame, rawB1IdleRpmFrameOff))
        let decRaw = Int(readU16(frame, rawB1DecTimeFrameOff))
        let mapRaw = Int(readU16(frame, rawB1MapNoFrameOff))

        let safeLim = (lim >= 5000 && lim <= 16500) ? lim : 11200
        let safeIdle = (idle >= 900 && idle <= 3500) ? idle : 1500
        let safeMap = (mapRaw == 1 || mapRaw == 2) ? mapRaw : 1
        let safeFan = (fanRaw >= 550 && fanRaw <= 1350) ? (Double(fanRaw) / 10.0) : 92.0
        let safeDec = (decRaw >= 0 && decRaw <= 80) ? (Double(decRaw) / 2.0) : 3.0
        return (safeLim, safeIdle, safeMap, safeFan, safeDec)
    }

    static func buildPatchedB1(
        from goldenB1: Data,
        state: ShortcutActiveState
    ) -> (frame: Data, payload: Data, crc: UInt32) {
        var out = Data(goldenB1)
        guard out.count == b1FrameSize else {
            return (out, Data(), 0)
        }
        out.replaceSubrange(0..<4, with: headerB1)
        out.replaceSubrange((b1FrameSize - 6)..<b1FrameSize, with: trailer)

        let orig = readRawB1Summary(goldenB1)

        // Bila Timing Kuda aktif, angkat sedikit setpoint idle bila terlalu rendah agar ayunan langsam stabil & tidak mati
        if state.timingKuda != .off {
            let minRumbleIdle: Int
            switch state.timingKuda {
            case .off: minRumbleIdle = orig.idleRpm
            case .smooth: minRumbleIdle = 1650
            case .medium: minRumbleIdle = 1750
            case .extreme: minRumbleIdle = 1850
            }
            if orig.idleRpm < minRumbleIdle {
                writeU16(&out, rawB1IdleRpmFrameOff, UInt16(max(1100, min(2600, minRumbleIdle))))
            }
        }

        // Pastikan dec_time minimal 3.0 detik (raw >= 6) saat Backfire aktif agar bensin lepas gas tidak diputus instan
        if state.backfire != .off {
            let curDec = readU16(out, rawB1DecTimeFrameOff)
            if curDec < 6 {
                writeU16(&out, rawB1DecTimeFrameOff, 6)
            }
        }

        let payload = out.subdata(in: 4..<(4 + b1PayloadSize))
        let crc = stm32CRC32(payload)
        return (out, payload, crc)
    }

    static func buildPatchedB2(
        from goldenB2: Data,
        state: ShortcutActiveState
    ) -> (frame: Data, payload: Data, crc: UInt32, modifiedCells: Int) {
        var out = Data(goldenB2)
        guard out.count == b2FrameSize else {
            return (out, Data(), 0, 0)
        }
        out.replaceSubrange(0..<4, with: headerB2)
        out.replaceSubrange((b2FrameSize - 6)..<b2FrameSize, with: trailer)

        var touchedCells = Set<Int>()

        func setIgnDeg(row: Int, col: Int, deg: Double) {
            guard row >= 0, row < JukenAxes.rows, col >= 0, col < JukenAxes.cols else { return }
            let idx = row * JukenAxes.cols + col
            let raw = UInt16(max(0, min(650, Int((deg * 10.0).rounded()))))
            writeU16(&out, b2IgnOffset + idx * 2, raw)
            touchedCells.insert(idx)
        }

        func getIgnDeg(row: Int, col: Int) -> Double {
            let idx = row * JukenAxes.cols + col
            return Double(readU16(out, b2IgnOffset + idx * 2)) / 10.0
        }

        func addFuelCorrPct(row: Int, col: Int, deltaPct: Int) {
            guard row >= 0, row < JukenAxes.rows, col >= 0, col < JukenAxes.cols else { return }
            let idx = row * JukenAxes.cols + col
            let base = Int(Int8(bitPattern: out[out.startIndex + b2CorrOffset + idx]))
            let clamped = Int8(max(-50, min(48, base + deltaPct)))
            out[out.startIndex + b2CorrOffset + idx] = UInt8(bitPattern: clamped)
            touchedCells.insert(idx)
        }

        // 1. Overlay Timing Kuda / Rumble Idle (TPS 0%..2% = row 0..1, RPM 1000..2500 = col 0..6)
        switch state.timingKuda {
        case .off:
            break
        case .smooth:
            for r in 0...1 {
                for c in 0...1 { setIgnDeg(row: r, col: c, deg: 23.0); addFuelCorrPct(row: r, col: c, deltaPct: 6) }
                for c in 2...4 { setIgnDeg(row: r, col: c, deg: 7.0);  addFuelCorrPct(row: r, col: c, deltaPct: -5) }
                setIgnDeg(row: r, col: 5, deg: 11.5)
            }
        case .medium:
            for r in 0...1 {
                for c in 0...1 { setIgnDeg(row: r, col: c, deg: 26.0); addFuelCorrPct(row: r, col: c, deltaPct: 10) }
                for c in 2...4 { setIgnDeg(row: r, col: c, deg: 4.5);  addFuelCorrPct(row: r, col: c, deltaPct: -8) }
                setIgnDeg(row: r, col: 5, deg: 8.0); addFuelCorrPct(row: r, col: 5, deltaPct: -4)
            }
        case .extreme:
            for r in 0...1 {
                for c in 0...1 { setIgnDeg(row: r, col: c, deg: 29.0); addFuelCorrPct(row: r, col: c, deltaPct: 14) }
                for c in 2...5 { setIgnDeg(row: r, col: c, deg: 2.5);  addFuelCorrPct(row: r, col: c, deltaPct: -12) }
                setIgnDeg(row: r, col: 6, deg: 6.0); addFuelCorrPct(row: r, col: 6, deltaPct: -6)
            }
        }

        // 2. Overlay Backfire / Pop & Bang saat lepas gas (TPS 0% = row 0, transisi halus TPS 2% = row 1)
        if state.backfire != .off {
            let loRpm = max(3500, min(11000, state.backfireMinRpm))
            let hiRpm = max(loRpm + 500, min(13000, state.backfireMaxRpm))
            let cLo = JukenAxes.nearestRpmCol(loRpm)
            let cHi = JukenAxes.nearestRpmCol(hiRpm)

            if cLo <= cHi {
                for c in cLo...cHi {
                    switch state.backfire {
                    case .off:
                        break
                    case .mild:
                        setIgnDeg(row: 0, col: c, deg: 5.5)
                        addFuelCorrPct(row: 0, col: c, deltaPct: 7)
                    case .medium:
                        setIgnDeg(row: 0, col: c, deg: 2.5)
                        addFuelCorrPct(row: 0, col: c, deltaPct: 14)
                        setIgnDeg(row: 1, col: c, deg: min(getIgnDeg(row: 1, col: c), 11.0))
                        addFuelCorrPct(row: 1, col: c, deltaPct: 4)
                    case .brutal:
                        setIgnDeg(row: 0, col: c, deg: 0.5)
                        addFuelCorrPct(row: 0, col: c, deltaPct: 22)
                        setIgnDeg(row: 1, col: c, deg: min(getIgnDeg(row: 1, col: c), 8.0))
                        addFuelCorrPct(row: 1, col: c, deltaPct: 7)
                    }
                }
            }
        }

        let payload = out.subdata(in: 4..<(4 + b2PayloadSize))
        let crc = stm32CRC32(payload)
        return (out, payload, crc, touchedCells.count)
    }

    /// Bedah byte presisi hanya pada tabel Fuel Correction (#B2#) di atas baseline rawB2 ECU.
    /// Tabel Base Map, Ignition, Injector Timing, dan Target AFR tidak tersentuh sama sekali.
    static func buildFuelCorrectionPatchedB2(
        from baselineRawB2: Data,
        fuelCorrection: [Int]
    ) -> (frame: Data, payload: Data, crc: UInt32, changedCells: Int) {
        var out = Data(baselineRawB2)
        guard out.count == b2FrameSize, fuelCorrection.count == JukenAxes.cellCount else {
            return (out, Data(), 0, 0)
        }
        out.replaceSubrange(0..<4, with: headerB2)
        out.replaceSubrange((b2FrameSize - 6)..<b2FrameSize, with: trailer)

        var changed = 0
        let base = out.startIndex
        for idx in 0..<JukenAxes.cellCount {
            let oldVal = Int(Int8(bitPattern: out[base + b2CorrOffset + idx]))
            let clamped = max(-50, min(50, fuelCorrection[idx]))
            if clamped != oldVal {
                out[base + b2CorrOffset + idx] = UInt8(bitPattern: Int8(clamped))
                changed += 1
            }
        }

        let payload = out.subdata(in: 4..<(4 + b2PayloadSize))
        let crc = stm32CRC32(payload)
        return (out, payload, crc, changed)
    }

    /// Pindahkan Fuel Correction hasil Auto Tune ke dasar map harian (tanpa efek Shortcut).
    /// Sel yang sedang diubah Shortcut dilewati: AFR-nya diukur dengan efek aktif, jadi tidak mewakili map harian.
    static func mergeTunedFuelCorrection(
        base: Data,
        state: ShortcutActiveState,
        writtenB2: Data
    ) -> (frame: Data, skippedCells: Int)? {
        guard base.count == b2FrameSize, writtenB2.count == b2FrameSize else { return nil }
        var out = Data(base)
        let overlay = Data(buildPatchedB2(from: base, state: state).frame)
        let written = Data(writtenB2)
        var skipped = 0
        for idx in 0..<JukenAxes.cellCount {
            let corr = b2CorrOffset + idx
            let ign = b2IgnOffset + idx * 2
            let touchedByShortcut = overlay[corr] != out[corr]
                || readU16(overlay, ign) != readU16(out, ign)
            if touchedByShortcut {
                if written[corr] != overlay[corr] { skipped += 1 }
            } else {
                out[corr] = written[corr]
            }
        }
        return (out, skipped)
    }
}
