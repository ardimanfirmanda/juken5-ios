import SwiftUI

// MARK: - 1. SHEET KONEKSI (BLUETOOTH BLE + WI-FI + SIMULASI)

struct ConnectionSheetView: View {
    @EnvironmentObject private var store: JukenStore
    @Environment(\.dismiss) private var dismiss
    @State private var wifiInput: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    currentStatusCard
                    if store.connectionMode != .simulator && store.isConnected {
                        espHardwareControlCard
                    }
                    wifiSectionCard
                    simulatorCard
                    bleOptionalCard
                }
                .padding(14)
            }
            .background(JukenTheme.bg.ignoresSafeArea())
            .navigationTitle("Koneksi ECU & ESP32")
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

    private var currentStatusCard: some View {
        JukenCard(padding: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("STATUS SAAT INI")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.textMuted)
                    Text("\(store.connectionMode.rawValue) · \(store.connectedDeviceName)")
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundColor(JukenTheme.textPrimary)
                    Text(store.connectionStage)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(store.isConnected ? JukenTheme.green : JukenTheme.amber)
                }
                Spacer()
                StatusPill(label: store.isConnected ? "AKTIF" : "IDLE", color: store.isConnected ? JukenTheme.green : JukenTheme.red)
            }
        }
    }

    private var espHardwareControlCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("STATUS HARDWARE ESP32 (Juken5Mode)", systemImage: "memorychip")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    Spacer()
                    StatusPill(
                        label: store.espStatus.ecuConnected ? "ECU LOCKED" : (store.espStatus.demoMode ? "DEMO OLED" : "SCAN UART"),
                        color: store.espStatus.ecuConnected ? JukenTheme.green : (store.espStatus.demoMode ? JukenTheme.cyan : JukenTheme.amber)
                    )
                }

                Text(
                    store.espStatus.ecuConnected
                    ? "Soket ECU terkunci pada \(store.espStatus.ecuBaud) bps · Memori bebas \(store.espStatus.freeKb) KB"
                    : "Baud aktif \(store.espStatus.ecuBaud) bps · Memori bebas \(store.espStatus.freeKb) KB"
                )
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(JukenTheme.textSecondary)

                HStack(spacing: 8) {
                    Button {
                        store.toggleEspDemoMode()
                    } label: {
                        Label(
                            store.espStatus.demoMode ? "MATIKAN DEMO ESP32" : "TES DEMO ESP32 (TANPA MOTOR)",
                            systemImage: store.espStatus.demoMode ? "pause.circle.fill" : "play.circle.fill"
                        )
                        .font(.system(size: 11, weight: .heavy))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(store.espStatus.demoMode ? JukenTheme.amber : JukenTheme.surfaceElevated)
                        .foregroundColor(store.espStatus.demoMode ? .black : JukenTheme.cyan)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.cyan.opacity(0.45), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .disabled(store.espStatus.ecuConnected || store.espStatus.recording)

                    Button {
                        store.refreshEspBlackbox()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .bold))
                            .padding(9)
                            .background(JukenTheme.surfaceElevated)
                            .foregroundColor(JukenTheme.textPrimary)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    private var wifiSectionCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Label("WI-FI ESP32 (MODE LOGGER — UTAMA)", systemImage: "wifi")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundColor(JukenTheme.green)

                Text("1. Pastikan OLED ESP32 di mode Logger (WiFi+OLED) — tahan BOOT 1,5 dtk jika masih di BT Bridge.\n2. Hubungkan Wi-Fi iPhone ke Juken5-Logger (sandi: aa112233), lalu ketuk tombol di bawah.")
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
                    Task {
                        await store.connectWiFi(urlText: wifiInput)
                        if store.isConnected { dismiss() }
                    }
                } label: {
                    Text("SAMBUNGKAN WI-FI ESP32")
                        .font(.system(size: 12, weight: .heavy))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(JukenTheme.green)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private var bleOptionalCard: some View {
        JukenCard(padding: 12) {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Hanya untuk firmware khusus BLE NUS (bukan mode Logger Wi-Fi murni).")
                            .font(.system(size: 10))
                            .foregroundColor(JukenTheme.textSecondary)
                        Spacer()
                        Text(store.bleStateText)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(JukenTheme.textMuted)
                    }

                    HStack(spacing: 8) {
                        Button {
                            store.connectBLEAuto()
                        } label: {
                            Text("AUTO-KONEK BLE")
                                .font(.system(size: 11, weight: .heavy))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(JukenTheme.surfaceElevated)
                                .foregroundColor(JukenTheme.cyan)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }

                        Button {
                            store.scanBLE(allDevices: true)
                        } label: {
                            Text("SCAN SEMUA")
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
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
                                    Text("Sinyal \(dev.rssi) dBm")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(JukenTheme.textSecondary)
                                }
                                Spacer()
                                Button("Sambungkan") {
                                    store.connectBLEDevice(dev)
                                    dismiss()
                                }
                                .font(.system(size: 11, weight: .heavy))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(JukenTheme.amber)
                                .foregroundColor(.black)
                                .clipShape(Capsule())
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                Label("BLUETOOTH BLE (OPSIONAL / CADANGAN)", systemImage: "dot.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(JukenTheme.textSecondary)
            }
            .tint(JukenTheme.textSecondary)
        }
    }

    private var simulatorCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Label("MODE SIMULASI ECU (TANPA MOTOR)", systemImage: "cpu")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundColor(JukenTheme.amber)
                Text("Uji semua menu Juken 5+, Live Tuning, dan Data Logger dengan map Vario 125 KZR 59mm secara offline.")
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textSecondary)
                Button {
                    store.connectSimulator()
                    dismiss()
                } label: {
                    Text("AKTIFKAN SIMULATOR")
                        .font(.system(size: 12, weight: .heavy))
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

                    if let csvUrl = store.exportMapCSVFile(store.currentMap) {
                        ShareLink(item: csvUrl) {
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
