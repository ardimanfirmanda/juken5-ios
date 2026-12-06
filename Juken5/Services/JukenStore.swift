import Foundation
import CoreBluetooth
import Combine

final class JukenStreamAssembler {
    private var buf = Data()

    func reset() {
        buf.removeAll(keepingCapacity: true)
    }

    func push(
        _ chunk: Data,
        onProgress: (String, Double) -> Void,
        onBinary: (String, Data) -> Void,
        onLine: ([String], String) -> Void
    ) {
        buf.append(chunk)
        if buf.count > 131_072 {
            buf.removeAll()
            return
        }

        while !buf.isEmpty {
            let s = buf.startIndex
            if buf[s] == 0x23 { // '#'
                if buf.count < 4 { return }
                let isB1 = buf[s + 1] == 0x42 && buf[s + 2] == 0x31 && buf[s + 3] == 0x23
                let isB2 = buf[s + 1] == 0x42 && buf[s + 2] == 0x32 && buf[s + 3] == 0x23
                if isB1 || isB2 {
                    let needed = isB1 ? JukenBinaryCodec.b1FrameSize : JukenBinaryCodec.b2FrameSize
                    let tag = isB1 ? "B1" : "B2"
                    if buf.count < needed {
                        onProgress(tag, Double(buf.count) / Double(needed))
                        return
                    }
                    let frame = Data(buf.prefix(needed))
                    buf.removeFirst(needed)
                    onProgress(tag, 1.0)
                    onBinary(tag, frame)
                    continue
                }
            }

            // Cari akhir baris (\r atau \n) atau kemunculan header #B1# / #B2# di tengah aliran
            var lineBreakIdx: Int? = nil
            var binaryHeaderIdx: Int? = nil
            let count = buf.count
            for offset in 0..<count {
                let b = buf[s + offset]
                if offset > 0 && b == 0x23 && offset + 3 < count {
                    let b1 = buf[s + offset + 1]
                    let b2 = buf[s + offset + 2]
                    let b3 = buf[s + offset + 3]
                    if b1 == 0x42 && (b2 == 0x31 || b2 == 0x32) && b3 == 0x23 {
                        binaryHeaderIdx = offset
                        break
                    }
                }
                if b == 0x0D || b == 0x0A {
                    lineBreakIdx = offset
                    break
                }
            }

            if let binOff = binaryHeaderIdx {
                let prefixData = Data(buf.prefix(binOff))
                buf.removeFirst(binOff)
                emitDecodedLine(prefixData, onLine: onLine)
                continue
            }

            guard let brk = lineBreakIdx else { return }
            var consume = brk + 1
            while consume < buf.count && (buf[s + consume] == 0x0D || buf[s + consume] == 0x0A) {
                consume += 1
            }
            let lineData = Data(buf.prefix(brk))
            buf.removeFirst(consume)
            emitDecodedLine(lineData, onLine: onLine)
        }
    }

    private func emitDecodedLine(_ data: Data, onLine: ([String], String) -> Void) {
        guard !data.isEmpty else { return }
        var cleaned: [UInt8] = []
        cleaned.reserveCapacity(data.count)
        for b in data {
            if b == 8 || b == 127 {
                if !cleaned.isEmpty { cleaned.removeLast() }
            } else if b >= 32 && b <= 126 {
                cleaned.append(b)
            }
        }
        guard !cleaned.isEmpty, let raw = String(bytes: cleaned, encoding: .utf8) else { return }
        let trimmed = raw
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let parts = trimmed.split(separator: ";", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        onLine(parts, trimmed)
    }
}

@MainActor
final class JukenStore: ObservableObject {
    // Mode & Koneksi
    @Published var connectionMode: ConnectionMode = .simulator
    @Published var wifiUrl: String = UserDefaults.standard.string(forKey: "juken5_ws_url") ?? "ws://192.168.4.1/ws"
    @Published var isConnected: Bool = false
    @Published var connectionStage: String = "Siap"
    @Published var bleStateText: String = "Siap"
    @Published var discoveredBLE: [DiscoveredBLEDevice] = []
    @Published var connectedDeviceName: String = "Simulator"

    // Sumber Map (Radio ECU DATA vs FILE DATA seperti APK Juken 5+)
    @Published var activeSource: MapSource = .fileData
    @Published var ecuMap: JukenMapData = JukenPresets.vario125KzrOriginal()
    @Published var fileMap: JukenMapData = JukenPresets.vario125KzrOriginal()
    @Published var hasLoadedEcuMap: Bool = false
    @Published var crcVerified: Bool = false
    @Published var compareWithEcu: Bool = false

    // Status GET MAP
    @Published var isGettingMap: Bool = false
    @Published var getMapProgress: Double = 0.0
    @Published var getMapStatusText: String = ""

    // Telemetri Live & Rig Simulasi
    @Published var live: LiveTelemetry = LiveTelemetry()
    @Published var simEngineOn: Bool = true
    @Published var simThrottlePct: Double = 0.0
    @Published var simDynoActive: Bool = false

    // Perekam Data Logger (iPhone & ESP32 Mode Saku)
    @Published var isRecording: Bool = false
    @Published var recTitle: String = ""
    @Published var recElapsedMs: Int = 0
    @Published var recSampleCount: Int = 0
    @Published var savedLogs: [DataLogSession] = []
    @Published var savedMapFiles: [URL] = []

    @Published var espStatus: EspPocketStatus = EspPocketStatus()
    @Published var espLogs: [EspPocketLogSummary] = []
    @Published var downloadingEspId: String? = nil

    // Diagnostik & Toast
    @Published var serialTraces: [SerialTraceEntry] = []
    @Published var toastMessage: String? = nil

    var currentMap: JukenMapData {
        activeSource == .ecuData ? ecuMap : fileMap
    }

    var isEditingAllowed: Bool {
        activeSource == .fileData
    }

    private let ble = BLETransport()
    private let assembler = JukenStreamAssembler()
    private var wsSession: URLSession?
    private var wsTask: URLSessionWebSocketTask?
    private var wsReceiveTask: Task<Void, Never>?
    private var keepAliveTimer: Timer?
    private var simTimer: Timer?
    private var dynoStep: Int = 0
    private var simRpmFloat: Double = 1480.0
    private var simEotFloat: Double = 68.0
    private var simTick: Int = 0

    private var traceSeq: Int = 1
    private var packetCounter: Int = 0
    private var keepAliveTickCount: Int = 0
    private var lastHzCheck: Date = Date()
    private var waiters: [String: CheckedContinuation<Void, Error>] = [:]

    private var recStartDate: Date = Date()
    private var recSamplesBuf: [LogSample] = []
    private var recMarkersBuf: [LogMarker] = []
    private var pendingEspList: [EspPocketLogSummary]? = nil
    private var pendingEspDownload: (id: String, title: String, startedAt: Date, limiter: Int, ecuModel: String, samples: [LogSample], markers: [LogMarker])? = nil

    init() {
        setupBLECallbacks()
        ensureDefaultFilesAndLogs()
        reloadSavedMapFiles()
        reloadSavedLogs()
        connectSimulator()
    }

    // MARK: - Toast

    func showToast(_ msg: String) {
        toastMessage = msg
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if self.toastMessage == msg {
                self.toastMessage = nil
            }
        }
    }

    // MARK: - Manipulasi Map (Hanya FILE DATA)

    func updateCurrentMap(_ mutate: (inout JukenMapData) -> Void) {
        guard activeSource == .fileData else {
            showToast("ECU DATA bersifat Read-Only. Pindah ke FILE DATA untuk mengedit.")
            return
        }
        mutate(&fileMap)
        JukenBinaryCodec.refreshCRCs(&fileMap)
    }

    func copyEcuToFileData() {
        var copy = ecuMap
        copy.name = "\(ecuMap.ecuModelName) (Salinan ECU)"
        copy.updatedAt = Date()
        fileMap = copy
        activeSource = .fileData
        showToast("Data ECU disalin ke FILE DATA — siap diedit & dibandingkan")
    }

    func loadPresetOriginal() {
        fileMap = JukenPresets.vario125KzrOriginal()
        activeSource = .fileData
        showToast("Preset Vario 125 KZR 59mm (Map Asli) dimuat ke FILE DATA")
    }

    func loadPresetRecommendedSafe() {
        fileMap = JukenPresets.vario125KzrRecommendedSafe()
        activeSource = .fileData
        showToast("Preset Vario 125 KZR 59mm (Usulan Safe) dimuat ke FILE DATA")
    }

    // MARK: - Koneksi BLE / Wi-Fi / Simulator

    private func setupBLECallbacks() {
        ble.onStateChange = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .poweredOn: self.bleStateText = "Bluetooth Aktif"
                case .poweredOff: self.bleStateText = "Bluetooth Mati"
                case .unauthorized: self.bleStateText = "Izin Bluetooth Ditolak"
                case .unsupported: self.bleStateText = "BLE Tidak Didukung"
                default: self.bleStateText = "Menyiapkan BLE..."
                }
            }
        }
        ble.onDevicesUpdated = { [weak self] list in
            Task { @MainActor in
                self?.discoveredBLE = list
            }
        }
        ble.onConnected = { [weak self] name in
            Task { @MainActor in
                guard let self else { return }
                self.connectionMode = .ble
                self.isConnected = true
                self.connectedDeviceName = name
                self.connectionStage = "BLE Terhubung (\(name))"
                self.showToast("Terhubung ke \(name) via Bluetooth BLE")
                await self.initialHandshakeAndLive()
            }
        }
        ble.onDisconnected = { [weak self] reason in
            Task { @MainActor in
                guard let self else { return }
                if self.connectionMode == .ble {
                    self.isConnected = false
                    self.stopKeepAlive()
                    self.connectionStage = reason ?? "BLE Terputus"
                    self.failAllWaiters(reason ?? "Koneksi BLE terputus")
                }
            }
        }
        ble.onReceiveData = { [weak self] data in
            Task { @MainActor in
                self?.feedIncomingBytes(data)
            }
        }
    }

    func scanBLE(allDevices: Bool = false) {
        if allDevices {
            ble.scanAllNearby()
        } else {
            ble.startScan(autoConnectJuken: true)
        }
    }

    func connectBLEDevice(_ dev: DiscoveredBLEDevice) {
        teardownCurrentConnection()
        connectionMode = .ble
        connectionStage = "Menyambung ke \(dev.name)..."
        ble.connect(deviceID: dev.id)
    }

    func connectBLEAuto() {
        teardownCurrentConnection()
        connectionMode = .ble
        connectionStage = "Mencari ESP32 Juken5-iOS..."
        ble.startScan(autoConnectJuken: true)
    }

    func connectWiFi(urlText: String? = nil) async {
        teardownCurrentConnection()
        connectionMode = .wifi
        if let u = urlText?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty {
            wifiUrl = u
            UserDefaults.standard.set(u, forKey: "juken5_ws_url")
        }
        guard let url = URL(string: wifiUrl) else {
            connectionStage = "URL WebSocket tidak valid"
            showToast("URL WebSocket tidak valid")
            return
        }
        connectionStage = "Menyambung Wi-Fi \(wifiUrl)..."
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 5
        cfg.waitsForConnectivity = false
        let session = URLSession(configuration: cfg)
        wsSession = session
        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = 1_048_576
        wsTask = task
        task.resume()

        // Uji koneksi dengan ping awal
        do {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                task.sendPing { err in
                    if let err { cont.resume(throwing: err) }
                    else { cont.resume() }
                }
            }
            isConnected = true
            connectedDeviceName = "ESP32 Wi-Fi"
            connectionStage = "Wi-Fi Terhubung"
            startWebSocketReceiveLoop(task)
            showToast("Terhubung ke ESP32 via Wi-Fi")
            await initialHandshakeAndLive()
        } catch {
            isConnected = false
            wsTask?.cancel()
            wsTask = nil
            wsSession?.invalidateAndCancel()
            wsSession = nil
            connectionStage = "Gagal konek Wi-Fi ESP32"
            showToast("Pastikan iPhone tersambung ke Wi-Fi Juken5-Logger")
        }
    }

    private func startWebSocketReceiveLoop(_ task: URLSessionWebSocketTask) {
        wsReceiveTask?.cancel()
        wsReceiveTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    let msg = try await task.receive()
                    guard let self else { return }
                    switch msg {
                    case .data(let d):
                        self.feedIncomingBytes(d)
                    case .string(let str):
                        if str.hasPrefix("@ESP:") {
                            self.handleEspControlLine(str.trimmingCharacters(in: .whitespacesAndNewlines))
                        } else if let d = str.data(using: .utf8) {
                            self.feedIncomingBytes(d)
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    if let self, self.connectionMode == .wifi {
                        self.isConnected = false
                        self.stopKeepAlive()
                        self.connectionStage = "Wi-Fi ESP32 Terputus"
                        self.failAllWaiters("Wi-Fi terputus")
                    }
                    break
                }
            }
        }
    }

    func connectSimulator() {
        teardownCurrentConnection()
        connectionMode = .simulator
        isConnected = true
        connectedDeviceName = "Simulator KZR 59mm"
        ecuMap = JukenPresets.vario125KzrOriginal()
        hasLoadedEcuMap = true
        crcVerified = true
        connectionStage = "Simulasi Aktif · LiveFast"
        espStatus = EspPocketStatus(recording: false, autoRecordOnEngine: true, currentSamples: 0, currentDurationMs: 0, freeKb: 1320, usedKb: 88, ecuConnected: true, demoMode: false, ecuBaud: 115200)
        startSimulatorLoop()
    }

    func teardownCurrentConnection() {
        stopKeepAlive()
        simTimer?.invalidate()
        simTimer = nil
        wsReceiveTask?.cancel()
        wsReceiveTask = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        wsSession?.invalidateAndCancel()
        wsSession = nil
        ble.disconnect()
        assembler.reset()
        isConnected = false
        failAllWaiters("Koneksi direset")
    }

    // MARK: - Pengiriman Perintah & Handshake GET MAP (100% Read-Only)

    func sendCommand(_ cmd: String, log: Bool = true) {
        let clean = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, isConnected else { return }
        if log { appendTrace(dir: "TX", summary: clean) }
        let wire = (clean + "\r\n").data(using: .utf8) ?? Data()

        switch connectionMode {
        case .ble:
            ble.send(wire)
        case .wifi:
            wsTask?.send(.data(wire)) { _ in }
        case .simulator:
            handleSimulatorCommand(clean)
        }
    }

    private func initialHandshakeAndLive() async {
        // Sinkronkan waktu, status ESP32, dan daftar log Mode Saku seketika tanpa menunggu ECU
        sendCommand("@ESP:TIME;\(Int64(Date().timeIntervalSince1970 * 1000))", log: false)
        sendCommand("@ESP:STATUS", log: false)
        sendCommand("@ESP:LIST_PAGED", log: false)

        // Coba sapa ECU (atau Mode Demo ESP32); jika kontak motor OFF, langsung lepas ke mode standby/scan
        sendCommand("1616")
        let gotGreeting = (try? await waitForToken("9616", timeoutSec: 1.5)) != nil
        if gotGreeting {
            sendCommand("1501;0")
            try? await waitForToken("B1", timeoutSec: 3.5)
        }
        sendCommand("160A")
        startKeepAlive()
    }

    /// Membaca seluruh Map (#B1# Kalibrasi/Kurva + #B2# 5 Tabel 21x61) dari ECU secara Read-Only.
    func performGetMap() async {
        guard isConnected else {
            showToast("Sambungkan Bluetooth BLE / Wi-Fi dulu sebelum GET MAP")
            return
        }
        guard !isGettingMap else { return }

        isGettingMap = true
        getMapProgress = 0.04
        getMapStatusText = "Menghentikan stream live (160B)..."
        stopKeepAlive()

        if connectionMode == .simulator {
            for step in 1...8 {
                try? await Task.sleep(nanoseconds: 65_000_000)
                getMapProgress = Double(step) / 8.0
                getMapStatusText = step < 4 ? "Membaca Kalibrasi #B1#..." : "Membaca 5 Tabel #B2# (10.2 KB)..."
            }
            JukenBinaryCodec.refreshCRCs(&ecuMap)
            hasLoadedEcuMap = true
            crcVerified = true
            activeSource = .ecuData
            isGettingMap = false
            getMapStatusText = "GET MAP Selesai"
            showToast("GET MAP Berhasil (Simulasi ECU)")
            return
        }

        defer {
            isGettingMap = false
            // Selalu kirim 160A agar ESP32 kembali ke mode stream & mereset masa tunggu transfer
            sendCommand("160A")
            startKeepAlive()
        }

        do {
            sendCommand("160B")
            try? await waitForToken("1A00", timeoutSec: 0.8)
            try? await Task.sleep(nanoseconds: 65_000_000)
            assembler.reset()

            getMapProgress = 0.10
            getMapStatusText = "Handshake ECU (1616)..."
            sendCommand("1616")
            do {
                try await waitForToken("9616", timeoutSec: 2.5)
            } catch {
                throw NSError(
                    domain: "JukenNoEcu",
                    code: -3,
                    userInfo: [NSLocalizedDescriptionKey: "ECU belum merespon — pastikan kontak motor ON (atau nyalakan Mode Demo ESP32)"]
                )
            }

            getMapProgress = 0.18
            getMapStatusText = "Membaca Blok #B1# (Kalibrasi, Limiter, Warm-Up)..."
            sendCommand("1501;0")
            try await waitForToken("B1", timeoutSec: 6.0)

            getMapProgress = 0.30
            getMapStatusText = "Membaca Blok #B2# (Base, Koreksi, Ign, Inj)..."
            sendCommand("1502;1")
            try await waitForToken("B2", timeoutSec: 15.0)

            getMapProgress = 0.95
            getMapStatusText = "Verifikasi CRC32 (1500)..."
            sendCommand("1500")
            try? await waitForToken("9500", timeoutSec: 3.0)

            ecuMap.name = "\(ecuMap.ecuModelName) (Data ECU)"
            ecuMap.updatedAt = Date()
            hasLoadedEcuMap = true
            activeSource = .ecuData
            getMapProgress = 1.0
            getMapStatusText = "GET MAP BERHASIL!"
            showToast("GET MAP Berhasil! Semua tabel ECU telah dimuat.")
        } catch {
            getMapStatusText = "GET MAP Gagal: \(error.localizedDescription)"
            showToast(error.localizedDescription)
        }
    }

    private func startKeepAlive() {
        stopKeepAlive()
        guard connectionMode != .simulator else { return }
        keepAliveTickCount = 0
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 4.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isConnected, !self.isGettingMap, self.downloadingEspId == nil else { return }
                self.keepAliveTickCount += 1
                self.sendCommand("1B00", log: false)
                if self.keepAliveTickCount % 2 == 0 {
                    self.sendCommand("@ESP:STATUS", log: false)
                }
            }
        }
    }

    private func stopKeepAlive() {
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
    }

    private func waitForToken(_ token: String, timeoutSec: Double) async throws {
        if let prev = waiters.removeValue(forKey: token) {
            prev.resume(throwing: CancellationError())
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            waiters[token] = cont
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSec * 1_000_000_000))
                if let pending = self?.waiters.removeValue(forKey: token) {
                    pending.resume(throwing: NSError(domain: "JukenTimeout", code: -1, userInfo: [NSLocalizedDescriptionKey: "Timeout menunggu \(token)"]))
                }
            }
        }
    }

    private func resolveWaiter(_ token: String) {
        if let w = waiters.removeValue(forKey: token) {
            w.resume()
        }
    }

    private func failAllWaiters(_ msg: String) {
        let all = waiters
        waiters.removeAll()
        for (_, cont) in all {
            cont.resume(throwing: NSError(domain: "JukenDisconnect", code: -2, userInfo: [NSLocalizedDescriptionKey: msg]))
        }
    }

    // MARK: - Pemrosesan Paket Masuk

    private func feedIncomingBytes(_ data: Data) {
        assembler.push(
            data,
            onProgress: { [weak self] tag, ratio in
                guard let self, self.isGettingMap else { return }
                if tag == "B1" {
                    self.getMapProgress = 0.18 + ratio * 0.12
                } else if tag == "B2" {
                    self.getMapProgress = 0.30 + ratio * 0.65
                    self.getMapStatusText = "Membaca #B2# (\(Int((ratio * 100).rounded()))%)..."
                }
            },
            onBinary: { [weak self] tag, frame in
                guard let self else { return }
                if tag == "B1" {
                    if JukenBinaryCodec.decodeB1(frame, into: &self.ecuMap) {
                        self.appendTrace(dir: "RX", summary: "#B1# (1022 B) · Limiter \(self.ecuMap.limiterRpm) · CRC \(JukenBinaryCodec.hexCRC(self.ecuMap.crcB1))")
                        self.resolveWaiter("B1")
                    }
                } else if tag == "B2" {
                    if JukenBinaryCodec.decodeB2(frame, into: &self.ecuMap) {
                        self.hasLoadedEcuMap = true
                        self.appendTrace(dir: "RX", summary: "#B2# (10258 B) · 5 Tabel 21x61 · CRC \(JukenBinaryCodec.hexCRC(self.ecuMap.crcB2))")
                        self.resolveWaiter("B2")
                    }
                }
            },
            onLine: { [weak self] parts, rawLine in
                guard let self else { return }
                if rawLine.hasPrefix("@ESP:") {
                    self.handleEspControlLine(rawLine)
                    return
                }
                guard let head = parts.first else { return }
                self.appendTrace(dir: "RX", summary: rawLine)

                switch head {
                case "1A00":
                    self.resolveWaiter("1A00")
                case "9616":
                    self.resolveWaiter("9616")
                case "b800":
                    if parts.count > 2 && !parts[2].isEmpty {
                        self.ecuMap.firmwareVersion = "V\(parts[2])"
                    }
                    if parts.count > 4 && !parts[4].isEmpty {
                        self.ecuMap.ecuModelName = parts[4]
                    }
                case "9500":
                    let c1 = parts.count > 1 ? UInt32(parts[1], radix: 16) : nil
                    let c2 = parts.count > 2 ? UInt32(parts[2], radix: 16) : nil
                    if let c1 {
                        self.crcVerified = (c1 == self.ecuMap.crcB1) && (c2 == nil || c2 == self.ecuMap.crcB2 || self.ecuMap.crcB2 == 0)
                    }
                    self.resolveWaiter("9500")
                case "a603":
                    self.parseLiveA603(parts)
                case "a602":
                    self.parseDiagnosticA602(parts)
                default:
                    break
                }
            }
        )
    }

    private func parseLiveA603(_ s: [String]) {
        guard s.count >= 7 else { return }
        if let tps = Int(s[1]) { live.tps = max(0, min(100, tps)) }
        if let vb = Double(s[2]) { live.vBat = vb }
        if let rpm = Int(s[4]) { live.rpm = max(0, rpm) }
        if let eotRaw = Double(s[5]) { live.eot = eotRaw / 10.0 }
        if let afr = Double(s[6]) { live.afr = afr }
        if s.count > 8, let iatRaw = Double(s[8]) { live.iat = iatRaw / 10.0 }
        if s.count > 9, let ign = Double(s[9]) { live.ignTiming = ign }
        if s.count > 10, let inj = Double(s[10]) { live.injPulseMs = inj }

        packetCounter += 1
        let now = Date()
        let dt = now.timeIntervalSince(lastHzCheck)
        if dt >= 1.0 {
            live.packetHz = Int((Double(packetCounter) / dt).rounded())
            packetCounter = 0
            lastHzCheck = now
        }
        captureLogSampleIfActive()
    }

    private func parseDiagnosticA602(_ s: [String]) {
        let b1 = (s.count > 1 ? Int(s[1]) ?? 0 : 0) & 0xFF
        let b2 = (s.count > 2 ? Int(s[2]) ?? 0 : 0) & 0xFF
        func decode2Bit(_ v: Int, actuator: Bool = false) -> SensorHealth {
            switch v & 0b11 {
            case 0b00: return .ok
            case 0b01: return actuator ? .engineOff : .error
            case 0b10: return .notAvailable
            default: return .notAvailable
            }
        }
        live.sensors["eot"] = decode2Bit(b1 >> 6)
        live.sensors["iat"] = decode2Bit(b1 >> 4)
        live.sensors["tps"] = decode2Bit(b1 >> 2)
        live.sensors["map"] = decode2Bit(b1)
        live.sensors["choke"] = decode2Bit(b2 >> 6)
        live.sensors["coil"] = decode2Bit(b2 >> 4, actuator: true)
        live.sensors["injector"] = decode2Bit(b2 >> 2, actuator: true)
        live.sensors["pump"] = decode2Bit(b2, actuator: true)
    }

    // MARK: - Protokol ESP32 Mode Saku (@ESP:*)

    private func handleEspControlLine(_ raw: String) {
        let body = String(raw.dropFirst(5))
        let semi = body.firstIndex(of: ";")
        let op = semi.map { String(body[..<$0]) } ?? body
        let arg = semi.map { String(body[body.index(after: $0)...]) } ?? ""

        switch op {
        case "STATUS":
            let f = arg.split(separator: ";").map(String.init)
            if f.count >= 6 {
                let ecuLocked = f.count > 6 ? (f[6] == "1") : espStatus.ecuConnected
                let isDemo = f.count > 7 ? (f[7] == "1") : espStatus.demoMode
                let baud = f.count > 8 ? (Int(f[8]) ?? espStatus.ecuBaud) : espStatus.ecuBaud
                espStatus = EspPocketStatus(
                    recording: f[0] == "1",
                    autoRecordOnEngine: f[1] == "1",
                    currentSamples: Int(f[2]) ?? 0,
                    currentDurationMs: Int(f[3]) ?? 0,
                    freeKb: Int(f[4]) ?? 0,
                    usedKb: Int(f[5]) ?? 0,
                    ecuConnected: ecuLocked,
                    demoMode: isDemo,
                    ecuBaud: baud
                )
                if connectionMode != .simulator && isConnected && !isGettingMap {
                    if ecuLocked {
                        connectionStage = "ECU Terkunci · \(baud) bps"
                    } else if isDemo {
                        connectionStage = "ESP32 Mode Demo Aktif"
                    } else {
                        connectionStage = "ESP32 Siap · Menunggu Soket ECU"
                    }
                }
            }
        case "LIST_BEGIN":
            pendingEspList = []
        case "LIST_ITEM":
            if let data = arg.data(using: .utf8),
               let item = try? JSONDecoder().decode(EspPocketLogSummary.self, from: data) {
                pendingEspList?.append(item)
            }
        case "LIST_END":
            if let list = pendingEspList {
                espLogs = list.sorted { $0.startedAt > $1.startedAt }
                pendingEspList = nil
            }
        case "LIST":
            if let data = arg.data(using: .utf8),
               let list = try? JSONDecoder().decode([EspPocketLogSummary].self, from: data) {
                espLogs = list.sorted { $0.startedAt > $1.startedAt }
            }
        case "BEGIN":
            if let semi2 = arg.firstIndex(of: ";") {
                let id = String(arg[..<semi2])
                let jsonStr = String(arg[arg.index(after: semi2)...])
                var title = id
                var started = Date()
                var lim = ecuMap.limiterRpm
                var modelName = ecuMap.ecuModelName
                var parsedMarkers: [LogMarker] = []
                if let jd = jsonStr.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: jd) as? [String: Any] {
                    if let t = obj["title"] as? String, !t.isEmpty { title = t }
                    if let st = obj["startedAt"] as? Double, st > 1_000_000_000_000 {
                        started = Date(timeIntervalSince1970: st / 1000.0)
                    }
                    if let l = obj["limiterRpm"] as? Int { lim = l }
                    if let m = obj["ecuModel"] as? String, !m.isEmpty { modelName = m }
                    if let rawMarkers = obj["markers"] as? [[String: Any]],
                       JSONSerialization.isValidJSONObject(rawMarkers),
                       let mData = try? JSONSerialization.data(withJSONObject: rawMarkers),
                       let decoded = try? JSONDecoder().decode([LogMarker].self, from: mData) {
                        parsedMarkers = decoded
                    }
                }
                pendingEspDownload = (id, title, started, lim, modelName, [], parsedMarkers)
            }
        case "DATA":
            if let semi2 = arg.firstIndex(of: ";"), var cur = pendingEspDownload {
                let id = String(arg[..<semi2])
                guard cur.id == id else { return }
                let rowsStr = String(arg[arg.index(after: semi2)...])
                for r in rowsStr.split(separator: "|") {
                    let cols = r.split(separator: ",").map(String.init)
                    if cols.count >= 9,
                       let ms = Int(cols[0]), let rpm = Int(cols[1]), let tps = Int(cols[2]),
                       let afr = Double(cols[3]), let ign = Double(cols[4]), let inj = Double(cols[5]),
                       let eot = Double(cols[6]), let iat = Double(cols[7]), let vb = Double(cols[8]) {
                        cur.samples.append(LogSample(tMs: ms, rpm: rpm, tps: tps, afr: afr, ign: ign, inj: inj, eot: eot, iat: iat, vBat: vb))
                    }
                }
                pendingEspDownload = cur
            }
        case "END":
            let id = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            if let cur = pendingEspDownload, cur.id == id {
                pendingEspDownload = nil
                downloadingEspId = nil
                let session = buildLogSession(
                    id: "esp_\(id)_\(Int(Date().timeIntervalSince1970))",
                    title: cur.title,
                    notes: "Diunduh dari memori internal ESP32 (Mode Saku)",
                    source: "ESP32",
                    ecuModel: cur.ecuModel,
                    limiterRpm: cur.limiter,
                    startedAt: cur.startedAt,
                    samples: cur.samples,
                    markers: cur.markers
                )
                saveLogSession(session)
                showToast("Log ESP32 \"\(session.title)\" tersimpan di iPhone")
            }
        case "ERR":
            downloadingEspId = nil
            pendingEspDownload = nil
            showToast("ESP32: \(arg)")
        default:
            break
        }
    }

    func refreshEspBlackbox() {
        sendCommand("@ESP:TIME;\(Int64(Date().timeIntervalSince1970 * 1000))", log: false)
        sendCommand("@ESP:STATUS", log: false)
        sendCommand("@ESP:LIST_PAGED", log: false)
    }

    func pullEspLog(_ id: String) {
        downloadingEspId = id
        sendCommand("@ESP:GET;\(id)", log: false)
    }

    func deleteEspLog(_ id: String) {
        sendCommand("@ESP:DEL;\(id)", log: false)
    }

    func setEspAutoRecord(_ enabled: Bool) {
        espStatus.autoRecordOnEngine = enabled
        sendCommand("@ESP:AUTO_REC;\(enabled ? 1 : 0)", log: false)
    }

    func toggleEspDemoMode() {
        guard connectionMode != .simulator, isConnected else {
            showToast("Sambungkan BLE / Wi-Fi ke ESP32 terlebih dahulu")
            return
        }
        sendCommand("@ESP:DEMO;TOGGLE", log: false)
    }

    func startEspPocketRecording() {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        sendCommand("@ESP:REC_START;Log Saku \(df.string(from: Date()))", log: false)
        sendCommand("@ESP:STATUS", log: false)
    }

    func markEspPocketRecording() {
        sendCommand("@ESP:REC_MARK;Tanda HP", log: false)
        showToast("Tanda dikirim ke memori Mode Saku ESP32")
    }

    func stopEspPocketRecording() {
        sendCommand("@ESP:REC_STOP", log: false)
        sendCommand("@ESP:STATUS", log: false)
    }

    // MARK: - Simulator Fisika Motor (Vario 125 KZR 59mm CVT)

    private func startSimulatorLoop() {
        simTimer?.invalidate()
        simTimer = Timer.scheduledTimer(withTimeInterval: 0.065, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepSimulator()
            }
        }
    }

    private func stepSimulator() {
        guard connectionMode == .simulator else { return }
        simTick += 1
        if simDynoActive {
            dynoStep += 1
            if dynoStep <= 15 { simThrottlePct = Double(dynoStep) * 5.0 }
            else if dynoStep <= 45 { simThrottlePct = 80.0 }
            else if dynoStep <= 85 { simThrottlePct = 100.0 }
            else if dynoStep <= 105 { simThrottlePct = 0.0 }
            else { simDynoActive = false; dynoStep = 0 }
        }

        let tps = simEngineOn ? Int(simThrottlePct.rounded()) : 0
        if !simEngineOn {
            simRpmFloat = max(0.0, simRpmFloat * 0.80)
            if simRpmFloat < 90 { simRpmFloat = 0 }
            simEotFloat = max(31.0, simEotFloat - 0.01)
        } else {
            let targetRpm = 1480.0 + pow(Double(tps) / 100.0, 0.76) * Double(currentMap.limiterRpm - 1400) + sin(Double(simTick) * 0.4) * 28.0
            simRpmFloat += (targetRpm - simRpmFloat) * 0.16
            if Int(simRpmFloat) >= currentMap.limiterRpm {
                simRpmFloat = Double(currentMap.limiterRpm - (simTick % 2 == 0 ? 160 : 30))
            }
            let targetEot = 68.5 + (simRpmFloat / 12000.0) * 9.5 // Bypass thermostat ~68-78 °C
            simEotFloat += (targetEot - simEotFloat) * 0.008
        }

        let rpm = max(0, Int(simRpmFloat.rounded()))
        let row = JukenAxes.nearestTpsRow(tps)
        let col = JukenAxes.nearestRpmCol(max(1000, rpm))
        let tempIdx = JukenAxes.nearestTempIdx(simEotFloat)
        let mapRef = currentMap

        let ignWarm = mapRef.ignWarmUpDeg[tempIdx]
        let fuelWarm = mapRef.fuelWarmUpMs[tempIdx]
        let ign = simEngineOn ? mapRef.cellValue(kind: .ignitionTiming, row: row, col: col) + ignWarm : 0.0
        let effPw = simEngineOn ? mapRef.cellValue(kind: .effectivePulse, row: row, col: col) + fuelWarm : 0.0
        let corr = Double(mapRef.fuelCorrection[mapRef.index(row: row, col: col)])
        let baseAfr = (14.4 - (Double(tps) / 100.0) * 1.45) / (1.0 + corr / 100.0 * 0.35)
        let afr = simEngineOn ? max(10.5, min(18.0, baseAfr + sin(Double(simTick) * 0.33) * 0.07)) : 14.7

        live.tps = tps
        live.rpm = rpm
        live.vBat = simEngineOn ? 13.9 + min(0.3, Double(rpm) / 36000.0) : 12.6
        live.eot = (simEotFloat * 10.0).rounded() / 10.0
        live.iat = 30.5
        live.afr = (afr * 10.0).rounded() / 10.0
        live.ignTiming = (ign * 10.0).rounded() / 10.0
        live.injPulseMs = (effPw * 100.0).rounded() / 100.0
        live.packetHz = 15
        let actState: SensorHealth = simEngineOn ? .ok : .engineOff
        live.sensors["coil"] = actState
        live.sensors["injector"] = actState
        live.sensors["pump"] = actState

        captureLogSampleIfActive()
    }

    private func handleSimulatorCommand(_ cmd: String) {
        if cmd == "1616" {
            appendTrace(dir: "RX", summary: "b800;1;4.21;0;JUKEN 5++ VARIO 125 KZR")
            appendTrace(dir: "RX", summary: "9616")
            resolveWaiter("9616")
        }
    }

    func triggerSimDynoSweep() {
        guard connectionMode == .simulator else { return }
        simEngineOn = true
        dynoStep = 0
        simDynoActive.toggle()
    }

    func blipSimThrottle() {
        guard connectionMode == .simulator else { return }
        simEngineOn = true
        simThrottlePct = 95
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 750_000_000)
            if !self.simDynoActive { self.simThrottlePct = 0 }
        }
    }

    // MARK: - Perekam Data Logger iPhone

    func toggleRecording() {
        if isRecording {
            stopRecordingAndSave()
        } else {
            startRecording()
        }
    }

    func startRecording(customTitle: String? = nil) {
        guard !isRecording else { return }
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        recTitle = customTitle ?? "Sesi Log \(df.string(from: Date()))"
        recStartDate = Date()
        recSamplesBuf.removeAll()
        recMarkersBuf.removeAll()
        recElapsedMs = 0
        recSampleCount = 0
        isRecording = true
        captureLogSampleIfActive()
        if connectionMode != .simulator && isConnected {
            sendCommand("@ESP:REC_START;\(recTitle)", log: false)
        }
        showToast("Merekam data telemetri...")
    }

    func addLogMarker(_ label: String = "") {
        guard isRecording else { return }
        let ms = max(0, Int(Date().timeIntervalSince(recStartDate) * 1000.0))
        let text = label.isEmpty ? "Tanda #\(recMarkersBuf.count + 1)" : label
        recMarkersBuf.append(LogMarker(tMs: ms, label: text, rpm: live.rpm, tps: live.tps, afr: live.afr))
        if connectionMode != .simulator && isConnected {
            sendCommand("@ESP:REC_MARK;\(text)", log: false)
        }
        showToast("Tanda ditambahkan pada \(live.rpm) RPM")
    }

    func stopRecordingAndSave() {
        guard isRecording else { return }
        isRecording = false
        if connectionMode != .simulator && isConnected {
            sendCommand("@ESP:REC_STOP", log: false)
        }
        guard recSamplesBuf.count >= 2 else {
            showToast("Rekaman terlalu pendek untuk disimpan")
            return
        }
        let session = buildLogSession(
            id: "ios_\(Int(Date().timeIntervalSince1970))",
            title: recTitle,
            notes: "Direkam langsung di aplikasi Juken 5+ iPhone",
            source: connectionMode.rawValue,
            ecuModel: currentMap.ecuModelName,
            limiterRpm: currentMap.limiterRpm,
            startedAt: recStartDate,
            samples: recSamplesBuf,
            markers: recMarkersBuf
        )
        saveLogSession(session)
        showToast("Rekaman \"\(session.title)\" disimpan (\(session.samples.count) sampel)")
    }

    private func captureLogSampleIfActive() {
        guard isRecording else { return }
        let ms = max(0, Int(Date().timeIntervalSince(recStartDate) * 1000.0))
        recElapsedMs = ms
        recSamplesBuf.append(LogSample(
            tMs: ms, rpm: live.rpm, tps: live.tps, afr: live.afr,
            ign: live.ignTiming, inj: live.injPulseMs,
            eot: live.eot, iat: live.iat, vBat: live.vBat
        ))
        recSampleCount = recSamplesBuf.count
    }

    private func buildLogSession(
        id: String, title: String, notes: String, source: String,
        ecuModel: String, limiterRpm: Int, startedAt: Date,
        samples: [LogSample], markers: [LogMarker]
    ) -> DataLogSession {
        var peakRpm = 0
        var minAfr = 99.0
        var maxAfr = 0.0
        var peakEot = 0.0
        for s in samples {
            if s.rpm > peakRpm { peakRpm = s.rpm }
            if s.rpm > 400 && s.afr > 0 {
                if s.afr < minAfr { minAfr = s.afr }
                if s.afr > maxAfr { maxAfr = s.afr }
            }
            if s.eot > peakEot { peakEot = s.eot }
        }
        if minAfr > 90 { minAfr = samples.first?.afr ?? 14.7; maxAfr = minAfr }
        let dur = max(0, (samples.last?.tMs ?? 0) - (samples.first?.tMs ?? 0))
        return DataLogSession(
            id: id, title: title, notes: notes, source: source,
            ecuModel: ecuModel, limiterRpm: limiterRpm, startedAt: startedAt,
            durationMs: dur, peakRpm: peakRpm, minAfr: minAfr, maxAfr: maxAfr,
            peakEot: peakEot, samples: samples, markers: markers
        )
    }

    // MARK: - Penyimpanan File Map (.j5map) & Log (.j5log) di iPhone

    private var mapsDir: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JukenMaps", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var logsDir: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JukenLogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func ensureDefaultFilesAndLogs() {
        let seededKey = "juken5_native_seeded_v1"
        guard !UserDefaults.standard.bool(forKey: seededKey) else { return }
        UserDefaults.standard.set(true, forKey: seededKey)

        saveMapToDisk(JukenPresets.vario125KzrOriginal(), fileName: "Vario125_KZR_59mm_Asli")
        saveMapToDisk(JukenPresets.vario125KzrRecommendedSafe(), fileName: "Vario125_KZR_59mm_UsulanSafe")

        // Buat 1 contoh log dyno pull agar halaman AFR History langsung bisa dicoba
        var demoSamples: [LogSample] = []
        let mapRef = JukenPresets.vario125KzrOriginal()
        for step in 0...160 {
            let ms = step * 100
            let tps = step < 20 ? 0 : (step < 55 ? Int(Double(step - 20) * 2.5) : (step < 125 ? 100 : 0))
            let rpm = step < 20 ? 1520 : (step < 125 ? min(11100, 1800 + (step - 20) * 92) : max(1600, 11000 - (step - 125) * 260))
            let r = JukenAxes.nearestTpsRow(tps)
            let c = JukenAxes.nearestRpmCol(rpm)
            let ign = mapRef.cellValue(kind: .ignitionTiming, row: r, col: c)
            let pw = mapRef.cellValue(kind: .effectivePulse, row: r, col: c)
            let afr = tps > 70 ? 12.9 : (tps == 0 && rpm > 4000 ? 16.2 : 14.3)
            demoSamples.append(LogSample(tMs: ms, rpm: rpm, tps: tps, afr: afr, ign: ign, inj: pw, eot: 71.5, iat: 30.2, vBat: 14.0))
        }
        let demoSession = buildLogSession(
            id: "demo_dyno_kzr59",
            title: "Contoh Tarikan Vario 125 59mm (Simulasi)",
            notes: "Contoh sesi untuk menguji Grafik & AFR History Heatmap",
            source: "Simulasi",
            ecuModel: mapRef.ecuModelName,
            limiterRpm: mapRef.limiterRpm,
            startedAt: Date().addingTimeInterval(-600),
            samples: demoSamples,
            markers: [LogMarker(tMs: 8500, label: "WOT Puncak Torsi", rpm: 7800, tps: 100, afr: 12.9)]
        )
        saveLogSession(demoSession)
    }

    func reloadSavedMapFiles() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: mapsDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        savedMapFiles = urls.filter { $0.pathExtension == "j5map" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func saveMapToDisk(_ map: JukenMapData, fileName: String) {
        let safe = fileName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = safe.isEmpty ? "Map_\(Int(Date().timeIntervalSince1970))" : safe
        let url = mapsDir.appendingPathComponent("\(finalName).j5map")
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(map) {
            try? data.write(to: url, options: .atomic)
            reloadSavedMapFiles()
        }
    }

    func openMapFile(_ url: URL) {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              var loaded = try? dec.decode(JukenMapData.self, from: data) else {
            showToast("Gagal membaca file map")
            return
        }
        JukenBinaryCodec.refreshCRCs(&loaded)
        fileMap = loaded
        activeSource = .fileData
        showToast("Map \"\(loaded.name)\" dibuka ke FILE DATA")
    }

    func deleteMapFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reloadSavedMapFiles()
    }

    func exportMapCSVFile(_ map: JukenMapData) -> URL? {
        let csv = JukenBinaryCodec.exportSpreadsheetCSV(map)
        let safe = map.name.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).csv")
        try? csv.data(using: .utf8)?.write(to: url, options: .atomic)
        return url
    }

    func reloadSavedLogs() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: nil)) ?? []
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var loaded: [DataLogSession] = []
        for u in urls where u.pathExtension == "j5log" {
            if let d = try? Data(contentsOf: u), let s = try? dec.decode(DataLogSession.self, from: d) {
                loaded.append(s)
            }
        }
        savedLogs = loaded.sorted { $0.startedAt > $1.startedAt }
    }

    func saveLogSession(_ session: DataLogSession) {
        let url = logsDir.appendingPathComponent("\(session.id).j5log")
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(session) {
            try? d.write(to: url, options: .atomic)
            reloadSavedLogs()
        }
    }

    func deleteLogSession(_ session: DataLogSession) {
        let url = logsDir.appendingPathComponent("\(session.id).j5log")
        try? FileManager.default.removeItem(at: url)
        reloadSavedLogs()
    }

    func exportLogCSVFile(_ session: DataLogSession) -> URL? {
        var rows = ["time_ms,rpm,tps,afr,ign_deg,inj_ms,eot_c,iat_c,vbat_v"]
        rows.reserveCapacity(session.samples.count + 1)
        for s in session.samples {
            rows.append(String(format: "%d,%d,%d,%.1f,%.1f,%.2f,%.1f,%.1f,%.1f",
                               s.tMs, s.rpm, s.tps, s.afr, s.ign, s.inj, s.eot, s.iat, s.vBat))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(session.id).csv")
        try? rows.joined(separator: "\r\n").data(using: .utf8)?.write(to: url, options: .atomic)
        return url
    }

    // MARK: - Monitor Serial

    private func appendTrace(dir: String, summary: String) {
        if dir == "RX" && summary.hasPrefix("a603;"), let first = serialTraces.first,
           first.dir == "RX" && first.summary.hasPrefix("a603;") {
            serialTraces[0] = SerialTraceEntry(id: traceSeq, time: Self.nowTimeStr(), dir: dir, summary: summary)
            traceSeq += 1
            return
        }
        serialTraces.insert(SerialTraceEntry(id: traceSeq, time: Self.nowTimeStr(), dir: dir, summary: summary), at: 0)
        traceSeq += 1
        if serialTraces.count > 80 {
            serialTraces.removeLast(serialTraces.count - 80)
        }
    }

    private static func nowTimeStr() -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df.string(from: Date())
    }
}
