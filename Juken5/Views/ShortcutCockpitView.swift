import SwiftUI

struct ShortcutCockpitView: View {
    @EnvironmentObject private var store: JukenStore
    var onSwitchToProTuning: () -> Void = {}

    @State private var navPath = NavigationPath()
    @State private var showConnectionSheet = false
    @State private var confirmRebackupAlert = false
    @State private var confirmRestoreAlert = false
    @State private var editSpec: NumericEditSpec? = nil

    private static let backupDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd MMM HH:mm"
        return df
    }()

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack(alignment: .bottom) {
                JukenTheme.bg.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 13) {
                        cockpitHeaderBar
                        if !store.isConnected {
                            quickConnectCard
                        }
                        liveTelemetryStrip
                        goldenBackupAndProgressCard
                        backfireCard
                        timingKudaCard
                        proTuningJumpCard
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, store.hasPendingShortcutChanges ? 104 : 28)
                }

                VStack(spacing: 8) {
                    if let toast = store.toastMessage {
                        toastBanner(toast)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if store.hasPendingShortcutChanges && !store.isWritingEcu && !store.isGettingMap {
                        pendingApplyFloatingBar
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.bottom, 8)
            }
            .animation(.easeInOut(duration: 0.2), value: store.toastMessage)
            .animation(.easeInOut(duration: 0.2), value: store.hasPendingShortcutChanges)
            .navigationBarHidden(true)
            .navigationDestination(for: JukenRoute.self) { route in
                if route == .liveMeter {
                    LiveMeterView()
                }
            }
            .sheet(isPresented: $showConnectionSheet) {
                ConnectionSheetView()
                    .environmentObject(store)
            }
            .sheet(item: $editSpec) { spec in
                ManualNumericSheet(spec: spec)
            }
            .alert("Perbarui Backup Asli ECU?", isPresented: $confirmRebackupAlert) {
                Button("Batal", role: .cancel) {}
                Button("Baca & Timpa Backup", role: .destructive) {
                    Task { await store.captureGoldenBackupFromEcu() }
                }
            } message: {
                Text("Pastikan map yang sedang berada di dalam ECU saat ini adalah Map Harian Normal (bukan sedang mode Backfire/Timing Kuda) sebelum memperbarui Backup Asli.")
            }
            .alert("Pulihkan Map Harian Asli?", isPresented: $confirmRestoreAlert) {
                Button("Batal", role: .cancel) {}
                Button("Pulihkan 100% Asli") {
                    Task { await store.restoreOriginalGoldenBackup() }
                }
            } message: {
                Text("Mode Backfire dan Timing Kuda akan dimatikan lalu blok #B1# + #B2# asli dari Backup ECU akan ditulis ulang beserta verifikasi CRC-32.")
            }
        }
    }

    // MARK: - 1. Header Alt Juken+ & Quick Connect

    private var cockpitHeaderBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Alt")
                        .font(.system(size: 21, weight: .black, design: .rounded))
                        .foregroundColor(JukenTheme.textPrimary)
                    Text("Juken+")
                        .font(.system(size: 21, weight: .black, design: .rounded))
                        .foregroundColor(JukenTheme.amber)
                    Text("v3.3.1")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(JukenTheme.green.opacity(0.18))
                        .foregroundColor(JukenTheme.green)
                        .clipShape(Capsule())
                }
                Text("\(store.ecuMap.ecuModelName) · CORE \(store.live.ecuCore) · \(safetyRpmShortLabel)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(store.isSafeRpmForWrite ? JukenTheme.textSecondary : JukenTheme.red)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                showConnectionSheet = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.isConnected ? JukenTheme.green : JukenTheme.red)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.isConnected ? store.activeChannel.rawValue : store.connectionMode.rawValue)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(JukenTheme.textPrimary)
                        Text(connBadgeSub)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(connBadgeColor)
                    }
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(JukenTheme.amber)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(JukenTheme.surfaceElevated)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(JukenTheme.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var safetyRpmShortLabel: String {
        store.isSafeRpmForWrite ? "AMAN TULIS" : "RPM TINGGI (>2800)"
    }

    private var connBadgeSub: String {
        guard store.isConnected else { return "TERPUTUS" }
        if store.espStatus.ecuConnected { return "ECU AKTIF" }
        if store.espStatus.demoMode { return "DEMO S3" }
        return "TUNGGU ECU"
    }

    private var connBadgeColor: Color {
        guard store.isConnected else { return JukenTheme.red }
        return (store.espStatus.ecuConnected || store.espStatus.demoMode) ? JukenTheme.green : JukenTheme.amber
    }

    private var quickConnectCard: some View {
        JukenCard(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("Mode Koneksi", selection: Binding(
                        get: { store.connectionMode },
                        set: { store.selectConnectionMode($0) }
                    )) {
                        ForEach(ConnectionMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    Button {
                        store.connectSelectedMode()
                    } label: {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundColor(JukenTheme.amber)
                            .padding(.leading, 4)
                    }
                }
                Text(store.connectionStage)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(JukenTheme.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - 2. Strip Telemetri Live (Ketuk -> Live Meter)

    private var liveTelemetryStrip: some View {
        Button {
            navPath.append(JukenRoute.liveMeter)
        } label: {
            JukenCard(padding: 10) {
                HStack(spacing: 0) {
                    liveCell("RPM", "\(store.live.rpm)", store.live.rpm > 2800 ? JukenTheme.red : JukenTheme.amber)
                    Divider().frame(height: 28).background(JukenTheme.border)
                    liveCell("TPS", "\(store.live.tps)%", JukenTheme.cyan)
                    Divider().frame(height: 28).background(JukenTheme.border)
                    liveCell(
                        "AFR",
                        store.live.afr > 0 ? JukenFormat.fixed1(store.live.afr) : "--",
                        store.live.afr > 0 ? JukenTheme.afrColor(store.live.afr) : JukenTheme.textMuted
                    )
                    Divider().frame(height: 28).background(JukenTheme.border)
                    liveCell(
                        "IGN",
                        store.isConnected ? "\(JukenFormat.fixed1(store.live.ignTiming))°" : "--",
                        JukenTheme.purple
                    )
                    Divider().frame(height: 28).background(JukenTheme.border)
                    liveCell(
                        "SUHU",
                        store.isConnected ? "\(Int(store.live.eot.rounded()))°C" : "--",
                        store.live.eot >= 100 ? JukenTheme.red : JukenTheme.green
                    )
                    Divider().frame(height: 28).background(JukenTheme.border)
                    liveCell(
                        "VOLT",
                        store.live.vBat > 0 ? "\(JukenFormat.fixed1(store.live.vBat))V" : "--",
                        (store.live.vBat > 5.0 && store.live.vBat < 12.1) ? JukenTheme.red : JukenTheme.green
                    )
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func liveCell(_ title: String, _ val: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(JukenTheme.textMuted)
            Text(val)
                .font(.system(size: 13, weight: .heavy, design: .monospaced))
                .foregroundColor(color)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 3. Golden Backup & 1-Click Normal Restore Deck

    private var goldenBackupAndProgressCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("BACKUP ASLI ECU & PENGAMAN", systemImage: "checkmark.shield.fill")
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .foregroundColor(store.goldenBackup != nil ? JukenTheme.green : JukenTheme.amber)
                    Spacer()
                    StatusPill(
                        label: store.goldenBackup != nil ? "BACKUP TERKUNCI" : "BELUM BACKUP",
                        color: store.goldenBackup != nil ? JukenTheme.green : JukenTheme.amber
                    )
                }

                if let bak = store.goldenBackup {
                    Text("\(bak.ecuModelName) · Core \(bak.activeCore) · Limiter \(bak.origLimiterRpm) RPM · Idle \(bak.origIdleRpm) RPM")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(JukenTheme.textPrimary)
                        .lineLimit(1)

                    Text("CRC B1 \(JukenBinaryCodec.hexCRC(bak.crcB1)) · B2 \(JukenBinaryCodec.hexCRC(bak.crcB2)) · Disimpan \(Self.backupDateFormatter.string(from: bak.capturedAt))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(JukenTheme.textSecondary)
                        .lineLimit(1)
                } else {
                    Text("Sebelum menyalakan efek Backfire atau Timing Kuda, baca & kunci dulu Map Harian Asli dari ECU. Semua efek di bawah hanya memodifikasi salinan di atas Backup Asli ini.")
                        .font(.system(size: 11))
                        .foregroundColor(JukenTheme.textSecondary)
                }

                if store.isGettingMap {
                    VStack(alignment: .leading, spacing: 5) {
                        ProgressView(value: store.getMapProgress)
                            .tint(JukenTheme.cyan)
                        Text(store.getMapStatusText)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.cyan)
                    }
                }

                if store.isWritingEcu {
                    VStack(alignment: .leading, spacing: 5) {
                        ProgressView(value: store.writeProgress)
                            .tint(JukenTheme.amber)
                        HStack {
                            Text(store.writeStatusText)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(JukenTheme.amber)
                                .lineLimit(1)
                            Spacer()
                            Text("\(Int((store.writeProgress * 100).rounded()))%")
                                .font(.system(size: 11, weight: .black, design: .monospaced))
                                .foregroundColor(JukenTheme.green)
                        }
                    }
                }

                HStack(spacing: 8) {
                    if store.goldenBackup != nil {
                        Button {
                            confirmRestoreAlert = true
                        } label: {
                            Label("KEMBALIKAN MAP ASLI (1-KLIK)", systemImage: "arrow.counterclockwise.circle.fill")
                                .font(.system(size: 12, weight: .black))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(store.appliedShortcutState.hasAnyActiveModification ? JukenTheme.green : JukenTheme.surfaceElevated)
                                .foregroundColor(store.appliedShortcutState.hasAnyActiveModification ? .black : JukenTheme.textPrimary)
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.green.opacity(0.5), lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .disabled(store.isWritingEcu || store.isGettingMap)

                        Button {
                            if store.appliedShortcutState.hasAnyActiveModification {
                                confirmRebackupAlert = true
                            } else {
                                Task { await store.captureGoldenBackupFromEcu() }
                            }
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 14, weight: .bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(JukenTheme.surfaceElevated)
                                .foregroundColor(JukenTheme.cyan)
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.border, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .disabled(store.isWritingEcu || store.isGettingMap)
                    } else {
                        Button {
                            Task { await store.captureGoldenBackupFromEcu() }
                        } label: {
                            Label("BACA & KUNCI BACKUP ASLI ECU", systemImage: "lock.doc.fill")
                                .font(.system(size: 12, weight: .black))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(JukenTheme.amber)
                                .foregroundColor(.black)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .disabled(store.isWritingEcu || store.isGettingMap)
                    }
                }
            }
        }
    }

    // MARK: - 4. Card 1: Backfire / Pop & Bang

    private var backfireCard: some View {
        let active = store.shortcutState.backfire != .off
        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 8) {
                        iconBadge("flame.fill", color: active ? JukenTheme.red : JukenTheme.textSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("BACKFIRE · POP & BANG")
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(JukenTheme.textPrimary)
                            Text("Letupan knalpot saat tutup gas (TPS 0–2%)")
                                .font(.system(size: 10))
                                .foregroundColor(JukenTheme.textSecondary)
                        }
                    }
                    Spacer()
                    StatusPill(
                        label: store.appliedShortcutState.backfire.rawValue,
                        color: store.appliedShortcutState.backfire == .off ? JukenTheme.textMuted : JukenTheme.red
                    )
                }

                HStack(spacing: 6) {
                    ForEach(BackfireLevel.allCases) { lvl in
                        let selected = store.shortcutState.backfire == lvl
                        let accent: Color = (lvl == .off) ? JukenTheme.textSecondary : (lvl == .brutal ? JukenTheme.red : JukenTheme.amber)
                        Button {
                            store.shortcutState.backfire = lvl
                        } label: {
                            Text(lvl.rawValue)
                                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(selected ? accent.opacity(0.24) : JukenTheme.surfaceElevated)
                                .foregroundColor(selected ? (lvl == .off ? JukenTheme.textPrimary : accent) : JukenTheme.textSecondary)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(selected ? accent : JukenTheme.border, lineWidth: selected ? 1.4 : 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text(store.shortcutState.backfire.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(active ? JukenTheme.amber : JukenTheme.textSecondary)

                if active {
                    HStack(spacing: 8) {
                        Text("RENTANG AKTIF:")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.textMuted)
                        EditableValuePill(
                            text: "\(store.shortcutState.backfireMinRpm) RPM",
                            isEditable: true,
                            fontSize: 12,
                            accent: JukenTheme.cyan
                        ) {
                            editSpec = NumericEditSpec(
                                title: "MULAI RPM BACKFIRE",
                                subtitle: "Batas bawah RPM saat tutup gas memicu letupan",
                                unit: "RPM",
                                initialValue: Double(store.shortcutState.backfireMinRpm),
                                minValue: 3500,
                                maxValue: 8000,
                                decimals: 0
                            ) { val in
                                let v = Int(val.rounded())
                                store.shortcutState.backfireMinRpm = v
                                if store.shortcutState.backfireMaxRpm < v + 1000 {
                                    store.shortcutState.backfireMaxRpm = min(12000, v + 1500)
                                }
                            }
                        }
                        Text("s/d")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(JukenTheme.textMuted)
                        EditableValuePill(
                            text: "\(store.shortcutState.backfireMaxRpm) RPM",
                            isEditable: true,
                            fontSize: 12,
                            accent: JukenTheme.amber
                        ) {
                            editSpec = NumericEditSpec(
                                title: "BATAS ATAS RPM BACKFIRE",
                                subtitle: "Batas atas RPM lepas gas untuk letupan knalpot",
                                unit: "RPM",
                                initialValue: Double(store.shortcutState.backfireMaxRpm),
                                minValue: Double(max(4500, store.shortcutState.backfireMinRpm + 500)),
                                maxValue: 12000,
                                decimals: 0
                            ) { val in
                                store.shortcutState.backfireMaxRpm = Int(val.rounded())
                            }
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    // MARK: - 5. Card 2: Timing Kuda / Rumble Idle

    private var timingKudaCard: some View {
        let active = store.shortcutState.timingKuda != .off
        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 8) {
                        iconBadge("waveform.path.ecg", color: active ? JukenTheme.amber : JukenTheme.textSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("TIMING KUDA · RUMBLE IDLE")
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(JukenTheme.textPrimary)
                            Text("Ayunan langsam balap TPS 0–2% · Tarikan atas tetap mulus")
                                .font(.system(size: 10))
                                .foregroundColor(JukenTheme.textSecondary)
                        }
                    }
                    Spacer()
                    StatusPill(
                        label: store.appliedShortcutState.timingKuda.rawValue,
                        color: store.appliedShortcutState.timingKuda == .off ? JukenTheme.textMuted : JukenTheme.amber
                    )
                }

                HStack(spacing: 6) {
                    ForEach(TimingKudaLevel.allCases) { lvl in
                        let selected = store.shortcutState.timingKuda == lvl
                        let accent: Color = (lvl == .off) ? JukenTheme.textSecondary : (lvl == .extreme ? JukenTheme.red : JukenTheme.amber)
                        Button {
                            store.shortcutState.timingKuda = lvl
                        } label: {
                            Text(lvl.rawValue)
                                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(selected ? accent.opacity(0.24) : JukenTheme.surfaceElevated)
                                .foregroundColor(selected ? (lvl == .off ? JukenTheme.textPrimary : accent) : JukenTheme.textSecondary)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(selected ? accent : JukenTheme.border, lineWidth: selected ? 1.4 : 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text(store.shortcutState.timingKuda.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(active ? JukenTheme.amber : JukenTheme.textSecondary)
            }
        }
    }

    // MARK: - 6. Link ke Halaman Pro Tuning & Data Logger Lengkap

    private var proTuningJumpCard: some View {
        Button {
            onSwitchToProTuning()
        } label: {
            JukenCard(padding: 12) {
                HStack(spacing: 12) {
                    iconBadge("slider.horizontal.3", color: JukenTheme.amber)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BUKA PRO TUNING · TABEL 21×61 · DATA LOGGER SD")
                            .font(.system(size: 12, weight: .black))
                            .foregroundColor(JukenTheme.textPrimary)
                        Text("Akses Base Map, Fuel Correction, Ignition 2D, Limiter, Warm-Up, MicroSD CSV & Diagnostic")
                            .font(.system(size: 10))
                            .foregroundColor(JukenTheme.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(JukenTheme.amber)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 7. Floating Apply Bar & Helpers

    private var pendingApplyFloatingBar: some View {
        HStack(spacing: 8) {
            Button {
                store.shortcutState = store.appliedShortcutState
            } label: {
                Text("BATAL")
                    .font(.system(size: 12, weight: .heavy))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 12)
                    .background(JukenTheme.surfaceElevated)
                    .foregroundColor(JukenTheme.textSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
            }

            Button {
                Task { await store.applyShortcutChanges() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 13, weight: .black))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("TERAPKAN KE ECU SEKARANG")
                            .font(.system(size: 12, weight: .black))
                        Text("Tulis Aman PSRAM #B1#+#B2# + Cek CRC-32 (~3 dtk)")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .opacity(0.85)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity)
                .background(store.isSafeRpmForWrite ? JukenTheme.amber : JukenTheme.red)
                .foregroundColor(.black)
                .clipShape(RoundedRectangle(cornerRadius: 11))
            }
        }
        .padding(10)
        .background(Color(red: 0.05, green: 0.07, blue: 0.11).opacity(0.96))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(JukenTheme.amber.opacity(0.65), lineWidth: 1.2))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: Color.black.opacity(0.5), radius: 10, y: 4)
        .padding(.horizontal, 12)
    }

    private func iconBadge(_ sysName: String, color: Color) -> some View {
        Image(systemName: sysName)
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(color)
            .frame(width: 34, height: 34)
            .background(color.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private func toastBanner(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.90))
            .overlay(Capsule().stroke(JukenTheme.amber.opacity(0.6), lineWidth: 1))
            .clipShape(Capsule())
            .padding(.horizontal, 16)
    }
}
