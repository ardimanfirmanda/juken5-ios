import SwiftUI

// MARK: - 1. SHEET KONEKSI (3 MODE MURNI TANPA SIMULASI: WI-FI ONLY, BT ONLY, KEDUANYA)

struct ConnectionSheetView: View {
    @EnvironmentObject private var store: JukenStore
    @Environment(\.dismiss) private var dismiss
    @State private var wifiInput: String = ""
    @State private var pinEntry: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    modeSelectorCard
                    channelStatusCard
                    if store.connectionMode.usesWiFi {
                        wifiSectionCard
                    }
                    if store.connectionMode.usesBT {
                        bleSectionCard
                    }
                    if store.isConnected {
                        espHardwareControlCard
                    }
                    espWriteSecurityCard
                }
                .padding(14)
            }
            .background(JukenTheme.bg.ignoresSafeArea())
            .navigationTitle("Mode Koneksi ESP32")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .onAppear {
                wifiInput = store.wifiUrl
            }
        }
        .preferredColorScheme(.dark)
    }

    private var modeSelectorCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("PILIH MODE KONEKSI iPHONE")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    Spacer()
                    StatusPill(
                        label: store.isConnected ? "\(store.activeChannel.rawValue) AKTIF" : "TERPUTUS",
                        color: store.isConnected ? JukenTheme.green : JukenTheme.red
                    )
                }

                Picker("Mode Koneksi", selection: Binding(
                    get: { store.connectionMode },
                    set: { store.selectConnectionMode($0) }
                )) {
                    ForEach(ConnectionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(store.connectionMode.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textSecondary)

                HStack(spacing: 8) {
                    Button {
                        store.connectSelectedMode(urlText: wifiInput)
                    } label: {
                        Label(
                            "SAMBUNGKAN (\(store.connectionMode.rawValue.uppercased()))",
                            systemImage: "bolt.horizontal.circle.fill"
                        )
                        .font(.system(size: 12, weight: .heavy))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(JukenTheme.green)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    if store.isConnected {
                        Button {
                            store.disconnectAll()
                        } label: {
                            Text("PUTUS")
                                .font(.system(size: 11, weight: .heavy))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(JukenTheme.red.opacity(0.22))
                                .foregroundColor(JukenTheme.red)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.red.opacity(0.5), lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }

    private var channelStatusCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("STATUS KANAL LANGSUNG")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(JukenTheme.textMuted)

                HStack(spacing: 10) {
                    channelBadge(
                        title: "WI-FI ESP32",
                        icon: "wifi",
                        enabled: store.connectionMode.usesWiFi,
                        connected: store.isWifiConnected,
                        isPrimary: store.activeChannel == .wifi,
                        detail: store.wifiStageText
                    )
                    channelBadge(
                        title: "BLUETOOTH BLE",
                        icon: "dot.radiowaves.left.and.right",
                        enabled: store.connectionMode.usesBT,
                        connected: store.isBleConnected,
                        isPrimary: store.activeChannel == .ble,
                        detail: store.bleStageText
                    )
                }
            }
        }
    }

    private func channelBadge(title: String, icon: String, enabled: Bool, connected: Bool, isPrimary: Bool, detail: String) -> some View {
        let accent: Color = !enabled ? JukenTheme.textMuted : (connected ? (isPrimary ? JukenTheme.green : JukenTheme.cyan) : JukenTheme.amber)
        let statusLbl: String = !enabled ? "NONAKTIF" : (connected ? (isPrimary ? "UTAMA" : "SIAGA") : "MENUNGGU")

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(accent)
                Text(title)
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundColor(JukenTheme.textPrimary)
                Spacer(minLength: 0)
            }
            Text(statusLbl)
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .foregroundColor(accent)
            Text(detail)
                .font(.system(size: 10))
                .foregroundColor(JukenTheme.textSecondary)
                .lineLimit(2)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JukenTheme.surfaceElevated)
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(accent.opacity(enabled ? 0.45 : 0.18), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private var wifiSectionCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("KONFIGURASI WI-FI ESP32", systemImage: "wifi")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundColor(JukenTheme.green)
                    Spacer()
                    StatusPill(
                        label: store.isWifiConnected ? "TERHUBUNG" : "SIAP",
                        color: store.isWifiConnected ? JukenTheme.green : JukenTheme.amber
                    )
                }

                Text("1. Hubungkan Wi-Fi iPhone ke Juken5-Logger. Firmware v5: sandi unik per unit tampil di layar bulat ESP32 saat boot (firmware v4: aa112233).\n2. Data Seluler 4G/5G tetap boleh menyala — aplikasi v3 otomatis mengikat jalur Wi-Fi lokal.")
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textSecondary)

                TextField("ws://192.168.4.1/ws", text: $wifiInput)
                    .font(.system(size: 13, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .padding(9)
                    .background(JukenTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Button {
                    store.connectWiFiNow(urlText: wifiInput)
                } label: {
                    Text(store.isWifiConnected ? "SAMBUNG ULANG WI-FI" : "KONEK WI-FI SEKARANG")
                        .font(.system(size: 12, weight: .heavy))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(JukenTheme.surfaceElevated)
                        .foregroundColor(JukenTheme.green)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.green.opacity(0.45), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private var bleSectionCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("BLUETOOTH BLE ESP32 (Juken5-iOS)", systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundColor(JukenTheme.cyan)
                    Spacer()
                    Text(store.bleStateText)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(store.isBleConnected ? JukenTheme.green : JukenTheme.textMuted)
                }

                Text("Terhubung langsung ke BLE ESP32 (Juken5-iOS) tanpa memutus Wi-Fi rumah atau internet iPhone. (Catatan: Juken5-BT HC-05 khusus untuk PC Windows / Android).")
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textSecondary)

                HStack(spacing: 8) {
                    Button {
                        store.scanBLE(allDevices: false)
                    } label: {
                        Text(store.isBleConnected ? "PINDAI ULANG JUKEN" : "AUTO-KONEK Juken5-iOS")
                            .font(.system(size: 11, weight: .heavy))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(JukenTheme.cyan)
                            .foregroundColor(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    Button {
                        store.scanBLE(allDevices: true)
                    } label: {
                        Text("SCAN SEMUA")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(JukenTheme.surfaceElevated)
                            .foregroundColor(JukenTheme.textPrimary)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }

                if !store.discoveredBLE.isEmpty {
                    Divider().background(JukenTheme.border)
                    ForEach(store.discoveredBLE) { dev in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dev.name)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(JukenTheme.textPrimary)
                                Text("Sinyal \(dev.rssi) dBm\(dev.hasNusService ? " · Layanan NUS" : "")")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(JukenTheme.textSecondary)
                            }
                            Spacer()
                            Button("Sambungkan") {
                                store.connectBLEDevice(dev)
                            }
                            .font(.system(size: 11, weight: .heavy))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(JukenTheme.amber)
                            .foregroundColor(.black)
                            .clipShape(Capsule())
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }

    private var espHardwareControlCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("HARDWARE ESP32 & MICRO SD", systemImage: "memorychip")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    Spacer()
                    StatusPill(
                        label: store.espStatus.ecuConnected ? "ECU 57600 AKTIF" : "MENUNGGU ECU",
                        color: store.espStatus.ecuConnected ? JukenTheme.green : JukenTheme.amber
                    )
                }

                Text(
                    String(
                        format: "UART ECU %d bps · MicroSD Sisa %.1f MB · Radio ESP32: %@",
                        store.espStatus.ecuBaud,
                        Double(store.espStatus.freeKb) / 1024.0,
                        store.espStatus.radioMode
                    )
                )
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(JukenTheme.textSecondary)

                HStack(spacing: 6) {
                    espRadioButton("ESP: WIFI+BT", code: "BOTH")
                    espRadioButton("ESP: WIFI", code: "WIFI")
                    espRadioButton("ESP: BT", code: "BT")
                    Button {
                        store.refreshEspBlackbox()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .bold))
                            .padding(8)
                            .background(JukenTheme.surfaceElevated)
                            .foregroundColor(JukenTheme.textPrimary)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
        }
    }

    private var espAuthColor: Color {
        switch store.espWriteAuth {
        case .authorized, .legacyFirmware: return JukenTheme.green
        case .locked: return JukenTheme.red
        case .required: return JukenTheme.amber
        case .unknown: return JukenTheme.textMuted
        }
    }

    private var espWriteSecurityCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("PIN TULIS ECU (FIRMWARE v5)", systemImage: "lock.shield")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    Spacer()
                    StatusPill(label: store.espWriteAuth.label, color: espAuthColor)
                }

                Text("PIN 6 digit tampil di layar bulat ESP32 saat boot (USB: !pin). Lewat Bluetooth, PIN yang sama dipakai untuk pairing iOS. PIN disimpan aman di Keychain iPhone dan otomatis dikirim saat tulis ECU.")
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textSecondary)

                HStack(spacing: 8) {
                    SecureField(store.hasSavedEspPin ? "PIN tersimpan ••••••" : "Masukkan PIN 6 digit", text: $pinEntry)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .font(.system(size: 13, design: .monospaced))
                        .padding(9)
                        .background(JukenTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    Button {
                        if store.saveEspPin(pinEntry) { pinEntry = "" }
                    } label: {
                        Text("SIMPAN")
                            .font(.system(size: 11, weight: .heavy))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(JukenTheme.amber)
                            .foregroundColor(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }

                if store.hasSavedEspPin {
                    Button {
                        store.forgetEspPin()
                    } label: {
                        Text("LUPAKAN PIN TERSIMPAN")
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(JukenTheme.red.opacity(0.18))
                            .foregroundColor(JukenTheme.red)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
        }
    }

    private func espRadioButton(_ label: String, code: String) -> some View {
        let active = store.espStatus.radioMode == code
        return Button {
            store.setEspHardwareRadioMode(code)
        } label: {
            Text(label)
                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(active ? JukenTheme.amber : JukenTheme.surfaceElevated)
                .foregroundColor(active ? .black : JukenTheme.textSecondary)
                .clipShape(RoundedRectangle(cornerRadius: 7))
        }
    }
}

// MARK: - 2. FILE DATA MANAGER & PRESET KZR 59mm

struct FileDataManagerView: View {
    @EnvironmentObject private var store: JukenStore
    @State private var newFileName: String = ""
    @State private var showSavePrompt = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                activeFileCard
                presetsCard
                savedFilesListCard
            }
            .padding(14)
        }
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("FILE DATA")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Simpan Map ke iPhone", isPresented: $showSavePrompt) {
            TextField("Nama file map", text: $newFileName)
            Button("Batal", role: .cancel) {}
            Button("Simpan") {
                store.saveMapToDisk(store.currentMap, fileName: newFileName)
                store.showToast("Map berhasil disimpan di iPhone")
            }
        } message: {
            Text("Menyimpan seluruh 5 tabel 2D + kurva suhu + kalibrasi dari sumber \(store.activeSource.rawValue).")
        }
    }

    private var activeFileCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("MAP AKTIF (\(store.activeSource.rawValue))")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    Spacer()
                    Text("CRC \(JukenBinaryCodec.hexCRC(store.currentMap.crcB2))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(JukenTheme.green)
                }
                Text(store.currentMap.name)
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundColor(JukenTheme.textPrimary)
                if !store.currentMap.notes.isEmpty {
                    Text(store.currentMap.notes)
                        .font(.system(size: 11))
                        .foregroundColor(JukenTheme.textSecondary)
                }

                HStack(spacing: 8) {
                    Button {
                        newFileName = store.currentMap.name
                        showSavePrompt = true
                    } label: {
                        Label("SIMPAN MAP", systemImage: "square.and.arrow.down.fill")
                            .font(.system(size: 11, weight: .heavy))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(JukenTheme.green)
                            .foregroundColor(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    ShareLink(
                        item: LazyCSVExport.forMap(store.currentMap),
                        preview: SharePreview("\(store.currentMap.name).csv")
                    ) {
                        Label("EKSPOR EXCEL CSV", systemImage: "tablecells.badge.ellipsis")
                            .font(.system(size: 11, weight: .heavy))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(JukenTheme.amber)
                            .foregroundColor(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    private var presetsCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("PRESET BAWAAN VARIO 125 KZR BORE-UP 59mm")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(JukenTheme.cyan)

                presetRow(
                    title: "Vario 125 KZR 59mm (Map Asli Excel)",
                    sub: "Data asli dari mapping.xlsx kamu (12:1 · Noken TS1 · TB 30 · CB150 8H)",
                    buttonColor: JukenTheme.cyan
                ) {
                    store.loadPresetOriginal()
                }

                Divider().background(JukenTheme.border)

                presetRow(
                    title: "Vario 125 KZR 59mm (Usulan Analisa Safe)",
                    sub: "Ignition Warm-Up aman (4→0° mulai 60°C), pengapian TPS 20–40% anti-ngelitik, & koreksi RPM atas halus",
                    buttonColor: JukenTheme.green
                ) {
                    store.loadPresetRecommendedSafe()
                }
            }
        }
    }

    private func presetRow(title: String, sub: String, buttonColor: Color, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(JukenTheme.textPrimary)
                Text(sub)
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textSecondary)
            }
            Spacer()
            Button("MUAT", action: action)
                .font(.system(size: 11, weight: .heavy))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(buttonColor)
                .foregroundColor(.black)
                .clipShape(Capsule())
        }
    }

    private var savedFilesListCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("DAFTAR FILE MAP TERSIMPAN DI iPHONE (.j5map)")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(JukenTheme.amber)

                if store.savedMapFiles.isEmpty {
                    Text("Belum ada file tersimpan.")
                        .font(.system(size: 12))
                        .foregroundColor(JukenTheme.textMuted)
                } else {
                    ForEach(store.savedMapFiles, id: \.path) { url in
                        HStack {
                            Image(systemName: "doc.text.fill")
                                .foregroundColor(JukenTheme.amber)
                            Text(url.deletingPathExtension().lastPathComponent)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(JukenTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Button("BUKA") {
                                store.openMapFile(url)
                            }
                            .font(.system(size: 11, weight: .heavy))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(JukenTheme.surfaceElevated)
                            .foregroundColor(JukenTheme.green)
                            .clipShape(Capsule())

                            ShareLink(item: url) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 13))
                                    .foregroundColor(JukenTheme.cyan)
                                    .padding(.horizontal, 4)
                            }

                            Button {
                                store.deleteMapFile(url)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13))
                                    .foregroundColor(JukenTheme.red)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }
}
