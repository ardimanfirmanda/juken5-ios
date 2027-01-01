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

            var lineBreakIdx: Int? = nil
            var binaryHeaderIdx: Int? = nil
            let count = buf.count
            // Baris kontrol "@ESP:" selalu teks murni. Jangan pernah memotongnya walau berisi pola "#B1#" atau "#B2#".
            let isEspControlLine = count >= 5 &&
                buf[s] == 0x40 && buf[s + 1] == 0x45 && buf[s + 2] == 0x53 &&
                buf[s + 3] == 0x50 && buf[s + 4] == 0x3A
            for offset in 0..<count {
                let b = buf[s + offset]
                if !isEspControlLine && offset > 0 && b == 0x23 && offset + 3 < count {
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
            if buf.isEmpty {
                buf.removeAll(keepingCapacity: true)
            } else if buf.startIndex > 32768 {
                buf = Data(buf)
            }
            emitDecodedLine(lineData, onLine: onLine)
        }
        if buf.isEmpty {
            buf.removeAll(keepingCapacity: true)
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
    // 3 Mode Koneksi Murni Tanpa Simulasi: Wi-Fi Only, BT Only, atau Keduanya
    @Published var connectionMode: ConnectionMode
    @Published var wifiUrl: String = UserDefaults.standard.string(forKey: "juken5_ws_url") ?? "ws://192.168.4.1/ws"

    @Published var isWifiConnected: Bool = false
    @Published var isBleConnected: Bool = false
    @Published var isConnected: Bool = false
    @Published var activeChannel: ActiveLinkChannel = .none

    @Published var wifiStageText: String = "Belum Terhubung"
    @Published var bleStageText: String = "Belum Terhubung"
    @Published var bleStateText: String = "Siap"
    @Published var connectionStage: String = "Belum Terhubung"
    @Published var connectedDeviceName: String = "Belum Terhubung"
    @Published var discoveredBLE: [DiscoveredBLEDevice] = []

    // Sumber Map (Radio ECU DATA vs FILE DATA)
    @Published var activeSource: MapSource = .fileData
    @Published var ecuMap: JukenMapData = JukenPresets.vario125KzrOriginal()
    @Published var fileMap: JukenMapData = JukenPresets.vario125KzrOriginal()
    @Published var hasLoadedEcuMap: Bool = false
    @Published var crcVerified: Bool = false
    @Published var compareWithEcu: Bool = false

    // Status GET MAP & TULIS ECU (Staged Octal PSRAM + Verifikasi CRC-32)
    @Published var isGettingMap: Bool = false
    @Published var getMapProgress: Double = 0.0
    @Published var getMapStatusText: String = ""

    @Published var goldenBackup: GoldenEcuBackup? = nil
    @Published var shortcutState: ShortcutActiveState = ShortcutActiveState()
    @Published var appliedShortcutState: ShortcutActiveState = ShortcutActiveState()
    /// Catatan isi ECU yang ditulis aplikasi ini (dasar Shortcut hasil Auto Tune + tulis yang terputus).
    @Published private(set) var ecuWriteRecord: EcuWriteRecord = EcuWriteRecord()
    @Published var isWritingEcu: Bool = false
    @Published var writeProgress: Double = 0.0
    @Published var writeStatusText: String = ""

    // Otorisasi tulis ECU (Firmware ESP32-S3 v5: PIN perangkat / pairing BLE)
    @Published var espWriteAuth: EspWriteAuthState = .unknown
    @Published var pinPromptVisible: Bool = false
    @Published var pinPromptMessage: String = ""
    @Published private(set) var hasSavedEspPin: Bool = EspPinKeychain.load() != nil
    private var pinPromptContinuation: CheckedContinuation<String?, Never>? = nil
    private var lastAuthStateAllowed: Bool = false

    // Auto Tune AFR (Porting Juken PC v0.5) — array besar non-@Published agar bebas badai CoW 15 Hz
    @Published private(set) var autoTuneRevision: Int = 0
    @Published var autoTuneRecording: Bool = false
    @Published var autoTuneSettings: AutoTuneSettings = AutoTuneSettings()
    @Published private(set) var autoTuneLastVerdict: AutoTuneVerdict? = nil
    @Published private(set) var autoTuneUndoFuelCorrection: [Int]? = nil
    @Published private(set) var ecuLoadedCore: Int = 0
    private(set) var autoTuneEngine: AutoTuneEngine = AutoTuneEngine()
    private let autoTuneStartMonotonic: TimeInterval = ProcessInfo.processInfo.systemUptime

    // Kontrol Emoticon GIF & Orientasi Layar Bulat GC9A01 (ESP32-S3)
    @Published var companionConfig: CompanionGifConfig = CompanionGifConfig()
    @Published var companionFirmwareStatus: CompanionFirmwareLinkStatus = .unknown
    @Published var isSyncingCompanion: Bool = false
    @Published var lastCompanionPreviewGif: String = "mac_dinh.gif"
    @Published var lastCompanionPreviewLabel: String = "Langsam Normal"
    @Published var tftRotation: Int = 0       // 0=0°, 1=90°, 2=180°, 3=270°
    @Published var tftBrightness: Int = 100   // 10..100%

    private var lastReportedCalCrc: UInt32? = nil
    private var lastReportedMapCrc: UInt32? = nil
    private var lastWriteDoneCrc: UInt32? = nil

    // Telemetri Live Murni (0 saat belum tersambung ke ESP32/ECU)
    @Published var live: LiveTelemetry = LiveTelemetry()

    // Histori Jejak Pergerakan RPM / TPS / EOT lintas semua menu tabel
    // Array besar disimpan non-@Published agar bebas Copy-on-Write & bebas badai notifikasi 15 Hz
    @Published var showMapTrail: Bool = true
    @Published private(set) var trailRevision: Int = 0
    private(set) var trailCellHits: [Int] = [Int](repeating: 0, count: JukenAxes.cellCount)
    private(set) var trailCellAfrSum: [Double] = [Double](repeating: 0.0, count: JukenAxes.cellCount)
    private(set) var trailCellAfrCount: [Int] = [Int](repeating: 0, count: JukenAxes.cellCount)
    private(set) var trailMaxCellHits: Int = 0
    private(set) var trailVisitedCellsCount: Int = 0
    private(set) var trailTotalSamples: Int = 0
    private(set) var trailRowVisited: [Bool] = [Bool](repeating: false, count: JukenAxes.rows)
    private(set) var trailColVisited: [Bool] = [Bool](repeating: false, count: JukenAxes.cols)
    private(set) var trailTempHits: [Int] = [Int](repeating: 0, count: JukenAxes.temp.count)
    private(set) var trailMaxTempHits: Int = 0
    private(set) var trailRpmColHits: [Int] = [Int](repeating: 0, count: JukenAxes.cols)
    private(set) var trailMaxRpmColHits: Int = 0
    /// Salinan jejak untuk tabel besar, diperbarui paling sering sekali per detik supaya tabel tidak digambar ulang tiap paket.
    private(set) var trailSnapshot = MapTrailSnapshot()
    private var trailSnapshotDirty = false
    private var trailSnapshotTime: TimeInterval = 0

    // Perekam Data Logger (iPhone & MicroSD ESP32)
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

    var currentMapStats: MapSummaryStats {
        activeSource == .ecuData ? ecuMapStats : fileMapStats
    }

    var isEditingAllowed: Bool {
        activeSource == .fileData
    }

    private var ecuMapStats: MapSummaryStats = MapSummaryStats()
    private var fileMapStats: MapSummaryStats = MapSummaryStats()
    private var crcDebounceTask: Task<Void, Never>? = nil
    private var fileMapCrcDirty: Bool = false
    /// CRC #B2# map ECU yang menjadi asal FILE DATA. nil = preset / file, tidak boleh dikirim ke ECU.
    private var fileMapEcuB2Crc: UInt32? = nil
    private var lastA603TraceTime: TimeInterval = 0

    private static let traceTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()

    private let wifi = WiFiWebSocketTransport()
    private let ble = BLETransport()
    private let assembler = JukenStreamAssembler()
    private var keepAliveTimer: Timer?

    // Sambung ulang otomatis setelah koneksi putus tanpa diminta pengguna
    private var userWantsConnection: Bool = true
    private var wifiRetryTask: Task<Void, Never>? = nil
    private var bleRetryTask: Task<Void, Never>? = nil
    private var wifiRetryCount: Int = 0
    private var bleRetryCount: Int = 0
    private var wasInBackground: Bool = false

    private var wifiPeerLabel: String = "ESP32 Wi-Fi"
    private var blePeerLabel: String = "Juken5-iOS"

    private var traceSeq: Int = 1
    private var packetCounter: Int = 0
    private var keepAliveTickCount: Int = 0
    private var lastHzCheck: Date = Date()
    /// Setiap penantian punya id agar timer penantian lama tidak menggagalkan penantian baru untuk token yang sama.
    private var waiters: [String: (id: Int, cont: CheckedContinuation<Void, Error>)] = [:]
    private var waiterSeq: Int = 0

    private var recStartDate: Date = Date()
    private var recSamplesBuf: [LogSample] = []
    private var recMarkersBuf: [LogMarker] = []
    private var pendingEspList: [EspPocketLogSummary]? = nil
    private var pendingEspDownload: (id: String, title: String, startedAt: Date, limiter: Int, ecuModel: String, samples: [LogSample], markers: [LogMarker])? = nil

    init() {
        let savedModeRaw = UserDefaults.standard.string(forKey: "juken5_conn_mode_v3") ?? ConnectionMode.both.rawValue
        self.connectionMode = ConnectionMode(rawValue: savedModeRaw) ?? .both
        self.ecuMapStats = MapSummaryStats.compute(from: ecuMap)
        self.fileMapStats = MapSummaryStats.compute(from: fileMap)

        loadAutoTuneAndCompanionPrefs()
        setupWiFiCallbacks()
        setupBLECallbacks()
        ensureDefaultMapPresets()
        repairSeededSafePreset()
        reloadSavedMapFiles()
        loadSavedLogs()
        loadGoldenBackupAndShortcutState()
        refreshSummaryStrings()

        // Mulai pemindaian otomatis sesuai mode pilihan tanpa pernah masuk simulasi palsu
        connectSelectedMode(silentToast: true)
    }

    // MARK: - Toast

    /// Penerima data live untuk GPS dyno; dipanggil tiap paket a603, juga saat nilainya tidak berubah.
    var onLiveSample: ((LiveTelemetry) -> Void)?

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
        fileMapStats = MapSummaryStats.compute(from: fileMap)
        scheduleFileMapCrcRefresh()
    }

    private func scheduleFileMapCrcRefresh() {
        fileMapCrcDirty = true
        crcDebounceTask?.cancel()
        crcDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled, let self, self.fileMapCrcDirty else { return }
            self.flushPendingFileMapCrc()
        }
    }

    private func flushPendingFileMapCrc() {
        guard fileMapCrcDirty else { return }
        crcDebounceTask?.cancel()
        crcDebounceTask = nil
        fileMapCrcDirty = false
        JukenBinaryCodec.refreshCRCs(&fileMap)
    }

    func copyEcuToFileData() {
        var copy = ecuMap
        copy.name = "\(ecuMap.ecuModelName) (Salinan ECU)"
        copy.updatedAt = Date()
        fileMap = copy
        fileMapEcuB2Crc = hasLoadedEcuMap ? ecuMap.crcB2 : nil
        autoTuneUndoFuelCorrection = nil
        fileMapCrcDirty = false
        fileMapStats = ecuMapStats
        activeSource = .fileData
        showToast("Data ECU disalin ke FILE DATA — siap diedit & dibandingkan")
    }

    func loadPresetOriginal() {
        fileMap = JukenPresets.vario125KzrOriginal()
        fileMapEcuB2Crc = nil
        autoTuneUndoFuelCorrection = nil
        fileMapCrcDirty = false
        fileMapStats = MapSummaryStats.compute(from: fileMap)
        activeSource = .fileData
        showToast("Preset Vario 125 KZR 59mm (Map Asli) dimuat ke FILE DATA")
    }

    func loadPresetRecommendedSafe() {
        fileMap = JukenPresets.vario125KzrRecommendedSafe()
        fileMapEcuB2Crc = nil
        autoTuneUndoFuelCorrection = nil
        fileMapCrcDirty = false
        fileMapStats = MapSummaryStats.compute(from: fileMap)
        activeSource = .fileData
        showToast("Preset Vario 125 KZR 59mm (Usulan Safe) dimuat ke FILE DATA")
    }

    // MARK: - 3 Mode Koneksi: Wi-Fi Only / BT Only / Keduanya

    private static func retryDelaySec(_ attempt: Int) -> Double {
        let steps: [Double] = [2, 4, 8, 15, 30]
        return steps[min(max(0, attempt), steps.count - 1)]
    }

    private func cancelReconnects() {
        wifiRetryTask?.cancel()
        wifiRetryTask = nil
        bleRetryTask?.cancel()
        bleRetryTask = nil
        wifiRetryCount = 0
        bleRetryCount = 0
    }

    private func scheduleWifiReconnect() {
        wifiRetryTask?.cancel()
        guard userWantsConnection, connectionMode.usesWiFi, !isWifiConnected else { return }
        let delay = Self.retryDelaySec(wifiRetryCount)
        wifiRetryCount += 1
        wifiRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self,
                  self.userWantsConnection, self.connectionMode.usesWiFi, !self.isWifiConnected else { return }
            self.wifi.connect(urlString: self.wifiUrl)
        }
    }

    private func scheduleBleReconnect() {
        bleRetryTask?.cancel()
        guard userWantsConnection, connectionMode.usesBT, !isBleConnected else { return }
        let delay = Self.retryDelaySec(bleRetryCount)
        bleRetryCount += 1
        bleRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self,
                  self.userWantsConnection, self.connectionMode.usesBT,
                  !self.isBleConnected, !self.ble.hasTarget else { return }
            self.bleStageText = "Menyambung ulang BT BLE..."
            self.refreshSummaryStrings()
            if !self.ble.reconnectLast() {
                self.ble.startScan(autoConnectJuken: true)
            }
        }
    }

    func appDidEnterBackground() {
        wasInBackground = true
    }

    /// Saat aplikasi dibuka lagi, langsung coba sambung tanpa menunggu jeda percobaan.
    func appDidBecomeActive() {
        guard wasInBackground else { return }
        wasInBackground = false
        guard userWantsConnection else { return }
        wifiRetryCount = 0
        bleRetryCount = 0
        scheduleWifiReconnect()
        scheduleBleReconnect()
    }

    func selectConnectionMode(_ mode: ConnectionMode) {
        connectionMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "juken5_conn_mode_v3")

        if !mode.usesWiFi {
            wifi.disconnect()
            isWifiConnected = false
            wifiStageText = "Nonaktif (Mode BT Only)"
        } else if !isWifiConnected {
            wifiStageText = "Siap menyambung Wi-Fi..."
        }

        if !mode.usesBT {
            ble.disconnect()
            isBleConnected = false
            bleStageText = "Nonaktif (Mode Wi-Fi Only)"
        } else if !isBleConnected {
            bleStageText = "Siap memindai BT BLE..."
        }

        recomputeActiveChannel(triggerHandshakeIfNeeded: true)
        connectSelectedMode(silentToast: false)
    }

    func connectSelectedMode(urlText: String? = nil, silentToast: Bool = false) {
        userWantsConnection = true
        cancelReconnects()
        if let u = urlText?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty {
            wifiUrl = u
            UserDefaults.standard.set(u, forKey: "juken5_ws_url")
        }

        if connectionMode.usesWiFi && !isWifiConnected {
            wifiStageText = "Menghubungi \(wifiUrl)..."
            wifi.connect(urlString: wifiUrl)
        }

        if connectionMode.usesBT && !isBleConnected {
            bleStageText = "Mencari ESP32 Juken5-iOS..."
            ble.disconnect()
            ble.startScan(autoConnectJuken: true)
        }

        refreshSummaryStrings()
        if !silentToast {
            showToast("Menghubungkan dalam mode \(connectionMode.rawValue)...")
        }
    }

    func connectWiFiNow(urlText: String? = nil) {
        userWantsConnection = true
        wifiRetryTask?.cancel()
        wifiRetryCount = 0
        if !connectionMode.usesWiFi {
            connectionMode = .wifiOnly
            UserDefaults.standard.set(ConnectionMode.wifiOnly.rawValue, forKey: "juken5_conn_mode_v3")
            ble.disconnect()
            isBleConnected = false
            bleStageText = "Nonaktif (Mode Wi-Fi Only)"
        }
        if let u = urlText?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty {
            wifiUrl = u
            UserDefaults.standard.set(u, forKey: "juken5_ws_url")
        }
        wifi.disconnect()
        isWifiConnected = false
        recomputeActiveChannel(triggerHandshakeIfNeeded: false)
        wifiStageText = "Menghubungi \(wifiUrl)..."
        refreshSummaryStrings()
        wifi.connect(urlString: wifiUrl)
    }

    func scanBLE(allDevices: Bool = false) {
        if !connectionMode.usesBT {
            selectConnectionMode(.btOnly)
            return
        }
        userWantsConnection = true
        bleRetryTask?.cancel()
        bleRetryCount = 0
        if !isBleConnected { ble.disconnect() }
        bleStageText = allDevices ? "Memindai semua BLE sekitar..." : "Mencari Juken5-iOS..."
        refreshSummaryStrings()
        if allDevices {
            ble.scanAllNearby()
        } else {
            ble.startScan(autoConnectJuken: true)
        }
    }

    func connectBLEDevice(_ dev: DiscoveredBLEDevice) {
        userWantsConnection = true
        bleRetryTask?.cancel()
        bleRetryCount = 0
        if !connectionMode.usesBT {
            connectionMode = .btOnly
            UserDefaults.standard.set(ConnectionMode.btOnly.rawValue, forKey: "juken5_conn_mode_v3")
            wifi.disconnect()
            isWifiConnected = false
            wifiStageText = "Nonaktif (Mode BT Only)"
        }
        ble.disconnect()
        isBleConnected = false
        recomputeActiveChannel(triggerHandshakeIfNeeded: false)
        bleStageText = "Menyambung ke \(dev.name)..."
        refreshSummaryStrings()
        ble.connect(deviceID: dev.id)
    }

    func disconnectAll() {
        userWantsConnection = false
        cancelReconnects()
        stopKeepAlive()
        wifi.disconnect()
        ble.disconnect()
        isWifiConnected = false
        isBleConnected = false
        wifiStageText = "Diputus manual"
        bleStageText = "Diputus manual"
        recomputeActiveChannel(triggerHandshakeIfNeeded: false)
        showToast("Koneksi ke ESP32 diputuskan")
    }

    private func setupWiFiCallbacks() {
        wifi.onStageChange = { [weak self] stage in
            Task { @MainActor in
                guard let self, self.connectionMode.usesWiFi else { return }
                self.wifiStageText = stage
                self.refreshSummaryStrings()
            }
        }
        wifi.onConnected = { [weak self] name in
            Task { @MainActor in
                guard let self else { return }
                guard self.connectionMode.usesWiFi else {
                    self.wifi.disconnect()
                    return
                }
                self.isWifiConnected = true
                self.wifiRetryTask?.cancel()
                self.wifiRetryCount = 0
                self.wifiPeerLabel = name
                self.wifiStageText = "Terhubung (\(name))"
                self.showToast("Wi-Fi ESP32 Terhubung!")
                self.recomputeActiveChannel(triggerHandshakeIfNeeded: true)
            }
        }
        wifi.onDisconnected = { [weak self] reason in
            Task { @MainActor in
                guard let self else { return }
                let wasActive = (self.activeChannel == .wifi)
                self.isWifiConnected = false
                if self.connectionMode.usesWiFi {
                    self.wifiStageText = reason
                }
                self.recomputeActiveChannel(triggerHandshakeIfNeeded: true)
                if wasActive && self.activeChannel == .ble {
                    self.showToast("Wi-Fi putus — otomatis beralih ke BT BLE")
                } else if wasActive {
                    self.showToast("Wi-Fi putus, mencoba sambung ulang...")
                }
                self.scheduleWifiReconnect()
            }
        }
        wifi.onReceiveText = { [weak self] text in
            Task { @MainActor in
                guard let self, self.connectionMode.usesWiFi, self.activeChannel == .wifi else { return }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("@ESP:") {
                    for line in trimmed.components(separatedBy: .newlines) {
                        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if clean.hasPrefix("@ESP:") {
                            self.handleEspControlLine(clean)
                        } else if !clean.isEmpty, let d = (clean + "\r\n").data(using: .utf8) {
                            self.feedIncomingBytes(d)
                        }
                    }
                } else if let d = text.data(using: .utf8) {
                    self.feedIncomingBytes(d)
                }
            }
        }
        wifi.onReceiveData = { [weak self] data in
            Task { @MainActor in
                guard let self, self.connectionMode.usesWiFi, self.activeChannel == .wifi else { return }
                self.feedIncomingBytes(data)
            }
        }
    }

    private func setupBLECallbacks() {
        ble.onStateChange = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .poweredOn: self.bleStateText = "Bluetooth Aktif"
                case .poweredOff: self.bleStateText = "Bluetooth iPhone Mati"
                case .unauthorized: self.bleStateText = "Izin Bluetooth Ditolak"
                case .unsupported: self.bleStateText = "BLE Tidak Didukung"
                default: self.bleStateText = "Menyiapkan BLE..."
                }
                if self.connectionMode.usesBT && !self.isBleConnected && state != .poweredOn {
                    self.bleStageText = self.bleStateText
                }
                if state == .poweredOn { self.scheduleBleReconnect() }
                self.refreshSummaryStrings()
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
                guard self.connectionMode.usesBT else {
                    self.ble.disconnect()
                    return
                }
                self.isBleConnected = true
                self.bleRetryTask?.cancel()
                self.bleRetryCount = 0
                self.blePeerLabel = name
                self.bleStageText = "Terhubung (\(name))"
                if !self.isWifiConnected {
                    self.showToast("Terhubung ke \(name) via Bluetooth BLE")
                }
                self.recomputeActiveChannel(triggerHandshakeIfNeeded: true)
            }
        }
        ble.onDisconnected = { [weak self] reason in
            Task { @MainActor in
                guard let self else { return }
                self.isBleConnected = false
                if self.connectionMode.usesBT {
                    self.bleStageText = reason ?? "BT BLE Terputus"
                }
                self.recomputeActiveChannel(triggerHandshakeIfNeeded: true)
                self.scheduleBleReconnect()
            }
        }
        ble.onReceiveData = { [weak self] data in
            Task { @MainActor in
                guard let self, self.connectionMode.usesBT, self.activeChannel == .ble else { return }
                self.feedIncomingBytes(data)
            }
        }
    }

    private func recomputeActiveChannel(triggerHandshakeIfNeeded: Bool) {
        let prev = activeChannel
        let next: ActiveLinkChannel

        switch connectionMode {
        case .wifiOnly:
            next = isWifiConnected ? .wifi : .none
        case .btOnly:
            next = isBleConnected ? .ble : .none
        case .both:
            if isWifiConnected && isBleConnected {
                // Jangan memutus GET MAP / tulis ECU / unduhan log yang sedang berjalan di tengah jalan
                if prev == .ble && (isGettingMap || isWritingEcu || downloadingEspId != nil) {
                    next = .ble
                } else {
                    next = .wifi
                }
            } else if isWifiConnected {
                next = .wifi
            } else if isBleConnected {
                next = .ble
            } else {
                next = .none
            }
        }

        let channelChanged = (prev != next)
        activeChannel = next
        isConnected = (next != .none)

        if channelChanged {
            assembler.reset()
            // Firmware v5 mengikat otorisasi ke koneksi: kanal baru = cek ulang
            espWriteAuth = .unknown
            companionFirmwareStatus = .unknown
        }

        if next == .none {
            stopKeepAlive()
            resetLiveTelemetry()
            autoTuneEngine.unconfirm()
            if autoTuneRecording {
                autoTuneRecording = false
                autoTuneEngine.recording = false
            }
            autoTuneRevision &+= 1
            if channelChanged {
                failAllWaiters("Koneksi terputus")
            }
            refreshSummaryStrings()
            return
        }

        refreshSummaryStrings()
        if channelChanged && triggerHandshakeIfNeeded {
            Task { @MainActor in
                await self.initialHandshakeAndLive()
            }
        }
    }

    private func resetLiveTelemetry() {
        live = LiveTelemetry()
        espStatus.ecuConnected = false
        espStatus.demoMode = false
    }

    private func refreshSummaryStrings() {
        switch activeChannel {
        case .wifi:
            if connectionMode == .both && isBleConnected {
                connectedDeviceName = "Wi-Fi + BT (Utama: Wi-Fi)"
            } else {
                connectedDeviceName = wifiPeerLabel
            }
        case .ble:
            connectedDeviceName = blePeerLabel
        case .none:
            connectedDeviceName = "Belum Terhubung"
        }

        if !isConnected {
            switch connectionMode {
            case .wifiOnly:
                connectionStage = wifiStageText
            case .btOnly:
                connectionStage = bleStageText
            case .both:
                connectionStage = "Wi-Fi: \(wifiStageText) · BT: \(bleStageText)"
            }
        } else if !isGettingMap && !isWritingEcu {
            let linkTag = (connectionMode == .both && isWifiConnected && isBleConnected)
                ? "Wi-Fi+BT"
                : activeChannel.rawValue
            if espStatus.ecuConnected {
                connectionStage = "\(linkTag) · ECU Aktif (\(espStatus.ecuBaud) bps)"
            } else if espStatus.demoMode {
                connectionStage = "\(linkTag) · Bench Demo ESP32"
            } else {
                connectionStage = "\(linkTag) Terhubung · Menunggu Soket ECU"
            }
        }
    }

    // MARK: - Pengiriman Perintah & Handshake GET MAP (100% Read-Only)

    func sendCommand(_ cmd: String, log: Bool = true) {
        let clean = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, isConnected else { return }
        if log { appendTrace(dir: "TX", summary: "[\(activeChannel.rawValue)] \(clean)") }
        guard let wire = (clean + "\r\n").data(using: .utf8) else { return }

        switch activeChannel {
        case .wifi:
            wifi.send(wire, opcode: 0x02)
        case .ble:
            ble.send(wire)
        case .none:
            break
        }
    }

    private func initialHandshakeAndLive() async {
        guard isConnected else { return }
        sendCommand("@ESP:TIME;\(Int64(Date().timeIntervalSince1970 * 1000))", log: false)
        sendCommand("@ESP:STATUS", log: false)
        sendCommand("@ESP:LIST_PAGED", log: false)
        sendCommand("@ESP:GIF_STATUS", log: false)
        sendCommand("@ESP:DISP_STATUS", log: false)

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
            showToast("Sambungkan ESP32 dulu (Wi-Fi / BT) sebelum GET MAP")
            return
        }
        guard !isGettingMap else { return }

        isGettingMap = true
        getMapProgress = 0.04
        getMapStatusText = "Menghentikan stream live (160B)..."
        stopKeepAlive()

        defer {
            isGettingMap = false
            sendCommand("160A")
            startKeepAlive()
            recomputeActiveChannel(triggerHandshakeIfNeeded: false)
        }

        // Bila pembacaan gagal, kembali ke map ECU terakhir yang sudah terverifikasi
        let previous = (map: ecuMap, stats: ecuMapStats, loaded: hasLoadedEcuMap, verified: crcVerified)

        do {
            let detectedCore = await resolveActiveCore()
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
                    userInfo: [NSLocalizedDescriptionKey: "ECU belum merespon — pastikan kontak motor ON"]
                )
            }

            getMapProgress = 0.18
            getMapStatusText = "Membaca Blok #B1# (Kalibrasi, Limiter, Warm-Up)..."
            sendCommand("1501;0")
            try await waitForToken("B1", timeoutSec: 6.0)

            // Core terdeteksi: baca, ulangi sekali bila rusak di jalan. Core belum diketahui: coba keduanya.
            let coreOrder: [Int] = detectedCore.map { [$0, $0] } ?? [1, 2]
            var verifiedCore: Int? = nil
            for core in coreOrder {
                getMapProgress = 0.30
                getMapStatusText = "Membaca tabel map Core \(core)..."
                sendCommand("1502;\(core)")
                try await waitForToken("B2", timeoutSec: 16.0)

                getMapProgress = 0.95
                getMapStatusText = "Verifikasi CRC32 (1500)..."
                lastReportedCalCrc = nil
                lastReportedMapCrc = nil
                sendCommand("1500")
                do {
                    try await waitForToken("9500", timeoutSec: 3.0)
                } catch let err as NSError where err.domain == "JukenTimeout" {
                    throw NSError(domain: "JukenGetMap", code: -30, userInfo: [NSLocalizedDescriptionKey: "GET MAP gagal: ECU tidak membalas pemeriksaan CRC. Coba lagi."])
                }
                guard lastReportedCalCrc == ecuMap.crcB1 else {
                    throw NSError(domain: "JukenGetMap", code: -31, userInfo: [NSLocalizedDescriptionKey: "GET MAP gagal: data pengaturan rusak saat dibaca. Coba lagi."])
                }
                if lastReportedMapCrc == ecuMap.crcB2 {
                    verifiedCore = core
                    break
                }
            }
            guard let activeCore = verifiedCore else {
                throw NSError(domain: "JukenGetMap", code: -32, userInfo: [NSLocalizedDescriptionKey: "GET MAP gagal: CRC tabel map tidak cocok dengan ECU. Coba lagi."])
            }

            ecuMap.name = "\(ecuMap.ecuModelName) (Data ECU)"
            ecuMap.updatedAt = Date()
            hasLoadedEcuMap = true
            ecuLoadedCore = activeCore
            if let reported = lastReportedMapCrc, reported == ecuMap.crcB2 {
                adoptPendingTunedBase(ifEcuB2Crc: reported)
            }
            autoTuneEngine.bind(key: AutoTuneMapKey(core: activeCore, b1Crc: ecuMap.crcB1, b2Crc: ecuMap.crcB2))
            autoTuneLastVerdict = autoTuneEngine.lastVerdict
            autoTuneRevision &+= 1
            activeSource = .ecuData

            var autoLockedBackup = false
            // Bila belum punya Backup Asli ECU dan CRC-32 B1 + B2 terverifikasi 100%, kunci otomatis sebagai Golden Backup pertama
            if goldenBackup == nil,
               let rawB1 = ecuMap.rawB1, rawB1.count == JukenBinaryCodec.b1FrameSize,
               let rawB2 = ecuMap.rawB2, rawB2.count == JukenBinaryCodec.b2FrameSize,
               lastReportedCalCrc == ecuMap.crcB1,
               lastReportedMapCrc == ecuMap.crcB2 {
                let sum = JukenBinaryCodec.readRawB1Summary(rawB1)
                let autoBak = GoldenEcuBackup(
                    ecuModelName: ecuMap.ecuModelName,
                    firmwareVersion: ecuMap.firmwareVersion,
                    capturedAt: Date(),
                    activeCore: activeCore,
                    rawB1: rawB1,
                    rawB2: rawB2,
                    crcB1: ecuMap.crcB1,
                    crcB2: ecuMap.crcB2,
                    origLimiterRpm: sum.limiterRpm,
                    origIdleRpm: sum.idleRpm,
                    origMapNo: sum.mapNo,
                    origFanTempC: sum.fanTempC,
                    origDecelSec: sum.decelSec
                )
                persistGoldenBackup(autoBak)
                autoLockedBackup = true
            }

            getMapProgress = 1.0
            getMapStatusText = "GET MAP BERHASIL!"
            showToast(autoLockedBackup
                ? "GET MAP berhasil. Backup map harian Core \(activeCore) otomatis dikunci."
                : "GET MAP berhasil. Semua tabel ECU sudah dimuat.")
        } catch {
            ecuMap = previous.map
            ecuMapStats = previous.stats
            hasLoadedEcuMap = previous.loaded
            crcVerified = previous.verified
            getMapStatusText = "GET MAP Gagal: \(error.localizedDescription)"
            showToast(error.localizedDescription)
        }
    }

    private func startKeepAlive() {
        stopKeepAlive()
        guard isConnected else { return }
        keepAliveTickCount = 0
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 4.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isConnected, !self.isGettingMap, !self.isWritingEcu, self.downloadingEspId == nil else { return }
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
            prev.cont.resume(throwing: CancellationError())
        }
        waiterSeq += 1
        let waiterId = waiterSeq
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            waiters[token] = (id: waiterId, cont: cont)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSec * 1_000_000_000))
                guard let self, let pending = self.waiters[token], pending.id == waiterId else { return }
                self.waiters.removeValue(forKey: token)
                pending.cont.resume(throwing: NSError(domain: "JukenTimeout", code: -1, userInfo: [NSLocalizedDescriptionKey: "Timeout menunggu \(token)"]))
            }
        }
    }

    private func resolveWaiter(_ token: String) {
        if let w = waiters.removeValue(forKey: token) {
            w.cont.resume()
        }
    }

    private func rejectWaiter(_ token: String, message: String) {
        if let w = waiters.removeValue(forKey: token) {
            w.cont.resume(throwing: NSError(domain: "JukenWrite", code: -10, userInfo: [NSLocalizedDescriptionKey: message]))
        }
    }

    private func rejectWaiter(_ token: String, error: Error) {
        if let w = waiters.removeValue(forKey: token) {
            w.cont.resume(throwing: error)
        }
    }

    private func failAllWaiters(_ msg: String) {
        finishPinPrompt(with: nil)
        let all = waiters
        waiters.removeAll()
        for (_, w) in all {
            w.cont.resume(throwing: NSError(domain: "JukenDisconnect", code: -2, userInfo: [NSLocalizedDescriptionKey: msg]))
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
                        self.ecuMapStats = MapSummaryStats.compute(from: self.ecuMap)
                        self.appendTrace(dir: "RX", summary: "#B1# (1022 B) · Limiter \(self.ecuMap.limiterRpm) · CRC \(JukenBinaryCodec.hexCRC(self.ecuMap.crcB1))")
                        self.resolveWaiter("B1")
                    }
                } else if tag == "B2" {
                    if JukenBinaryCodec.decodeB2(frame, into: &self.ecuMap) {
                        self.ecuMapStats = MapSummaryStats.compute(from: self.ecuMap)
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
                    self.lastReportedCalCrc = c1
                    self.lastReportedMapCrc = c2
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
        var next = live
        if let tps = Int(s[1]) { next.tps = max(0, min(100, tps)) }
        if let vb = Double(s[2]) { next.vBat = vb }
        if let coreRaw = Double(s[3]) {
            let c = Int(coreRaw.rounded())
            if c >= 1 && c <= 2 {
                next.ecuCore = c
                resolveWaiter("CORE")
            }
        }
        if let rpm = Int(s[4]) { next.rpm = max(0, rpm) }
        if let eotRaw = Double(s[5]) { next.eot = eotRaw / 10.0 }
        if let afr = Double(s[6]) { next.afr = afr }
        if s.count > 8, let iatRaw = Double(s[8]) { next.iat = iatRaw / 10.0 }
        if s.count > 7, let mapRaw = Double(s[7]) { next.mapKpa = mapRaw / 10.0 }
        if s.count > 9, let ipump = Double(s[9]) { next.ipumpRaw = ipump }
        if s.count > 10, let iinj = Double(s[10]) { next.iinjRaw = iinj }

        packetCounter += 1
        let now = Date()
        let dt = now.timeIntervalSince(lastHzCheck)
        if dt >= 1.0 {
            next.packetHz = Int((Double(packetCounter) / dt).rounded())
            packetCounter = 0
            lastHzCheck = now
        }

        let trailUpdated = recordLiveTrailSample(using: next)
        refreshTrailSnapshotIfDue()
        let autoTuneUpdated = autoTuneEngine.onTelemetry(
            next,
            timestampSec: ProcessInfo.processInfo.systemUptime - autoTuneStartMonotonic
        )
        if autoTuneUpdated {
            if autoTuneLastVerdict != autoTuneEngine.lastVerdict {
                autoTuneLastVerdict = autoTuneEngine.lastVerdict
            }
            autoTuneRevision &+= 1
        }
        if next != live {
            live = next
        } else if trailUpdated {
            trailRevision &+= 1
        }
        captureLogSampleIfActive()
        onLiveSample?(next)
    }

    private func recordLiveTrailSample(using sample: LiveTelemetry) -> Bool {
        guard sample.rpm >= 300 else { return false }
        let r = sample.activeTpsRow
        let c = sample.activeRpmCol
        let idx = r * JukenAxes.cols + c
        guard idx >= 0 && idx < trailCellHits.count else { return false }

        let prev = trailCellHits[idx]
        let next = prev + 1
        trailCellHits[idx] = next
        if prev == 0 {
            trailVisitedCellsCount += 1
        }
        if next > trailMaxCellHits {
            trailMaxCellHits = next
        }
        trailTotalSamples += 1
        trailSnapshotDirty = true
        trailRowVisited[r] = true
        trailColVisited[c] = true

        if let afr = sample.validAfr {
            trailCellAfrSum[idx] += afr
            trailCellAfrCount[idx] += 1
        }

        let rpmNext = trailRpmColHits[c] + 1
        trailRpmColHits[c] = rpmNext
        if rpmNext > trailMaxRpmColHits {
            trailMaxRpmColHits = rpmNext
        }

        if sample.eot > 0.0 && sample.eot <= 160.0 {
            let tIdx = JukenAxes.nearestTempIdx(sample.eot)
            if tIdx >= 0 && tIdx < trailTempHits.count {
                let tNext = trailTempHits[tIdx] + 1
                trailTempHits[tIdx] = tNext
                if tNext > trailMaxTempHits {
                    trailMaxTempHits = tNext
                }
            }
        }
        return true
    }

    private func refreshTrailSnapshotIfDue() {
        let now = ProcessInfo.processInfo.systemUptime
        guard trailSnapshotDirty, now - trailSnapshotTime >= 1.0 else { return }
        trailSnapshotTime = now
        trailSnapshotDirty = false
        trailSnapshot = MapTrailSnapshot(
            id: trailSnapshot.id &+ 1, hits: trailCellHits, maxHits: trailMaxCellHits,
            rowVisited: trailRowVisited, colVisited: trailColVisited
        )
    }

    func resetTrailHistory() {
        for i in 0..<trailCellHits.count {
            trailCellHits[i] = 0
            trailCellAfrSum[i] = 0.0
            trailCellAfrCount[i] = 0
        }
        for i in 0..<trailRowVisited.count { trailRowVisited[i] = false }
        for i in 0..<trailColVisited.count {
            trailColVisited[i] = false
            trailRpmColHits[i] = 0
        }
        for i in 0..<trailTempHits.count { trailTempHits[i] = 0 }
        trailMaxCellHits = 0
        trailVisitedCellsCount = 0
        trailTotalSamples = 0
        trailMaxTempHits = 0
        trailMaxRpmColHits = 0
        trailSnapshotDirty = false
        trailSnapshot = MapTrailSnapshot(id: trailSnapshot.id &+ 1)
        trailRevision &+= 1
        showToast("Jejak histori pergerakan direset")
    }

    func trailHits(row: Int, col: Int) -> Int {
        let idx = max(0, min(JukenAxes.rows - 1, row)) * JukenAxes.cols + max(0, min(JukenAxes.cols - 1, col))
        return trailCellHits[idx]
    }

    func trailAverageAfr(row: Int, col: Int) -> Double? {
        let idx = max(0, min(JukenAxes.rows - 1, row)) * JukenAxes.cols + max(0, min(JukenAxes.cols - 1, col))
        let cnt = trailCellAfrCount[idx]
        guard cnt > 0 else { return nil }
        return trailCellAfrSum[idx] / Double(cnt)
    }

    func dwellBucketHits(centerCol: Int) -> Int {
        let lo = max(0, centerCol - 1)
        let hi = min(JukenAxes.cols - 1, centerCol + 2)
        var sum = 0
        for k in lo...hi { sum += trailRpmColHits[k] }
        return sum
    }

    var dwellMaxBucketHits: Int {
        var best = 0
        for c in stride(from: 0, to: 41, by: 4) {
            let h = dwellBucketHits(centerCol: c)
            if h > best { best = h }
        }
        return best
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
        var nextSensors = live.sensors
        nextSensors["eot"] = decode2Bit(b1 >> 6)
        nextSensors["iat"] = decode2Bit(b1 >> 4)
        nextSensors["tps"] = decode2Bit(b1 >> 2)
        nextSensors["map"] = decode2Bit(b1)
        nextSensors["choke"] = decode2Bit(b2 >> 6)
        nextSensors["coil"] = decode2Bit(b2 >> 4, actuator: true)
        nextSensors["injector"] = decode2Bit(b2 >> 2, actuator: true)
        nextSensors["pump"] = decode2Bit(b2, actuator: true)
        if nextSensors != live.sensors {
            live.sensors = nextSensors
        }
    }

    // MARK: - Protokol ESP32 MicroSD Logger (@ESP:*)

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
                let radio = f.count > 9 ? f[9] : espStatus.radioMode
                let bleConn = f.count > 10 ? (f[10] == "1") : espStatus.bleConnected
                let hc05Conn = f.count > 11 ? (f[11] == "1") : espStatus.hc05Connected
                espStatus = EspPocketStatus(
                    recording: f[0] == "1",
                    autoRecordOnEngine: f[1] == "1",
                    currentSamples: Int(f[2]) ?? 0,
                    currentDurationMs: Int(f[3]) ?? 0,
                    freeKb: Int(f[4]) ?? 0,
                    usedKb: Int(f[5]) ?? 0,
                    ecuConnected: ecuLocked,
                    demoMode: isDemo,
                    ecuBaud: baud,
                    radioMode: radio,
                    bleConnected: bleConn,
                    hc05Connected: hc05Conn
                )
                refreshSummaryStrings()
            }
        case "RADIO":
            espStatus.radioMode = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            showToast("Mode Radio ESP32 -> \(espStatus.radioMode)")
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
            if let semi2 = arg.firstIndex(of: ";"), let pendingId = pendingEspDownload?.id {
                let id = String(arg[..<semi2])
                guard pendingId == id else { return }
                var rows: [LogSample] = []
                let rowsStr = String(arg[arg.index(after: semi2)...])
                for r in rowsStr.split(separator: "|") {
                    let cols = r.split(separator: ",").map(String.init)
                    if cols.count >= 9,
                       let ms = Int(cols[0]), let rpm = Int(cols[1]), let tps = Int(cols[2]),
                       let afr = Double(cols[3]), let ipump = Double(cols[4]), let iinj = Double(cols[5]),
                       let eot = Double(cols[6]), let iat = Double(cols[7]), let vb = Double(cols[8]) {
                        // Kolom ke-10 (MAP) baru ada di log firmware v5 sejak 1 Jan 2027
                        let mapKpa: Double? = cols.count > 9 ? Double(cols[9]) : nil
                        rows.append(LogSample(
                            tMs: ms, rpm: rpm, tps: tps, afr: afr,
                            ipumpRaw: ipump, iinjRaw: iinj,
                            eot: eot, iat: iat, vBat: vb, mapKpa: mapKpa
                        ))
                    }
                }
                // Ditambahkan di tempat; menyalin semua sampel tiap potongan membuat unduhan log panjang melambat
                pendingEspDownload?.samples.append(contentsOf: rows)
            }
        case "END":
            let id = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            if let cur = pendingEspDownload, cur.id == id {
                pendingEspDownload = nil
                downloadingEspId = nil
                let session = buildLogSession(
                    id: "esp_\(id)_\(Int(Date().timeIntervalSince1970))",
                    title: cur.title,
                    notes: "Diunduh dari kartu MicroSD ESP32",
                    source: "MicroSD ESP32",
                    ecuModel: cur.ecuModel,
                    limiterRpm: cur.limiter,
                    startedAt: cur.startedAt,
                    samples: cur.samples,
                    markers: cur.markers
                )
                showToast(saveLogSession(session)
                    ? "Log MicroSD \"\(session.title)\" tersimpan di iPhone"
                    : Self.logSaveFailedText)
                recomputeActiveChannel(triggerHandshakeIfNeeded: false)
            }
        case "ERR":
            downloadingEspId = nil
            pendingEspDownload = nil
            showToast("ESP32: \(arg)")
        case "AUTH_STATE":
            lastAuthStateAllowed = arg.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
            resolveWaiter("AUTH_STATE")
        case "AUTH_OK":
            resolveWaiter("AUTH_OK")
        case "AUTH_FAIL":
            let f = arg.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            if f.first == "LOCKED" {
                let secs = f.count > 1 ? (Int(f[1]) ?? 60) : 60
                espWriteAuth = .locked(secs)
                rejectWaiter("AUTH_OK", error: NSError(
                    domain: "JukenAuth", code: -21,
                    userInfo: [NSLocalizedDescriptionKey: "PIN salah terlalu sering. Otorisasi ESP32 dikunci \(secs) detik."]
                ))
            } else {
                let left = f.first.flatMap { Int($0) }
                espWriteAuth = .required
                rejectWaiter("AUTH_OK", error: NSError(
                    domain: "JukenAuth", code: -20,
                    userInfo: [NSLocalizedDescriptionKey: left.map { "PIN salah (sisa \($0) percobaan)" } ?? "PIN salah"]
                ))
            }
        case "W_READY":
            resolveWaiter("W_READY")
        case "W_ACK":
            resolveWaiter("W_ACK")
        case "W_PROG":
            if let s1 = arg.firstIndex(of: ";") {
                let pctVal = Double(arg[..<s1]) ?? 50.0
                let msg = String(arg[arg.index(after: s1)...])
                if isWritingEcu {
                    writeProgress = max(writeProgress, min(0.98, pctVal / 100.0))
                    if !msg.isEmpty { writeStatusText = msg }
                }
            }
        case "W_DONE":
            let parts = arg.split(separator: ";").map(String.init)
            if parts.count >= 2, let crc = UInt32(parts[1], radix: 16) {
                lastWriteDoneCrc = crc
            }
            resolveWaiter("W_DONE")
        case "W_ERR":
            let errText = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            // Firmware v5 menolak karena otorisasi -> buang cache agar tulis berikutnya cek ulang PIN
            if errText.lowercased().contains("otorisasi") {
                espWriteAuth = .unknown
            }
            rejectWaiter("W_READY", message: errText)
            rejectWaiter("W_ACK", message: errText)
            rejectWaiter("W_DONE", message: errText)
            showToast("Gagal Tulis ECU: \(errText)")
        case "GIF_STATUS":
            let f = arg.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            if f.count >= 1, let mode = CompanionDisplayMode(rawValue: f[0].uppercased()) {
                companionConfig.displayMode = mode
            }
            if f.count >= 2, let tint = CompanionTintOption(rawValue: f[1].uppercased()) {
                companionConfig.tint = tint
            }
            let activeGif = f.count >= 3 && !f[2].isEmpty ? f[2] : lastCompanionPreviewGif
            lastCompanionPreviewGif = activeGif
            companionFirmwareStatus = .supported(activeGif: activeGif)
            saveCompanionConfig()
            resolveWaiter("GIF_STATUS")
        case "GIF_OK":
            let clean = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                companionFirmwareStatus = .supported(activeGif: clean)
            }
            resolveWaiter("GIF_OK")
        case "DISP_STATUS":
            let f = arg.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            if f.count >= 1, let r = Int(f[0]) {
                tftRotation = r & 3
                UserDefaults.standard.set(tftRotation, forKey: Self.tftRotKey)
            }
            if f.count >= 2, let b = Int(f[1]) {
                tftBrightness = max(10, min(100, b))
                UserDefaults.standard.set(tftBrightness, forKey: Self.tftBriKey)
            }
            resolveWaiter("DISP_STATUS")
        default:
            break
        }
    }

    func refreshEspBlackbox() {
        guard isConnected else {
            showToast("Sambungkan ke ESP32 terlebih dahulu")
            return
        }
        sendCommand("@ESP:TIME;\(Int64(Date().timeIntervalSince1970 * 1000))", log: false)
        sendCommand("@ESP:STATUS", log: false)
        sendCommand("@ESP:LIST_PAGED", log: false)
        sendCommand("@ESP:GIF_STATUS", log: false)
        sendCommand("@ESP:DISP_STATUS", log: false)
    }

    func setEspHardwareRadioMode(_ modeCode: String) {
        guard isConnected else {
            showToast("Sambungkan ke ESP32 terlebih dahulu")
            return
        }
        sendCommand("@ESP:RADIO;\(modeCode)", log: true)
    }

    func pullEspLog(_ id: String) {
        guard isConnected else { return }
        downloadingEspId = id
        sendCommand("@ESP:GET;\(id)", log: false)
    }

    func deleteEspLog(_ id: String) {
        guard isConnected else { return }
        sendCommand("@ESP:DEL;\(id)", log: false)
    }

    func setEspAutoRecord(_ enabled: Bool) {
        espStatus.autoRecordOnEngine = enabled
        sendCommand("@ESP:AUTO_REC;\(enabled ? 1 : 0)", log: false)
    }

    func startEspPocketRecording() {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        sendCommand("@ESP:REC_START;Log SD \(df.string(from: Date()))", log: false)
        sendCommand("@ESP:STATUS", log: false)
    }

    func markEspPocketRecording() {
        sendCommand("@ESP:REC_MARK;Tanda HP", log: false)
        showToast("Tanda dikirim ke MicroSD ESP32")
    }

    func stopEspPocketRecording() {
        sendCommand("@ESP:REC_STOP", log: false)
        sendCommand("@ESP:STATUS", log: false)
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
        guard isConnected else {
            showToast("Sambungkan ke ESP32 dulu sebelum merekam")
            return
        }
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
        sendCommand("@ESP:REC_START;\(recTitle)", log: false)
        showToast("Merekam data telemetri...")
    }

    func addLogMarker(_ label: String = "") {
        guard isRecording else { return }
        let ms = max(0, Int(Date().timeIntervalSince(recStartDate) * 1000.0))
        let text = label.isEmpty ? "Tanda #\(recMarkersBuf.count + 1)" : label
        recMarkersBuf.append(LogMarker(tMs: ms, label: text, rpm: live.rpm, tps: live.tps, afr: live.afr))
        if isConnected {
            sendCommand("@ESP:REC_MARK;\(text)", log: false)
        }
        showToast("Tanda ditambahkan pada \(live.rpm) RPM")
    }

    func stopRecordingAndSave() {
        guard isRecording else { return }
        isRecording = false
        if isConnected {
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
            source: "\(connectionMode.rawValue) (\(activeChannel.rawValue))",
            ecuModel: currentMap.ecuModelName,
            limiterRpm: currentMap.limiterRpm,
            startedAt: recStartDate,
            samples: recSamplesBuf,
            markers: recMarkersBuf
        )
        showToast(saveLogSession(session)
            ? "Rekaman \"\(session.title)\" disimpan (\(session.samples.count) sampel)"
            : Self.logSaveFailedText)
    }

    private func captureLogSampleIfActive() {
        guard isRecording else { return }
        let ms = max(0, Int(Date().timeIntervalSince(recStartDate) * 1000.0))
        recElapsedMs = ms
        recSamplesBuf.append(LogSample(
            tMs: ms, rpm: live.rpm, tps: live.tps, afr: live.afr,
            ipumpRaw: live.ipumpRaw, iinjRaw: live.iinjRaw,
            eot: live.eot, iat: live.iat, vBat: live.vBat, mapKpa: live.mapKpa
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
            if s.rpm > 400 && AfrSignal.isValid(s.afr) {
                if s.afr < minAfr { minAfr = s.afr }
                if s.afr > maxAfr { maxAfr = s.afr }
            }
            if s.eot > peakEot { peakEot = s.eot }
        }
        if minAfr > 90 { minAfr = 0.0; maxAfr = 0.0 } // 0 = tidak ada AFR yang terbaca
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

    private var backupsDir: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JukenBackups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var goldenBackupUrl: URL {
        backupsDir.appendingPathComponent("GoldenBackup_ECU_Asli.json")
    }

    private var shortcutStateUrl: URL {
        backupsDir.appendingPathComponent("ShortcutActiveState.json")
    }

    private var ecuWriteRecordUrl: URL {
        backupsDir.appendingPathComponent("EcuWriteRecord.json")
    }

    private func loadGoldenBackupAndShortcutState() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let d = try? Data(contentsOf: goldenBackupUrl),
           let bak = try? dec.decode(GoldenEcuBackup.self, from: d),
           bak.rawB1.count == JukenBinaryCodec.b1FrameSize,
           bak.rawB2.count == JukenBinaryCodec.b2FrameSize {
            goldenBackup = bak
        }
        if let d = try? Data(contentsOf: shortcutStateUrl),
           let st = try? dec.decode(ShortcutActiveState.self, from: d) {
            shortcutState = st
            appliedShortcutState = st
        }
        if let golden = goldenBackup {
            if let d = try? Data(contentsOf: ecuWriteRecordUrl),
               let rec = try? dec.decode(EcuWriteRecord.self, from: d),
               rec.belongs(to: golden) {
                ecuWriteRecord = rec
            } else {
                // Backup dari versi lama belum punya catatan: mulai kosong, terikat pada backup ini
                ecuWriteRecord = EcuWriteRecord(golden: golden)
            }
        }
    }

    private func updateEcuWriteRecord(_ mutate: (inout EcuWriteRecord) -> Void) {
        var next = ecuWriteRecord
        mutate(&next)
        ecuWriteRecord = next
        if let d = try? JSONEncoder().encode(next) {
            try? d.write(to: ecuWriteRecordUrl, options: .atomic)
        }
    }

    /// Tulis Auto Tune yang balasannya hilang ternyata berhasil: jadikan dasar Shortcut.
    private func adoptPendingTunedBase(ifEcuB2Crc crc: UInt32) {
        guard ecuWriteRecord.pendingB2Crc == crc else { return }
        updateEcuWriteRecord { $0.commitPendingTune() }
    }

    private func persistGoldenBackup(_ backup: GoldenEcuBackup) {
        goldenBackup = backup
        updateEcuWriteRecord { $0 = EcuWriteRecord(golden: backup) }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(backup) {
            try? d.write(to: goldenBackupUrl, options: .atomic)
        }
        // Simpan juga salinan .j5map di daftar FILE DATA sebagai cadangan yang bisa dibuka/diekspor ke Excel kapan saja
        var mapCopy = ecuMap
        mapCopy.name = "BACKUP ASLI ECU (\(backup.ecuModelName))"
        mapCopy.rawB1 = backup.rawB1
        mapCopy.rawB2 = backup.rawB2
        mapCopy.crcB1 = backup.crcB1
        mapCopy.crcB2 = backup.crcB2
        if let data = try? enc.encode(mapCopy) {
            let url = mapsDir.appendingPathComponent("00_BACKUP_ASLI_ECU.j5map")
            try? data.write(to: url, options: .atomic)
            reloadSavedMapFiles()
        }
    }

    private func persistShortcutState(_ st: ShortcutActiveState) {
        appliedShortcutState = st
        let enc = JSONEncoder()
        if let d = try? enc.encode(st) {
            try? d.write(to: shortcutStateUrl, options: .atomic)
        }
    }

    // MARK: - Engine Tulis ECU Bertahap (PSRAM Staging + Verifikasi STM32 CRC-32)

    var isSafeRpmForWrite: Bool {
        live.rpm <= 2800
    }

    /// Pengapian & durasi injektor tidak dikirim ECU di data live, jadi diambil dari map hasil GET MAP.
    /// nil bila map belum dibaca, core-nya berbeda, atau mesin belum hidup (di bawah langsam).
    var liveMapCell: LiveMapCell? {
        guard isConnected, hasLoadedEcuMap, !isGettingMap,
              live.ecuCore != 0, live.ecuCore == ecuLoadedCore,
              live.rpm >= 900 else { return nil }
        let row = live.activeTpsRow
        let col = live.activeRpmCol
        let pulse = ecuMap.cellValue(kind: .effectivePulse, row: row, col: col)
        let cycleMs = 120_000.0 / Double(live.rpm)
        return LiveMapCell(
            ignitionDeg: ecuMap.cellValue(kind: .ignitionTiming, row: row, col: col),
            pulseMs: pulse,
            dutyPct: min(100.0, max(0.0, pulse / cycleMs * 100.0))
        )
    }

    var ecuCoreLabel: String {
        (live.ecuCore == 1 || live.ecuCore == 2) ? "Core \(live.ecuCore)" : "Core -"
    }

    /// Membaca core aktif dari paket live a603. Bila belum ada, minta ECU memancarkan data live lalu tunggu sebentar.
    private func resolveActiveCore() async -> Int? {
        if live.ecuCore == 1 || live.ecuCore == 2 { return live.ecuCore }
        guard isConnected else { return nil }
        sendCommand("160A")
        try? await waitForToken("CORE", timeoutSec: 1.8)
        return (live.ecuCore == 1 || live.ecuCore == 2) ? live.ecuCore : nil
    }

    /// Tolak penulisan bila core aktif ECU berbeda dengan core saat backup diambil, agar tabel tidak tertukar antar core.
    private func verifyActiveCoreMatchesBackup(_ golden: GoldenEcuBackup) async -> Bool {
        guard let core = await resolveActiveCore() else {
            showToast("Core aktif ECU belum terbaca. Tunggu data live tampil lalu coba lagi.")
            return false
        }
        guard core == golden.activeCore else {
            showToast("ECU sedang di Core \(core), backup diambil di Core \(golden.activeCore). Ambil backup ulang di core ini.")
            return false
        }
        return true
    }

    var hasPendingShortcutChanges: Bool {
        shortcutState != appliedShortcutState || ecuWriteRecord.shortcutInterrupted
    }

    /// Membaca CRC-32 #B1# dan #B2# yang benar-benar ada di ECU saat ini (hanya baca).
    private func readEcuCrcPair() async throws -> (b1: UInt32, b2: UInt32) {
        sendCommand("160B")
        defer { sendCommand("160A") }
        try? await waitForToken("1A00", timeoutSec: 0.8)
        try? await Task.sleep(nanoseconds: 65_000_000)
        assembler.reset()
        lastReportedCalCrc = nil
        lastReportedMapCrc = nil
        sendCommand("1500")
        try await waitForToken("9500", timeoutSec: 3.0)
        guard let b1 = lastReportedCalCrc, let b2 = lastReportedMapCrc else {
            throw NSError(domain: "JukenWrite", code: -13, userInfo: [NSLocalizedDescriptionKey: "CRC map ECU tidak terbaca. ECU tidak diubah."])
        }
        return (b1, b2)
    }

    /// Mengambil & mengunci Backup Asli ECU dengan verifikasi ketat CRC-32 B1 & B2 terhadap balasan 9500.
    @discardableResult
    func captureGoldenBackupFromEcu() async -> Bool {
        guard isConnected else {
            showToast("Sambungkan ke ESP32-S3 terlebih dahulu")
            return false
        }
        guard !isGettingMap && !isWritingEcu else { return false }

        isGettingMap = true
        getMapProgress = 0.05
        getMapStatusText = "Menyiapkan pembacaan Backup Asli ECU..."
        stopKeepAlive()

        defer {
            isGettingMap = false
            sendCommand("160A")
            startKeepAlive()
            recomputeActiveChannel(triggerHandshakeIfNeeded: false)
        }

        do {
            getMapStatusText = "Membaca core aktif ECU..."
            let detectedCore = await resolveActiveCore()

            sendCommand("160B")
            try? await waitForToken("1A00", timeoutSec: 0.8)
            try? await Task.sleep(nanoseconds: 70_000_000)
            assembler.reset()

            getMapProgress = 0.12
            getMapStatusText = "Mengenali ECU..."
            sendCommand("1616")
            try await waitForToken("9616", timeoutSec: 2.5)

            getMapProgress = 0.22
            getMapStatusText = "Membaca pengaturan ECU..."
            sendCommand("1501;0")
            try await waitForToken("B1", timeoutSec: 6.0)

            guard let rawB1 = ecuMap.rawB1, rawB1.count == JukenBinaryCodec.b1FrameSize else {
                throw NSError(domain: "JukenBackup", code: -4, userInfo: [NSLocalizedDescriptionKey: "Data pengaturan ECU belum lengkap, coba lagi"])
            }

            // Coba core yang terdeteksi lebih dulu. Bila CRC tabel tidak cocok, coba core satunya.
            let coreOrder: [Int] = (detectedCore == 2) ? [2, 1] : [1, 2]
            var matched: (core: Int, rawB2: Data, c1: UInt32, c2: UInt32)? = nil
            var calCrcMismatch = false

            for (attempt, core) in coreOrder.enumerated() {
                getMapProgress = attempt == 0 ? 0.35 : 0.65
                getMapStatusText = "Membaca tabel map Core \(core)..."
                sendCommand("1502;\(core)")
                try await waitForToken("B2", timeoutSec: 16.0)

                getMapStatusText = "Memeriksa keaslian data Core \(core)..."
                lastReportedCalCrc = nil
                lastReportedMapCrc = nil
                sendCommand("1500")
                try await waitForToken("9500", timeoutSec: 3.0)

                guard let ecuC1 = lastReportedCalCrc, ecuC1 == ecuMap.crcB1 else {
                    calCrcMismatch = true
                    break
                }
                if let ecuC2 = lastReportedMapCrc, ecuC2 == ecuMap.crcB2,
                   let rawB2 = ecuMap.rawB2, rawB2.count == JukenBinaryCodec.b2FrameSize {
                    matched = (core, rawB2, ecuC1, ecuC2)
                    break
                }
            }

            if calCrcMismatch {
                throw NSError(domain: "JukenBackup", code: -5, userInfo: [NSLocalizedDescriptionKey: "Data pengaturan rusak saat dibaca. Coba ambil backup lagi."])
            }
            guard let hit = matched else {
                throw NSError(domain: "JukenBackup", code: -6, userInfo: [NSLocalizedDescriptionKey: "Tabel map tidak cocok dengan ECU di Core 1 maupun Core 2. Backup dibatalkan demi keamanan."])
            }

            let sum = JukenBinaryCodec.readRawB1Summary(rawB1)
            let backup = GoldenEcuBackup(
                ecuModelName: ecuMap.ecuModelName,
                firmwareVersion: ecuMap.firmwareVersion,
                capturedAt: Date(),
                activeCore: hit.core,
                rawB1: rawB1,
                rawB2: hit.rawB2,
                crcB1: hit.c1,
                crcB2: hit.c2,
                origLimiterRpm: sum.limiterRpm,
                origIdleRpm: sum.idleRpm,
                origMapNo: sum.mapNo,
                origFanTempC: sum.fanTempC,
                origDecelSec: sum.decelSec
            )
            persistGoldenBackup(backup)
            shortcutState = ShortcutActiveState()
            persistShortcutState(shortcutState)
            hasLoadedEcuMap = true
            ecuLoadedCore = hit.core
            autoTuneEngine.bind(key: AutoTuneMapKey(core: hit.core, b1Crc: hit.c1, b2Crc: hit.c2))
            autoTuneLastVerdict = autoTuneEngine.lastVerdict
            autoTuneRevision &+= 1
            getMapProgress = 1.0
            getMapStatusText = "BACKUP TERKUNCI DI CORE \(hit.core)"
            showToast("Backup map harian Core \(hit.core) tersimpan di iPhone")
            return true
        } catch {
            getMapStatusText = "Gagal Backup: \(error.localizedDescription)"
            showToast("Gagal ambil Backup Asli: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Otorisasi Tulis ECU (Firmware ESP32-S3 v5)

    /// Dipanggil UI saat pengguna menekan OK pada dialog PIN.
    func submitPinPrompt(_ pin: String) {
        let clean = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        finishPinPrompt(with: clean.isEmpty ? nil : clean)
    }

    /// Dipanggil UI saat pengguna membatalkan dialog PIN.
    func cancelPinPrompt() {
        finishPinPrompt(with: nil)
    }

    /// Simpan PIN manual dari layar koneksi (tanpa menunggu proses tulis).
    @discardableResult
    func saveEspPin(_ pin: String) -> Bool {
        let clean = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard EspPinKeychain.save(clean) else {
            showToast("PIN harus 6 digit angka")
            return false
        }
        hasSavedEspPin = true
        if espWriteAuth != .legacyFirmware { espWriteAuth = .unknown }
        showToast("PIN ESP32 tersimpan di Keychain iPhone")
        return true
    }

    func forgetEspPin() {
        EspPinKeychain.delete()
        hasSavedEspPin = false
        showToast("PIN ESP32 dihapus dari iPhone")
    }

    private func finishPinPrompt(with pin: String?) {
        pinPromptVisible = false
        if let cont = pinPromptContinuation {
            pinPromptContinuation = nil
            cont.resume(returning: pin)
        }
    }

    private func requestPinFromUser(message: String) async -> String? {
        finishPinPrompt(with: nil)
        return await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            pinPromptContinuation = cont
            pinPromptMessage = message
            pinPromptVisible = true
        }
    }

    /// Pastikan koneksi aktif boleh menulis ECU. Firmware v4 (tidak membalas AUTH_STATE)
    /// diperlakukan sebagai "tanpa PIN" agar aplikasi tetap kompatibel.
    private func ensureEspWriteAuthorization() async throws {
        if espWriteAuth == .legacyFirmware || espWriteAuth == .authorized { return }

        lastAuthStateAllowed = false
        sendCommand("@ESP:AUTH_STATE", log: false)
        do {
            try await waitForToken("AUTH_STATE", timeoutSec: 1.5)
        } catch let err as NSError where err.domain == "JukenTimeout" {
            espWriteAuth = .legacyFirmware
            appendTrace(dir: "SYS", summary: "ESP32 tidak membalas AUTH_STATE → firmware v4 (tanpa PIN)")
            return
        }
        if lastAuthStateAllowed {
            espWriteAuth = .authorized
            return
        }

        espWriteAuth = .required
        let prevStatus = writeStatusText
        writeStatusText = "Menunggu PIN ESP32..."
        defer { writeStatusText = prevStatus }

        var message = activeChannel == .ble
            ? "Masukkan PIN 6 digit yang tampil di layar ESP32 saat boot (atau pairing Bluetooth dengan PIN tersebut)."
            : "Masukkan PIN 6 digit yang tampil di layar ESP32 saat boot."
        var triedSavedPin = false

        for _ in 0..<3 {
            var pin: String? = nil
            if !triedSavedPin, let saved = EspPinKeychain.load() {
                pin = saved
                triedSavedPin = true
            } else {
                pin = await requestPinFromUser(message: message)
            }
            guard let candidate = pin else {
                throw NSError(domain: "JukenAuth", code: -22,
                              userInfo: [NSLocalizedDescriptionKey: "Tulis ECU dibatalkan (PIN tidak dimasukkan)"])
            }
            guard EspPinKeychain.isValid(candidate) else {
                message = "PIN harus 6 digit angka. Coba lagi."
                continue
            }

            // Jangan catat PIN ke log diagnostik
            appendTrace(dir: "TX", summary: "[\(activeChannel.rawValue)] @ESP:AUTH;******")
            sendCommand("@ESP:AUTH;\(candidate)", log: false)
            do {
                try await waitForToken("AUTH_OK", timeoutSec: 3.0)
                if EspPinKeychain.save(candidate) { hasSavedEspPin = true }
                espWriteAuth = .authorized
                return
            } catch let err as NSError where err.domain == "JukenAuth" {
                if err.code == -21 { throw err }   // terkunci, jangan coba lagi
                if candidate == EspPinKeychain.load() {
                    EspPinKeychain.delete()
                    hasSavedEspPin = false
                }
                message = "\(err.localizedDescription). Periksa PIN di layar ESP32 / perintah !pin."
            }
        }
        throw NSError(domain: "JukenAuth", code: -23,
                      userInfo: [NSLocalizedDescriptionKey: "Otorisasi PIN ESP32 gagal"])
    }

    private func transmitStagedBlockToEsp(
        tag: String,
        payload: Data,
        expectedCrc: UInt32,
        progressStart: Double,
        progressSpan: Double,
        willCommit: @MainActor () -> Void
    ) async throws {
        let crcHex = JukenBinaryCodec.hexCRC(expectedCrc)
        let partName = (tag == "B1") ? "pengaturan" : "tabel map"
        lastWriteDoneCrc = nil

        try await ensureEspWriteAuthorization()

        writeProgress = progressStart
        writeStatusText = "Menyiapkan pengiriman \(partName)..."
        sendCommand("@ESP:W_BEGIN;\(tag);\(payload.count);\(crcHex)")
        try await waitForToken("W_READY", timeoutSec: 3.5)

        // Pecah 144 byte per chunk (192 karakter Base64 -> baris ~212 byte, aman untuk BLE NUS maupun Wi-Fi)
        let chunkSize = 144
        let totalChunks = (payload.count + chunkSize - 1) / chunkSize
        var seq = 0
        var offset = 0

        while offset < payload.count {
            let end = min(payload.count, offset + chunkSize)
            let slice = payload.subdata(in: offset..<end)
            let b64 = slice.base64EncodedString()
            let nextSeq = seq + 1
            let expectsAck = (nextSeq % 4 == 0) || (end == payload.count)

            sendCommand("@ESP:W_CHUNK;\(seq);\(b64)", log: false)
            offset = end
            seq = nextSeq

            if expectsAck {
                try await waitForToken("W_ACK", timeoutSec: 4.5)
                let stageRatio = Double(offset) / Double(payload.count)
                writeProgress = progressStart + progressSpan * (0.40 * stageRatio)
                writeStatusText = "Mengirim \(partName) ke ESP32-S3 \(seq)/\(totalChunks)..."
            }
        }

        writeProgress = progressStart + progressSpan * 0.42
        writeStatusText = "Menulis \(partName) ke ECU..."
        // Mulai titik ini isi ECU bisa berubah walau balasannya tidak pernah sampai
        willCommit()
        sendCommand("@ESP:W_COMMIT;\(tag);\(crcHex)")
        try await waitForToken("W_DONE", timeoutSec: tag == "B1" ? 11.0 : 24.0)

        if let doneCrc = lastWriteDoneCrc, doneCrc != expectedCrc {
            throw NSError(
                domain: "JukenWrite",
                code: -12,
                userInfo: [NSLocalizedDescriptionKey: "CRC selesai (\(JukenBinaryCodec.hexCRC(doneCrc))) tidak sama dengan target (\(crcHex))"]
            )
        }
        writeProgress = progressStart + progressSpan
    }

    /// Menerapkan perubahan Shortcut Cockpit ke ECU Juken 5+ secara bedah byte presisi di atas Golden Backup.
    func applyShortcutChanges() async {
        guard isConnected else {
            showToast("Sambungkan iPhone ke ESP32-S3 terlebih dahulu")
            return
        }
        guard !isWritingEcu && !isGettingMap else { return }
        guard isSafeRpmForWrite else {
            showToast("Demi keamanan, lepas gas ke langsam (<2800 RPM) atau matikan mesin (kontak ON) sebelum tulis ECU")
            return
        }

        // Ambil Golden Backup otomatis pada pemakaian pertama bila belum tersimpan
        if goldenBackup == nil {
            let targetAfterBackup = shortcutState
            let ok = await captureGoldenBackupFromEcu()
            guard ok, goldenBackup != nil else { return }
            shortcutState = targetAfterBackup
        }
        guard let golden = goldenBackup else { return }
        guard await verifyActiveCoreMatchesBackup(golden) else { return }

        // Kunci pilihan saat ini agar perubahan UI di tengah proses tidak ikut tercatat
        let target = shortcutState

        isWritingEcu = true
        writeProgress = 0.02
        writeStatusText = "Memeriksa map di ECU..."
        stopKeepAlive()

        defer {
            isWritingEcu = false
            startKeepAlive()
            recomputeActiveChannel(triggerHandshakeIfNeeded: false)
        }

        do {
            // Bandingkan dengan isi ECU yang sebenarnya, bukan dengan catatan aplikasi
            let ecuCrc = try await readEcuCrcPair()
            adoptPendingTunedBase(ifEcuB2Crc: ecuCrc.b2)
            let record = ecuWriteRecord
            let baseB2 = record.tunedBaseB2 ?? golden.rawB2
            let clean = ShortcutActiveState()

            let prevB1 = JukenBinaryCodec.buildPatchedB1(from: golden.rawB1, state: appliedShortcutState)
            let nextB1 = JukenBinaryCodec.buildPatchedB1(from: golden.rawB1, state: target)
            let prevB2 = JukenBinaryCodec.buildPatchedB2(from: baseB2, state: appliedShortcutState)
            let nextB2 = JukenBinaryCodec.buildPatchedB2(from: baseB2, state: target)

            let needB1 = try EcuWriteRecord.needsWrite(
                ecuCrc: ecuCrc.b1, prevCrc: prevB1.crc, nextCrc: nextB1.crc,
                otherKnownCrcs: [golden.crcB1],
                allowUnknown: record.shortcutInterrupted
            )
            var knownB2: [UInt32] = [JukenBinaryCodec.buildPatchedB2(from: baseB2, state: clean).crc]
            if let tuned = record.tunedEcuB2Crc { knownB2.append(tuned) }
            let needB2 = try EcuWriteRecord.needsWrite(
                ecuCrc: ecuCrc.b2, prevCrc: prevB2.crc, nextCrc: nextB2.crc,
                otherKnownCrcs: knownB2,
                allowUnknown: record.shortcutInterrupted || record.pendingB2Crc != nil
            )

            let needsAnyWrite = needB1 || needB2
            if needsAnyWrite {
                autoTuneEngine.unconfirm()
                if autoTuneRecording {
                    autoTuneRecording = false
                    autoTuneEngine.recording = false
                }
                autoTuneRevision &+= 1
            }
            writeProgress = 0.03
            writeStatusText = "Menyiapkan perubahan..."

            let markInterrupted: @MainActor () -> Void = { [self] in
                updateEcuWriteRecord { $0.shortcutInterrupted = true }
            }
            if needB1 {
                try await transmitStagedBlockToEsp(
                    tag: "B1",
                    payload: nextB1.payload,
                    expectedCrc: nextB1.crc,
                    progressStart: 0.04,
                    progressSpan: needB2 ? 0.24 : 0.94,
                    willCommit: markInterrupted
                )
            }
            if needB1 || ecuCrc.b1 == nextB1.crc {
                _ = JukenBinaryCodec.decodeB1(nextB1.frame, into: &ecuMap)
            }
            if needB2 {
                try await transmitStagedBlockToEsp(
                    tag: "B2",
                    payload: nextB2.payload,
                    expectedCrc: nextB2.crc,
                    progressStart: needB1 ? 0.28 : 0.04,
                    progressSpan: needB1 ? 0.70 : 0.94,
                    willCommit: markInterrupted
                )
            }
            if needB2 || ecuCrc.b2 == nextB2.crc {
                _ = JukenBinaryCodec.decodeB2(nextB2.frame, into: &ecuMap)
            }

            updateEcuWriteRecord { $0.finishShortcutWrite(wroteB2: needB2) }
            ecuMapStats = MapSummaryStats.compute(from: ecuMap)
            // Ikat Auto Tune hanya bila ecuMap di aplikasi persis sama dengan isi ECU
            let ecuB1Now = needB1 ? nextB1.crc : ecuCrc.b1
            let ecuB2Now = needB2 ? nextB2.crc : ecuCrc.b2
            crcVerified = ecuMap.crcB1 == ecuB1Now && ecuMap.crcB2 == ecuB2Now
            if crcVerified {
                hasLoadedEcuMap = true
                ecuLoadedCore = golden.activeCore
                autoTuneEngine.bind(key: AutoTuneMapKey(core: golden.activeCore, b1Crc: ecuMap.crcB1, b2Crc: ecuMap.crcB2))
                autoTuneLastVerdict = autoTuneEngine.lastVerdict
            }
            autoTuneRevision &+= 1
            persistShortcutState(target)
            writeProgress = 1.0
            writeStatusText = "SHORTCUT AKTIF DAN TERVERIFIKASI"
            showToast(needsAnyWrite
                ? "Shortcut aktif di ECU dan sudah diverifikasi"
                : "Setelan Shortcut sudah aktif di ECU")
        } catch {
            sendCommand("@ESP:W_ABORT", log: false)
            writeStatusText = "Dibatalkan: \(error.localizedDescription)"
            showToast("Gagal menerapkan Shortcut: \(error.localizedDescription)")
        }
    }

    /// Mengembalikan 100% bit-per-bit Map Harian Asli (#B1# & #B2#) dari Golden Backup ke ECU dalam 1 klik.
    func restoreOriginalGoldenBackup() async {
        guard isConnected else {
            showToast("Sambungkan iPhone ke ESP32-S3 terlebih dahulu")
            return
        }
        guard !isWritingEcu && !isGettingMap else { return }
        guard let golden = goldenBackup else {
            showToast("Belum ada backup. Tekan AMBIL BACKUP MAP HARIAN dulu.")
            return
        }
        guard isSafeRpmForWrite else {
            showToast("Lepas gas ke langsam (<2800 RPM) atau matikan mesin (kontak ON) sebelum Restore")
            return
        }
        guard await verifyActiveCoreMatchesBackup(golden) else { return }

        let b1Payload = golden.rawB1.subdata(in: 4..<(4 + JukenBinaryCodec.b1PayloadSize))
        let b2Payload = golden.rawB2.subdata(in: 4..<(4 + JukenBinaryCodec.b2PayloadSize))

        isWritingEcu = true
        autoTuneEngine.unconfirm()
        if autoTuneRecording {
            autoTuneRecording = false
            autoTuneEngine.recording = false
        }
        autoTuneRevision &+= 1
        writeProgress = 0.04
        writeStatusText = "Memulihkan Map Harian Asli ke ECU..."
        stopKeepAlive()

        defer {
            isWritingEcu = false
            startKeepAlive()
            recomputeActiveChannel(triggerHandshakeIfNeeded: false)
        }

        let markInterrupted: @MainActor () -> Void = { [self] in
            updateEcuWriteRecord { $0.shortcutInterrupted = true }
        }

        do {
            try await transmitStagedBlockToEsp(
                tag: "B1",
                payload: b1Payload,
                expectedCrc: golden.crcB1,
                progressStart: 0.04,
                progressSpan: 0.24,
                willCommit: markInterrupted
            )
            _ = JukenBinaryCodec.decodeB1(golden.rawB1, into: &ecuMap)

            try await transmitStagedBlockToEsp(
                tag: "B2",
                payload: b2Payload,
                expectedCrc: golden.crcB2,
                progressStart: 0.28,
                progressSpan: 0.70,
                willCommit: markInterrupted
            )
            _ = JukenBinaryCodec.decodeB2(golden.rawB2, into: &ecuMap)

            ecuMapStats = MapSummaryStats.compute(from: ecuMap)
            crcVerified = true
            ecuLoadedCore = golden.activeCore
            autoTuneEngine.bind(key: AutoTuneMapKey(core: golden.activeCore, b1Crc: ecuMap.crcB1, b2Crc: ecuMap.crcB2))
            autoTuneLastVerdict = autoTuneEngine.lastVerdict
            autoTuneRevision &+= 1
            updateEcuWriteRecord { $0 = EcuWriteRecord(golden: golden) }
            let clean = ShortcutActiveState()
            shortcutState = clean
            persistShortcutState(clean)
            writeProgress = 1.0
            writeStatusText = "MAP HARIAN ASLI SUDAH PULIH"
            showToast("Map harian asli sudah pulih dan diverifikasi")
        } catch {
            sendCommand("@ESP:W_ABORT", log: false)
            writeStatusText = "Gagal Restore: \(error.localizedDescription)"
            showToast("Gagal memulihkan Map Asli: \(error.localizedDescription)")
        }
    }

    private func ensureDefaultMapPresets() {
        let seededKey = "juken5_presets_seeded_v3"
        guard !UserDefaults.standard.bool(forKey: seededKey) else { return }
        UserDefaults.standard.set(true, forKey: seededKey)

        saveMapToDisk(JukenPresets.vario125KzrOriginal(), fileName: "Vario125_KZR_59mm_Asli")
        saveMapToDisk(JukenPresets.vario125KzrRecommendedSafe(), fileName: "Vario125_KZR_59mm_UsulanSafe")

        // Hapus contoh log simulasi lama bila masih tersisa dari versi sebelumnya
        let oldDemoLog = logsDir.appendingPathComponent("demo_dyno_kzr59.j5log")
        if FileManager.default.fileExists(atPath: oldDemoLog.path) {
            try? FileManager.default.removeItem(at: oldDemoLog)
        }
    }

    func reloadSavedMapFiles() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: mapsDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        savedMapFiles = urls.filter { $0.pathExtension == "j5map" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func saveCurrentMap(fileName: String) {
        if activeSource == .fileData {
            flushPendingFileMapCrc()
        }
        saveMapToDisk(currentMap, fileName: fileName)
    }

    /// Versi < 3.4.4 mengisi file preset "UsulanSafe" dengan map Asli. Perbaiki hanya bila isinya memang masih map Asli.
    private func repairSeededSafePreset() {
        let doneKey = "juken5_presets_safe_repaired_v344"
        guard !UserDefaults.standard.bool(forKey: doneKey) else { return }
        UserDefaults.standard.set(true, forKey: doneKey)
        let name = "Vario125_KZR_59mm_UsulanSafe"
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let original = JukenPresets.vario125KzrOriginal()
        guard let data = try? Data(contentsOf: mapsDir.appendingPathComponent("\(name).j5map")),
              let saved = try? dec.decode(JukenMapData.self, from: data),
              saved.name == original.name,
              saved.baseMapMs == original.baseMapMs,
              saved.fuelCorrection == original.fuelCorrection,
              saved.ignitionTiming == original.ignitionTiming,
              saved.ignWarmUpDeg == original.ignWarmUpDeg,
              saved.fuelWarmUpMs == original.fuelWarmUpMs else { return }
        saveMapToDisk(JukenPresets.vario125KzrRecommendedSafe(), fileName: name)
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
        JukenBinaryCodec.repairLegacyB1Fields(&loaded)
        JukenBinaryCodec.refreshCRCs(&loaded)
        fileMap = loaded
        fileMapEcuB2Crc = nil
        autoTuneUndoFuelCorrection = nil
        fileMapCrcDirty = false
        fileMapStats = MapSummaryStats.compute(from: loaded)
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

    private static let logSaveFailedText = "Gagal menyimpan log. Cek memori iPhone, lalu ekspor CSV sebelum menutup aplikasi"

    /// Dibaca di latar belakang supaya aplikasi tidak menunggu semua isi log saat dibuka.
    private func loadSavedLogs() {
        let dir = logsDir
        Task { @MainActor [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { () -> [DataLogSession] in
                let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                let dec = JSONDecoder()
                dec.dateDecodingStrategy = .iso8601
                return urls.filter { $0.pathExtension == "j5log" }.compactMap { (url: URL) -> DataLogSession? in
                    guard let d = try? Data(contentsOf: url) else { return nil }
                    return try? dec.decode(DataLogSession.self, from: d)
                }
            }.value
            guard let self else { return }
            // Sesi yang disimpan selagi file dibaca sudah ada di daftar
            let known = Set(self.savedLogs.map { $0.id })
            self.savedLogs = (self.savedLogs + loaded.filter { !known.contains($0.id) })
                .sorted { $0.startedAt > $1.startedAt }
        }
    }

    /// false = file gagal ditulis; sesinya tetap ada di daftar sampai aplikasi ditutup supaya masih bisa diekspor.
    private func saveLogSession(_ session: DataLogSession) -> Bool {
        let url = logsDir.appendingPathComponent("\(session.id).j5log")
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        var written = false
        do {
            try enc.encode(session).write(to: url, options: .atomic)
            written = true
        } catch {}
        savedLogs = (savedLogs.filter { $0.id != session.id } + [session]).sorted { $0.startedAt > $1.startedAt }
        return written
    }

    func deleteLogSession(_ session: DataLogSession) {
        let url = logsDir.appendingPathComponent("\(session.id).j5log")
        try? FileManager.default.removeItem(at: url)
        savedLogs.removeAll { $0.id == session.id }
    }

    func exportLogCSVFile(_ session: DataLogSession) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(session.id).csv")
        try? session.csvText.data(using: .utf8)?.write(to: url, options: .atomic)
        return url
    }

    // MARK: - Monitor Serial (Hemat CPU: DateFormatter statis + throttle baris a603 4 Hz)

    private func appendTrace(dir: String, summary: String) {
        if dir == "RX" && summary.hasPrefix("a603;") {
            let nowTs = Date().timeIntervalSince1970
            if let first = serialTraces.first, first.dir == "RX" && first.summary.hasPrefix("a603;") {
                guard nowTs - lastA603TraceTime >= 0.25 else { return }
                lastA603TraceTime = nowTs
                serialTraces[0] = SerialTraceEntry(id: traceSeq, time: Self.nowTimeStr(), dir: dir, summary: summary)
                traceSeq += 1
                return
            }
            lastA603TraceTime = nowTs
        }
        serialTraces.insert(SerialTraceEntry(id: traceSeq, time: Self.nowTimeStr(), dir: dir, summary: summary), at: 0)
        traceSeq += 1
        if serialTraces.count > 80 {
            serialTraces.removeLast(serialTraces.count - 80)
        }
    }

    private static func nowTimeStr() -> String {
        traceTimeFormatter.string(from: Date())
    }

    // MARK: - Auto Tune AFR & Keamanan Tulis B2 (Porting Juken PC v0.4 / v0.5)

    private static let autoTuneSettingsKey = "juken5_autotune_settings_v1"
    private static let companionConfigKey = "juken5_companion_gif_config_v1"
    private static let tftRotKey = "juken5_tft_rot_v1"
    private static let tftBriKey = "juken5_tft_bri_v1"

    private func loadAutoTuneAndCompanionPrefs() {
        let dec = JSONDecoder()
        if let d = UserDefaults.standard.data(forKey: Self.autoTuneSettingsKey),
           let s = try? dec.decode(AutoTuneSettings.self, from: d) {
            autoTuneSettings = s
            autoTuneEngine.settings = s
        }
        if let d = UserDefaults.standard.data(forKey: Self.companionConfigKey),
           let cfg = try? dec.decode(CompanionGifConfig.self, from: d) {
            companionConfig = cfg
            lastCompanionPreviewGif = cfg.gifFile(for: .normal)
        }
        if UserDefaults.standard.object(forKey: Self.tftRotKey) != nil {
            tftRotation = UserDefaults.standard.integer(forKey: Self.tftRotKey) & 3
        }
        if UserDefaults.standard.object(forKey: Self.tftBriKey) != nil {
            tftBrightness = max(10, min(100, UserDefaults.standard.integer(forKey: Self.tftBriKey)))
        }
    }

    private func saveAutoTuneSettings() {
        if let d = try? JSONEncoder().encode(autoTuneSettings) {
            UserDefaults.standard.set(d, forKey: Self.autoTuneSettingsKey)
        }
    }

    private func saveCompanionConfig() {
        if let d = try? JSONEncoder().encode(companionConfig) {
            UserDefaults.standard.set(d, forKey: Self.companionConfigKey)
        }
    }

    func updateAutoTuneSettings(_ mutate: (inout AutoTuneSettings) -> Void) {
        mutate(&autoTuneSettings)
        autoTuneEngine.settings = autoTuneSettings
        saveAutoTuneSettings()
        autoTuneRevision &+= 1
    }

    func toggleAutoTuneRecording() {
        if autoTuneRecording {
            autoTuneRecording = false
            autoTuneEngine.recording = false
            autoTuneRevision &+= 1
            showToast("Rekam Auto Tune AFR dihentikan")
            return
        }
        guard isConnected else {
            showToast("Sambungkan iPhone ke ESP32-S3 terlebih dahulu")
            return
        }
        guard autoTuneEngine.isReady else {
            showToast("Jalankan GET MAP dulu agar Auto Tune terikat pada map ECU aktif")
            return
        }
        autoTuneRecording = true
        autoTuneEngine.recording = true
        autoTuneRevision &+= 1
        showToast("Auto Tune AFR mulai merekam di latar belakang")
    }

    func clearAutoTuneData() {
        autoTuneEngine.clear()
        autoTuneLastVerdict = nil
        autoTuneRevision &+= 1
        showToast("Data sampel Auto Tune dihapus")
    }

    private var autoTuneSnapshotCache: AutoTuneSnapshot? = nil
    private var autoTuneSnapshotTime: TimeInterval = 0

    /// Data tabel Auto Tune. Dihitung ulang hanya bila ada perubahan, dan paling sering sekali per detik saat merekam.
    func autoTuneSnapshot() -> AutoTuneSnapshot {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = autoTuneSnapshotCache, cached.b1Crc == ecuMap.crcB1, cached.b2Crc == ecuMap.crcB2 {
            if cached.revision == autoTuneRevision { return cached }
            if autoTuneRecording && cached.recording && now - autoTuneSnapshotTime < 1.0 { return cached }
        }
        let list = autoTuneEngine.matchesMap(b2Crc: ecuMap.crcB2) ? autoTuneEngine.suggestions(for: ecuMap) : []
        let fresh = AutoTuneSnapshot(
            id: (autoTuneSnapshotCache?.id ?? 0) &+ 1,
            revision: autoTuneRevision, recording: autoTuneRecording,
            b1Crc: ecuMap.crcB1, b2Crc: ecuMap.crcB2,
            engine: autoTuneEngine, afrTarget: ecuMap.afrTarget, suggestions: list
        )
        autoTuneSnapshotCache = fresh
        autoTuneSnapshotTime = now
        return fresh
    }

    func autoTuneExportCSV() -> String {
        autoTuneEngine.exportCSV(for: ecuMap)
    }

    /// FILE DATA hanya boleh dikirim bila berasal dari map ECU yang sedang terbaca, bukan preset atau file lain.
    private var fileMapDerivesFromEcu: Bool {
        hasLoadedEcuMap && fileMapEcuB2Crc == ecuMap.crcB2
    }

    var pendingAutoTuneFuelDiffCount: Int {
        guard fileMapDerivesFromEcu, ecuMap.rawB2?.count == JukenBinaryCodec.b2FrameSize else { return 0 }
        let mine = fileMap.fuelCorrection
        let ecu = ecuMap.fuelCorrection
        return mine == ecu ? 0 : zip(mine, ecu).reduce(0) { $0 + ($1.0 != $1.1 ? 1 : 0) }
    }

    /// Menerapkan saran Auto Tune hanya ke tabel Fuel Correction di FILE DATA (tidak mengirim otomatis ke ECU).
    @discardableResult
    func applyAutoTuneSuggestionsToFileData() -> Int {
        guard hasLoadedEcuMap, autoTuneEngine.matchesMap(b2Crc: ecuMap.crcB2) else {
            showToast("Map ECU tidak cocok dengan rekaman Auto Tune. Jalankan GET MAP ulang.")
            return 0
        }

        // Bila FILE DATA bukan turunan map ECU aktif, jadikan salinan ECU sebagai dasar
        if !fileMapDerivesFromEcu {
            var baseCopy = ecuMap
            baseCopy.name = "\(ecuMap.ecuModelName) (Auto Tune)"
            baseCopy.updatedAt = Date()
            fileMap = baseCopy
            fileMapEcuB2Crc = ecuMap.crcB2
        }

        // Snapshot diambil setelah dasar dipastikan, supaya URUNGKAN tidak mencampur koreksi dari map lain
        autoTuneUndoFuelCorrection = fileMap.fuelCorrection

        let changed = autoTuneEngine.apply(ecuMap: ecuMap, into: &fileMap)
        if changed == 0 {
            showToast("Semua sel sudah sesuai target atau sudah diterapkan sebelumnya")
            return 0
        }

        fileMapStats = MapSummaryStats.compute(from: fileMap)
        fileMapCrcDirty = false
        JukenBinaryCodec.refreshCRCs(&fileMap)
        activeSource = .fileData
        autoTuneRevision &+= 1
        showToast("Saran diterapkan ke \(changed) sel Fuel Correction di FILE DATA. Belum dikirim ke ECU.")
        return changed
    }

    func undoAutoTuneApply() {
        guard let prev = autoTuneUndoFuelCorrection, prev.count == JukenAxes.cellCount else { return }
        fileMap.fuelCorrection = prev
        fileMap.updatedAt = Date()
        fileMapStats = MapSummaryStats.compute(from: fileMap)
        fileMapCrcDirty = false
        JukenBinaryCodec.refreshCRCs(&fileMap)
        autoTuneUndoFuelCorrection = nil
        autoTuneRevision &+= 1
        showToast("Penerapan saran Auto Tune diurungkan")
    }

    /// Mengirim perubahan Fuel Correction (#B2#) hasil Auto Tune ke ECU dengan pemeriksaan keamanan penuh
    /// (Core aktif == Core GET MAP, RPM <= 2800, persetujuan mesin hidup, otorisasi PIN v5, verifikasi STM32 CRC-32).
    func writeAutoTuneFuelCorrectionToEcu(allowEngineRunning: Bool) async {
        guard isConnected else {
            showToast("Sambungkan iPhone ke ESP32-S3 terlebih dahulu")
            return
        }
        guard !isWritingEcu && !isGettingMap else { return }
        guard hasLoadedEcuMap, let rawB2 = ecuMap.rawB2, rawB2.count == JukenBinaryCodec.b2FrameSize else {
            showToast("Jalankan GET MAP dulu sebelum mengirim Fuel Correction ke ECU")
            return
        }
        guard fileMapDerivesFromEcu else {
            showToast("FILE DATA bukan salinan map ECU ini. Terapkan saran Auto Tune atau salin ECU ke FILE DATA dulu.")
            return
        }
        guard ecuLoadedCore == 1 || ecuLoadedCore == 2 else {
            showToast("Core saat GET MAP belum tercatat. Jalankan GET MAP ulang.")
            return
        }
        guard isSafeRpmForWrite else {
            showToast("RPM terlalu tinggi (> 2800). Turunkan ke langsam atau matikan mesin sebelum tulis ECU.")
            return
        }
        if live.rpm >= 300 && !allowEngineRunning {
            showToast("Mesin sedang hidup. Centang persetujuan mesin hidup pada konfirmasi sebelum mengirim.")
            return
        }

        guard let liveCore = await resolveActiveCore() else {
            showToast("Core aktif ECU belum terbaca. Tunggu data live tampil lalu coba lagi.")
            return
        }
        guard liveCore == ecuLoadedCore else {
            showToast("Core aktif ECU (\(liveCore)) berbeda dengan Core saat GET MAP (\(ecuLoadedCore)). Pengiriman ditolak.")
            return
        }

        let patched = JukenBinaryCodec.buildFuelCorrectionPatchedB2(
            from: rawB2,
            fuelCorrection: fileMap.fuelCorrection
        )
        guard patched.changedCells > 0 else {
            showToast("Tidak ada perubahan Fuel Correction yang perlu dikirim ke ECU")
            return
        }

        // Hitung dasar Shortcut baru agar koreksi ini tidak hilang saat Shortcut diubah nanti
        let tunedBase: (frame: Data, skippedCells: Int)?
        if let golden = goldenBackup, golden.activeCore == ecuLoadedCore {
            tunedBase = ecuWriteRecord.makeTunedBase(
                goldenB2: golden.rawB2,
                state: appliedShortcutState,
                previousEcuB2Crc: ecuMap.crcB2,
                writtenB2: patched.frame
            )
        } else {
            tunedBase = nil
        }
        let previousB2Crc = ecuMap.crcB2

        isWritingEcu = true
        autoTuneEngine.unconfirm()
        if autoTuneRecording {
            autoTuneRecording = false
            autoTuneEngine.recording = false
        }
        autoTuneRevision &+= 1
        writeProgress = 0.04
        writeStatusText = "Menyiapkan pengiriman \(patched.changedCells) sel Fuel Correction..."
        stopKeepAlive()

        defer {
            isWritingEcu = false
            startKeepAlive()
            recomputeActiveChannel(triggerHandshakeIfNeeded: false)
        }

        do {
            try await transmitStagedBlockToEsp(
                tag: "B2",
                payload: patched.payload,
                expectedCrc: patched.crc,
                progressStart: 0.05,
                progressSpan: 0.93,
                willCommit: { [self] in
                    guard let tunedBase else { return }
                    updateEcuWriteRecord {
                        $0.pendingTunedBaseB2 = tunedBase.frame
                        $0.pendingB2Crc = patched.crc
                    }
                }
            )
            adoptPendingTunedBase(ifEcuB2Crc: patched.crc)
            _ = JukenBinaryCodec.decodeB2(patched.frame, into: &ecuMap)
            if fileMapEcuB2Crc == previousB2Crc { fileMapEcuB2Crc = ecuMap.crcB2 }
            ecuMapStats = MapSummaryStats.compute(from: ecuMap)
            crcVerified = true
            autoTuneUndoFuelCorrection = nil
            // Ikat ke CRC B2 baru -> otomatis bersihkan sampel AFR map lama untuk putaran Auto Tune berikutnya
            autoTuneEngine.bind(key: AutoTuneMapKey(core: ecuLoadedCore, b1Crc: ecuMap.crcB1, b2Crc: ecuMap.crcB2))
            autoTuneLastVerdict = nil
            autoTuneRevision &+= 1

            writeProgress = 1.0
            writeStatusText = "FUEL CORRECTION B2 BERHASIL DITULIS"
            var doneMessage = "\(patched.changedCells) sel Fuel Correction berhasil ditulis ke Core \(ecuLoadedCore). Sampel AFR direset untuk putaran berikutnya."
            if let skipped = tunedBase?.skippedCells, skipped > 0 {
                doneMessage += " \(skipped) sel di area Shortcut hanya berlaku sampai Shortcut diubah."
            }
            showToast(doneMessage)
        } catch {
            sendCommand("@ESP:W_ABORT", log: false)
            writeStatusText = "Gagal Tulis B2: \(error.localizedDescription)"
            showToast("Gagal mengirim Fuel Correction: \(error.localizedDescription)")
        }
    }

    // MARK: - Kontrol Emoticon GIF Layar Bulat GC9A01 (Protokol @ESP:GIF_*)

    func setCompanionDisplayMode(_ mode: CompanionDisplayMode) {
        companionConfig.displayMode = mode
        saveCompanionConfig()
        if isConnected {
            sendCommand("@ESP:GIF_MODE;\(mode.rawValue)", log: true)
        }
        showToast("Mode layar bulat: \(mode.title)")
    }

    func setCompanionTint(_ tint: CompanionTintOption) {
        companionConfig.tint = tint
        saveCompanionConfig()
        if isConnected {
            sendCommand("@ESP:GIF_TINT;\(tint.rawValue)", log: true)
        }
        showToast("Warna tint GIF: \(tint.label)")
    }

    func setCompanionMapping(condition: CompanionConditionId, gifFile: String) {
        companionConfig.setGifFile(gifFile, for: condition)
        saveCompanionConfig()
        lastCompanionPreviewGif = gifFile
        lastCompanionPreviewLabel = condition.title
        if isConnected {
            sendCommand("@ESP:GIF_MAP;\(condition.rawValue);\(gifFile)", log: true)
        }
    }

    func triggerCompanionGif(_ gifFile: String, label: String, durationMs: Int = 2600) {
        lastCompanionPreviewGif = gifFile
        lastCompanionPreviewLabel = label
        if isConnected {
            sendCommand("@ESP:GIF_PLAY;\(gifFile);\(durationMs)", log: true)
            showToast("Kirim reaksi \(gifFile) ke layar bulat ESP32")
        } else {
            showToast("Preview \(gifFile) dipilih (sambungkan ESP32 untuk tampil di layar bulat)")
        }
    }

    func resetCompanionMappings() {
        companionConfig.mappings = CompanionGifConfig.defaultMappings
        saveCompanionConfig()
        lastCompanionPreviewGif = companionConfig.gifFile(for: .normal)
        lastCompanionPreviewLabel = CompanionConditionId.normal.title
        showToast("Pemetaan 10 kondisi GIF dikembalikan ke bawaan")
    }

    func probeCompanionFirmware() async {
        guard isConnected else {
            companionFirmwareStatus = .unknown
            return
        }
        sendCommand("@ESP:GIF_STATUS", log: false)
        do {
            try await waitForToken("GIF_STATUS", timeoutSec: 1.2)
        } catch {
            if case .supported = companionFirmwareStatus {
                return
            }
            companionFirmwareStatus = .unsupported
        }
    }

    func setEspDisplayRotation(_ rot: Int) {
        let clamped = rot & 3
        tftRotation = clamped
        UserDefaults.standard.set(clamped, forKey: Self.tftRotKey)
        if isConnected {
            sendCommand("@ESP:ROT;\(clamped)", log: true)
            showToast("Orientasi layar bulat -> \(clamped * 90)°")
        } else {
            showToast("Orientasi \(clamped * 90)° dipilih (sambungkan ESP32 untuk menerapkan)")
        }
    }

    func setEspDisplayBrightness(_ pct: Int, showFeedback: Bool = true) {
        let clamped = max(10, min(100, pct))
        tftBrightness = clamped
        UserDefaults.standard.set(clamped, forKey: Self.tftBriKey)
        if isConnected {
            sendCommand("@ESP:BRIGHT;\(clamped)", log: showFeedback)
            if showFeedback { showToast("Kecerahan layar bulat -> \(clamped)%") }
        } else if showFeedback {
            showToast("Kecerahan \(clamped)% dipilih (sambungkan ESP32 untuk menerapkan)")
        }
    }

    func syncCompanionConfigToEsp() async {
        guard isConnected else {
            showToast("Sambungkan ke ESP32-S3 dulu untuk sinkronisasi Emoticon GIF")
            return
        }
        guard !isSyncingCompanion else { return }
        isSyncingCompanion = true
        defer { isSyncingCompanion = false }

        sendCommand("@ESP:ROT;\(tftRotation)", log: true)
        try? await Task.sleep(nanoseconds: 35_000_000)
        sendCommand("@ESP:BRIGHT;\(tftBrightness)", log: true)
        try? await Task.sleep(nanoseconds: 35_000_000)
        sendCommand("@ESP:GIF_MODE;\(companionConfig.displayMode.rawValue)", log: true)
        try? await Task.sleep(nanoseconds: 35_000_000)
        sendCommand("@ESP:GIF_TINT;\(companionConfig.tint.rawValue)", log: true)
        try? await Task.sleep(nanoseconds: 35_000_000)

        for cond in CompanionConditionId.allCases {
            let file = companionConfig.gifFile(for: cond)
            sendCommand("@ESP:GIF_MAP;\(cond.rawValue);\(file)", log: false)
            try? await Task.sleep(nanoseconds: 35_000_000)
        }

        await probeCompanionFirmware()
        if case .supported = companionFirmwareStatus {
            showToast("Mode, tint, dan 10 aturan GIF berhasil disinkronkan ke ESP32-S3")
        } else {
            showToast("Perintah terkirim. Firmware ESP32 saat ini belum mendukung GIF, setelan aman tersimpan di iPhone.")
        }
    }
}
