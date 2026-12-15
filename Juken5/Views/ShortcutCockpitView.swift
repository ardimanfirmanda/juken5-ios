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
                        quickLimiterCard
                        dualMapCard
                        quickIdleCard
                        quickFanCoolingCard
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
                Text("Seluruh shortcut (Backfire, Timing Kuda, Limiter, Dual Map, Idle, Kipas) akan dimatikan dan blok #B1# + #B2# asli dari Backup ECU akan ditulis ulang beserta verifikasi CRC-32.")
            }
        }
    }

    // MARK: - 1. Header & Quick Connect

    private var cockpitHeaderBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("SHORTCUT")
                        .font(.system(size: 20, weight: .black, design: .rounded))
                        .foregroundColor(JukenTheme.textPrimary)
                    Text("RACE")
                        .font(.system(size: 18, weight: .black, design: .rounded))
                        .foregroundColor(JukenTheme.amber)
                    Text("v3.3")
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
                    Text("\(bak.ecuModelName) · Core \(bak.activeCore) · Limiter Asli \(bak.origLimiterRpm) RPM · Idle \(bak.origIdleRpm) RPM")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(JukenTheme.textPrimary)
                        .lineLimit(1)

                    Text("CRC B1 \(JukenBinaryCodec.hexCRC(bak.crcB1)) · B2 \(JukenBinaryCodec.hexCRC(bak.crcB2)) · Disimpan \(Self.backupDateFormatter.string(from: bak.capturedAt))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(JukenTheme.textSecondary)
                        .lineLimit(1)
                } else {
                    Text("Sebelum mengubah karakter mesin, baca & kunci dulu Map Harian Asli dari ECU. Semua efek di bawah hanya memodifikasi salinan di atas Backup Asli ini.")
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
                            Text("Letupan knalpot saat tutup gas (Blok B2 + Decel B1)")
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
                                .padding(.vertical, 8)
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
                                .padding(.vertical, 8)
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

    // MARK: - 6. Card 3: Quick RPM Limiter & Pit Limiter (<1 dtk B1)

    private var quickLimiterCard: some View {
        let origLim = store.goldenBackup?.origLimiterRpm ?? store.ecuMap.limiterRpm
        let curLim = store.shortcutState.customLimiterRpm ?? origLim
        let appliedLim = store.appliedShortcutState.customLimiterRpm ?? origLim

        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 8) {
                        iconBadge("speedometer", color: JukenTheme.red)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("QUICK LIMITER & PIT LIMITER")
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(JukenTheme.textPrimary)
                            Text("Instan <1 detik lewat Blok #B1#")
                                .font(.system(size: 10))
                                .foregroundColor(JukenTheme.textSecondary)
                        }
                    }
                    Spacer()
                    EditableValuePill(
                        text: "\(curLim) RPM",
                        isEditable: true,
                        fontSize: 13,
                        accent: store.shortcutState.customLimiterRpm == nil ? JukenTheme.green : JukenTheme.red
                    ) {
                        editSpec = NumericEditSpec(
                            title: "CUSTOM RPM LIMITER",
                            subtitle: "Batas putaran mesin maksimum ECU Juken 5+",
                            unit: "RPM",
                            initialValue: Double(curLim),
                            minValue: 5000,
                            maxValue: 14500,
                            decimals: 0
                        ) { val in
                            store.shortcutState.customLimiterRpm = Int(val.rounded())
                        }
                    }
                }

                HStack(spacing: 6) {
                    presetChip(
                        title: "ASLI (\(origLim))",
                        selected: store.shortcutState.customLimiterRpm == nil,
                        accent: JukenTheme.green
                    ) {
                        store.shortcutState.customLimiterRpm = nil
                    }
                    presetChip(
                        title: "PIT 5500",
                        selected: store.shortcutState.customLimiterRpm == 5500,
                        accent: JukenTheme.red
                    ) {
                        store.shortcutState.customLimiterRpm = 5500
                    }
                    presetChip(
                        title: "HUJAN 8500",
                        selected: store.shortcutState.customLimiterRpm == 8500,
                        accent: JukenTheme.cyan
                    ) {
                        store.shortcutState.customLimiterRpm = 8500
                    }
                    presetChip(
                        title: "SAFE 10500",
                        selected: store.shortcutState.customLimiterRpm == 10500,
                        accent: JukenTheme.amber
                    ) {
                        store.shortcutState.customLimiterRpm = 10500
                    }
                }

                Text("Aktif di ECU: \(appliedLim) RPM · Ketuk angka kanan atas untuk mengetik RPM bebas (5000–14500).")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(JukenTheme.textMuted)
            }
        }
    }

    // MARK: - 7. Card 4: Sakelar Dual Map (Map 1 / Map 2)

    private var dualMapCard: some View {
        let origMap = store.goldenBackup?.origMapNo ?? store.live.ecuCore
        let selectedMap = store.shortcutState.customMapNo

        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 8) {
                        iconBadge("arrow.left.arrow.right.square.fill", color: JukenTheme.cyan)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("SAKELAR DUAL MAP (CORE 1 / 2)")
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(JukenTheme.textPrimary)
                            Text("Pindah slot Map 1 atau Map 2 instan (<1 detik)")
                                .font(.system(size: 10))
                                .foregroundColor(JukenTheme.textSecondary)
                        }
                    }
                    Spacer()
                    StatusPill(label: "LIVE CORE \(store.live.ecuCore)", color: JukenTheme.cyan)
                }

                HStack(spacing: 8) {
                    presetChip(
                        title: "ASLI (MAP \(origMap))",
                        selected: selectedMap == nil,
                        accent: JukenTheme.green
                    ) {
                        store.shortcutState.customMapNo = nil
                    }
                    presetChip(
                        title: "MAP 1 (CORE 1)",
                        selected: selectedMap == 1,
                        accent: JukenTheme.cyan
                    ) {
                        store.shortcutState.customMapNo = 1
                    }
                    presetChip(
                        title: "MAP 2 (CORE 2)",
                        selected: selectedMap == 2,
                        accent: JukenTheme.purple
                    ) {
                        store.shortcutState.customMapNo = 2
                    }
                }
            }
        }
    }

    // MARK: - 8. Card 5: Target RPM Langsam (Idle Set)

    private var quickIdleCard: some View {
        let origIdle = store.goldenBackup?.origIdleRpm ?? 1500
        let curIdle = store.shortcutState.customIdleRpm ?? origIdle

        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 8) {
                        iconBadge("dial.low.fill", color: JukenTheme.green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("TARGET RPM LANGSAM (IDLE)")
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(JukenTheme.textPrimary)
                            Text("Stasioner mesin instan lewat Blok #B1#")
                                .font(.system(size: 10))
                                .foregroundColor(JukenTheme.textSecondary)
                        }
                    }
                    Spacer()
                    EditableValuePill(
                        text: "\(curIdle) RPM",
                        isEditable: true,
                        fontSize: 13,
                        accent: store.shortcutState.customIdleRpm == nil ? JukenTheme.green : JukenTheme.amber
                    ) {
                        editSpec = NumericEditSpec(
                            title: "TARGET RPM LANGSAM",
                            subtitle: "Putaran stasioner mesin (rpm_idle_set)",
                            unit: "RPM",
                            initialValue: Double(curIdle),
                            minValue: 1100,
                            maxValue: 2500,
                            decimals: 0
                        ) { val in
                            store.shortcutState.customIdleRpm = Int(val.rounded())
                        }
                    }
                }

                HStack(spacing: 6) {
                    presetChip(
                        title: "ASLI (\(origIdle))",
                        selected: store.shortcutState.customIdleRpm == nil,
                        accent: JukenTheme.green
                    ) {
                        store.shortcutState.customIdleRpm = nil
                    }
                    presetChip(
                        title: "1450 STD",
                        selected: store.shortcutState.customIdleRpm == 1450,
                        accent: JukenTheme.cyan
                    ) {
                        store.shortcutState.customIdleRpm = 1450
                    }
                    presetChip(
                        title: "1650 NAIK",
                        selected: store.shortcutState.customIdleRpm == 1650,
                        accent: JukenTheme.amber
                    ) {
                        store.shortcutState.customIdleRpm = 1650
                    }
                    presetChip(
                        title: "1900 RACE",
                        selected: store.shortcutState.customIdleRpm == 1900,
                        accent: JukenTheme.purple
                    ) {
                        store.shortcutState.customIdleRpm = 1900
                    }
                }
            }
        }
    }

    // MARK: - 9. Card 6: Suhu Kipas Radiator / Cooling Cepat

    private var quickFanCoolingCard: some View {
        let origFan = store.goldenBackup?.origFanTempC ?? Double(store.ecuMap.fanTempC)
        let curFan = store.shortcutState.customFanTempC ?? origFan

        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 8) {
                        iconBadge("fanblades.fill", color: JukenTheme.purple)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("SUHU KIPAS & COOLING MESIN")
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(JukenTheme.textPrimary)
                            Text("Ambang aktif kipas/pendinginan Vario Bore-Up (#B1#)")
                                .font(.system(size: 10))
                                .foregroundColor(JukenTheme.textSecondary)
                        }
                    }
                    Spacer()
                    EditableValuePill(
                        text: "\(Int(curFan.rounded())) °C",
                        isEditable: true,
                        fontSize: 13,
                        accent: store.shortcutState.customFanTempC == nil ? JukenTheme.green : JukenTheme.cyan
                    ) {
                        editSpec = NumericEditSpec(
                            title: "SUHU KIPAS RADIATOR",
                            subtitle: "Ambang suhu aktivasi kipas radiator ECU",
                            unit: "°C",
                            initialValue: curFan,
                            minValue: 68,
                            maxValue: 108,
                            decimals: 0
                        ) { val in
                            store.shortcutState.customFanTempC = val.rounded()
                        }
                    }
                }

                HStack(spacing: 6) {
                    presetChip(
                        title: "ASLI (\(Int(origFan.rounded()))°)",
                        selected: store.shortcutState.customFanTempC == nil,
                        accent: JukenTheme.green
                    ) {
                        store.shortcutState.customFanTempC = nil
                    }
                    presetChip(
                        title: "78° DINGIN",
                        selected: store.shortcutState.customFanTempC == 78.0,
                        accent: JukenTheme.cyan
                    ) {
                        store.shortcutState.customFanTempC = 78.0
                    }
                    presetChip(
                        title: "84° BOREUP",
                        selected: store.shortcutState.customFanTempC == 84.0,
                        accent: JukenTheme.amber
                    ) {
                        store.shortcutState.customFanTempC = 84.0
                    }
                    presetChip(
                        title: "90° HARIAN",
                        selected: store.shortcutState.customFanTempC == 90.0,
                        accent: JukenTheme.purple
                    ) {
                        store.shortcutState.customFanTempC = 90.0
                    }
                }
            }
        }
    }

    // MARK: - 10. Link ke Halaman Pro Tuning & Data Logger Lengkap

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
                        Text("Akses Base Map, Fuel Correction, Ignition 2D, Warm-Up, MicroSD CSV & Diagnostic")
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

    // MARK: - 11. Floating Apply Bar & Helpers

    private var pendingApplyFloatingBar: some View {
        let needsB2 = (store.shortcutState.backfire != store.appliedShortcutState.backfire) ||
                      (store.shortcutState.timingKuda != store.appliedShortcutState.timingKuda) ||
                      (store.shortcutState.backfire != .off && (
                        store.shortcutState.backfireMinRpm != store.appliedShortcutState.backfireMinRpm ||
                        store.shortcutState.backfireMaxRpm != store.appliedShortcutState.backfireMaxRpm
                      ))

        return HStack(spacing: 8) {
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
                        Text(needsB2 ? "Tulis PSRAM #B1#+#B2# + Cek CRC-32 (~3 dtk)" : "Tulis Cepat PSRAM #B1# + Cek CRC-32 (<1 dtk)")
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

    private func presetChip(title: String, selected: Bool, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.horizontal, 4)
                .background(selected ? accent.opacity(0.22) : JukenTheme.surfaceElevated)
                .foregroundColor(selected ? accent : JukenTheme.textSecondary)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(selected ? accent : JukenTheme.border, lineWidth: selected ? 1.3 : 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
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
