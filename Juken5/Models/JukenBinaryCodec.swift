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
    private static let b1FuelStartOffset = 8     // 16 x uint16 (/100 ms)
    private static let b1FuelWarmOffset  = 40    // 16 x uint16 (/100 ms)
    private static let b1IgnWarmOffset   = 72    // 16 x int16  (/10 deg)
    private static let b1DwellOffset     = 216   // 61 x uint16 (/100 ms)
    private static let b1ScalarsOffset   = 582   // 128 x uint16
    private static let b1TempBlockOffset = 902   // 32 x uint16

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
            let fs = Double(readU16(frame, b1FuelStartOffset + i * 2)) / 100.0
            if fs >= 0 && fs <= 30 { map.fuelStartMs[i] = fs }
            let fw = Double(readU16(frame, b1FuelWarmOffset + i * 2)) / 100.0
            if fw >= 0 && fw <= 30 { map.fuelWarmUpMs[i] = fw }
            let iw = Double(readI16(frame, b1IgnWarmOffset + i * 2)) / 10.0
            if iw >= -20 && iw <= 60 { map.ignWarmUpDeg[i] = iw }
        }

        for c in 0..<JukenAxes.cols {
            let dw = Double(readU16(frame, b1DwellOffset + c * 2)) / 100.0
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

        map.idleFuel = Int(readI16(frame, b1ScalarsOffset + 11 * 2))
        let dec = Double(readU16(frame, b1ScalarsOffset + 12 * 2)) / 2.0
        if dec >= 0 && dec <= 30 { map.decelFuelTime = dec }
        map.ismStep = Int(readU16(frame, b1ScalarsOffset + 13 * 2))

        let retT = Int(readU16(frame, b1ScalarsOffset + 30 * 2))
        if retT >= 60 && retT <= 160 { map.overheatRetardTempC = retT }
        let retA = Double(readU16(frame, b1ScalarsOffset + 31 * 2)) / 10.0
        if retA >= 0 && retA <= 20 { map.overheatRetardDeg = retA }

        map.jetFuelPump = Int(readU16(frame, b1ScalarsOffset + 37 * 2))
        let jfw = Double(readU16(frame, b1ScalarsOffset + 39 * 2)) / 10.0
        if jfw >= 0 && jfw <= 30 { map.jetFuelWidth = jfw }

        let ignStart = Double(readI16(frame, b1ScalarsOffset + 48 * 2)) / 10.0
        if ignStart >= -10 && ignStart <= 35 { map.ignitionStartDeg = ignStart }

        let fan = Int(readU16(frame, b1TempBlockOffset + 16 * 2))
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

            let afrByte = Double(frame[base + b2AfrOffset + idx]) / 10.0
            if afrByte >= 9.0 && afrByte <= 19.0 {
                map.afrTarget[idx] = afrByte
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
            writeU16(&out, b1FuelStartOffset + i * 2, UInt16(max(0, min(3000, Int((map.fuelStartMs[i] * 100.0).rounded())))))
            writeU16(&out, b1FuelWarmOffset + i * 2, UInt16(max(0, min(3000, Int((map.fuelWarmUpMs[i] * 100.0).rounded())))))
            let iw = Int16(max(-200, min(600, Int((map.ignWarmUpDeg[i] * 10.0).rounded()))))
            writeU16(&out, b1IgnWarmOffset + i * 2, UInt16(bitPattern: iw))
        }
        for c in 0..<JukenAxes.cols {
            writeU16(&out, b1DwellOffset + c * 2, UInt16(max(50, min(1200, Int((map.dwellMs[c] * 100.0).rounded())))))
        }
        writeU16(&out, b1ScalarsOffset + 0 * 2, UInt16(max(0, min(4095, map.tpsMinRaw))))
        writeU16(&out, b1ScalarsOffset + 1 * 2, UInt16(max(0, min(4095, map.tpsMaxRaw))))
        writeU16(&out, b1ScalarsOffset + 2 * 2, UInt16(max(5000, min(16000, map.limiterRpm))))
        writeU16(&out, b1ScalarsOffset + 3 * 2, UInt16(max(2000, min(15000, map.vvaRpm))))
        writeU16(&out, b1ScalarsOffset + 11 * 2, UInt16(bitPattern: Int16(max(-50, min(50, map.idleFuel)))))
        writeU16(&out, b1ScalarsOffset + 12 * 2, UInt16(max(0, min(60, Int((map.decelFuelTime * 2.0).rounded())))))
        writeU16(&out, b1ScalarsOffset + 13 * 2, UInt16(max(0, min(200, map.ismStep))))
        writeU16(&out, b1ScalarsOffset + 30 * 2, UInt16(max(60, min(150, map.overheatRetardTempC))))
        writeU16(&out, b1ScalarsOffset + 31 * 2, UInt16(max(0, min(200, Int((map.overheatRetardDeg * 10.0).rounded())))))
        writeU16(&out, b1ScalarsOffset + 37 * 2, UInt16(max(0, min(100, map.jetFuelPump))))
        writeU16(&out, b1ScalarsOffset + 39 * 2, UInt16(max(0, min(300, Int((map.jetFuelWidth * 10.0).rounded())))))
        writeU16(&out, b1ScalarsOffset + 48 * 2, UInt16(bitPattern: Int16(max(-100, min(350, Int((map.ignitionStartDeg * 10.0).rounded()))))))
        writeU16(&out, b1TempBlockOffset + 16 * 2, UInt16(max(60, min(130, map.fanTempC))))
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

                let afr = UInt8(max(90, min(190, Int((map.afrTarget[idx] * 10.0).rounded()))))
                ptr[b2AfrOffset + idx] = afr
            }
        }
        return out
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
}
