import SwiftUI

struct ShortcutCockpitView: View {
    @EnvironmentObject private var store: JukenStore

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
                            DisconnectedBanner(onOpenSettings: { showConnectionSheet = true })
                        }
                        liveTelemetryStrip
                        goldenBackupAndProgressCard
                        backfireCard
                        timingKudaCard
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
            .alert("Perbarui backup map harian?", isPresented: $confirmRebackupAlert) {
                Button("Batal", role: .cancel) {}
                Button("Ambil Ulang Backup", role: .destructive) {
                    Task { await store.captureGoldenBackupFromEcu() }
                }
            } message: {
                Text("Backfire atau Timing Kuda sedang aktif, atau tulis terakhir terputus. Kembalikan map asli dulu sebelum mengambil backup baru, supaya backup tidak berisi efek.")
            }
            .alert("Kembalikan map harian asli?", isPresented: $confirmRestoreAlert) {
                Button("Batal", role: .cancel) {}
                Button("Kembalikan") {
                    Task { await store.restoreOriginalGoldenBackup() }
                }
            } message: {
                Text("Backfire dan Timing Kuda akan dimatikan. Map harian dari backup ditulis ulang ke ECU lalu diperiksa."
                    + (store.ecuWriteRecord.tunedBaseB2 != nil ? " Koreksi Auto Tune setelah backup ikut hilang." : ""))
            }
        }
    }

    // MARK: - 1. Header Alt Juken+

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
                    Text("v\(AppInfo.version)")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(JukenTheme.green.opacity(0.18))
                        .foregroundColor(JukenTheme.green)
                        .clipShape(Capsule())
                }
                Text("Juken 5++ \(store.ecuCoreLabel)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(JukenTheme.textSecondary)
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

    // MARK: - 2. Strip Telemetri Live (Ketuk untuk Live Meter)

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
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 3. Backup Map Harian & Kembalikan 1 Klik

    private var goldenBackupAndProgressCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("BACKUP MAP HARIAN", systemImage: "checkmark.shield.fill")
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .foregroundColor(store.goldenBackup != nil ? JukenTheme.green : JukenTheme.amber)
                    Spacer()
                    StatusPill(
                        label: store.goldenBackup != nil ? "TERSIMPAN" : "BELUM ADA",
                        color: store.goldenBackup != nil ? JukenTheme.green : JukenTheme.amber
                    )
                }

                if let bak = store.goldenBackup {
                    Text("Juken 5++ Core \(bak.activeCore) · Limiter \(bak.origLimiterRpm) RPM · Idle \(bak.origIdleRpm) RPM")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(JukenTheme.textPrimary)
                        .lineLimit(1)
                    Text("Disimpan \(Self.backupDateFormatter.string(from: bak.capturedAt)) · Terverifikasi dengan ECU")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(JukenTheme.textSecondary)
                        .lineLimit(1)
                    Text("Ambil ulang backup setiap selesai tuning lewat aplikasi BRT atau laptop.")
                        .font(.system(size: 10))
                        .foregroundColor(JukenTheme.textMuted)
                } else {
                    Text("Langkah pertama: ambil backup saat map ECU masih map harian normal. Backfire dan Timing Kuda hanya mengubah salinan dari backup ini.")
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

                if store.goldenBackup != nil {
                    HStack(spacing: 8) {
                        Button {
                            confirmRestoreAlert = true
                        } label: {
                            Label("KEMBALIKAN MAP ASLI", systemImage: "arrow.counterclockwise.circle.fill")
                                .font(.system(size: 12, weight: .black))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(store.appliedShortcutState.hasAnyActiveModification ? JukenTheme.green : JukenTheme.surfaceElevated)
                                .foregroundColor(store.appliedShortcutState.hasAnyActiveModification ? .black : JukenTheme.textPrimary)
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.green.opacity(0.5), lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .disabled(store.isWritingEcu || store.isGettingMap || !store.isConnected)

                        Button {
                            if store.appliedShortcutState.hasAnyActiveModification || store.ecuWriteRecord.shortcutInterrupted {
                                confirmRebackupAlert = true
                            } else {
                                Task { await store.captureGoldenBackupFromEcu() }
                            }
                        } label: {
                            Label("AMBIL ULANG", systemImage: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11, weight: .heavy))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 10)
                                .background(JukenTheme.surfaceElevated)
                                .foregroundColor(JukenTheme.cyan)
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.border, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .disabled(store.isWritingEcu || store.isGettingMap || !store.isConnected)
                    }
                } else {
                    Button {
                        Task { await store.captureGoldenBackupFromEcu() }
                    } label: {
                        Label("AMBIL BACKUP MAP HARIAN", systemImage: "lock.doc.fill")
                            .font(.system(size: 12, weight: .black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(store.isConnected ? JukenTheme.amber : JukenTheme.surfaceElevated)
                            .foregroundColor(store.isConnected ? .black : JukenTheme.textMuted)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .disabled(store.isWritingEcu || store.isGettingMap || !store.isConnected)
                }
            }
        }
    }

    // MARK: - 4. Backfire / Pop & Bang

    private var isBackfirePending: Bool {
        let sel = store.shortcutState
        let app = store.appliedShortcutState
        if sel.backfire != app.backfire { return true }
        if sel.backfire != .off && (sel.backfireMinRpm != app.backfireMinRpm || sel.backfireMaxRpm != app.backfireMaxRpm) {
            return true
        }
        return false
    }

    private var backfireCard: some View {
        let active = store.shortcutState.backfire != .off
        let pending = isBackfirePending
        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 8) {
                        iconBadge("flame.fill", color: active ? JukenTheme.red : JukenTheme.textSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("BACKFIRE · POP & BANG")
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(JukenTheme.textPrimary)
                            Text("Letupan knalpot saat tutup gas")
                                .font(.system(size: 10))
                                .foregroundColor(JukenTheme.textSecondary)
                        }
                    }
                    Spacer()
                    StatusPill(
                        label: "AKTIF: \(store.appliedShortcutState.backfire.rawValue)",
                        color: store.appliedShortcutState.backfire == .off ? JukenTheme.textMuted : JukenTheme.red
                    )
                }

                levelPicker(
                    options: BackfireLevel.allCases.map { ($0.rawValue, $0 == .brutal) },
                    selectedIndex: BackfireLevel.allCases.firstIndex(of: store.shortcutState.backfire) ?? 0
                ) { idx in
                    store.shortcutState.backfire = BackfireLevel.allCases[idx]
                }

                Text(store.shortcutState.backfire.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(active ? JukenTheme.amber : JukenTheme.textSecondary)

                if active {
                    HStack(spacing: 8) {
                        Text("RENTANG RPM:")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.textMuted)
                        EditableValuePill(
                            text: "\(store.shortcutState.backfireMinRpm)",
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
                            text: "\(store.shortcutState.backfireMaxRpm)",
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

                if pending {
                    pendingNote
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(pending ? JukenTheme.amber : Color.clear, lineWidth: 1.5))
    }

    // MARK: - 5. Timing Kuda / Rumble Idle

    private var timingKudaCard: some View {
        let active = store.shortcutState.timingKuda != .off
        let pending = store.shortcutState.timingKuda != store.appliedShortcutState.timingKuda
        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    HStack(spacing: 8) {
                        iconBadge("waveform.path.ecg", color: active ? JukenTheme.amber : JukenTheme.textSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("TIMING KUDA · RUMBLE IDLE")
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(JukenTheme.textPrimary)
                            Text("Ayunan langsam ala motor balap")
                                .font(.system(size: 10))
                                .foregroundColor(JukenTheme.textSecondary)
                        }
                    }
                    Spacer()
                    StatusPill(
                        label: "AKTIF: \(store.appliedShortcutState.timingKuda.rawValue)",
                        color: store.appliedShortcutState.timingKuda == .off ? JukenTheme.textMuted : JukenTheme.amber
                    )
                }

                levelPicker(
                    options: TimingKudaLevel.allCases.map { ($0.rawValue, $0 == .extreme) },
                    selectedIndex: TimingKudaLevel.allCases.firstIndex(of: store.shortcutState.timingKuda) ?? 0
                ) { idx in
                    store.shortcutState.timingKuda = TimingKudaLevel.allCases[idx]
                }

                Text(store.shortcutState.timingKuda.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(active ? JukenTheme.amber : JukenTheme.textSecondary)

                if active {
                    Text("Saat jalan pelan di kemacetan, tarikan awal bisa terasa sedikit tersendat.")
                        .font(.system(size: 10))
                        .foregroundColor(JukenTheme.textMuted)
                }

                if pending {
                    pendingNote
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(pending ? JukenTheme.amber : Color.clear, lineWidth: 1.5))
    }

    // MARK: - 6. Tombol Terapkan Melayang & Komponen Bantu

    private var pendingApplyFloatingBar: some View {
        let connected = store.isConnected
        let safe = store.isSafeRpmForWrite
        let canApply = connected && safe
        let title = !connected ? "SAMBUNGKAN ESP32 DULU" : (!safe ? "TURUNKAN RPM DULU" : "TERAPKAN KE ECU")
        let subtitle = !connected
            ? "Pilihan tetap tersimpan, tinggal sambungkan"
            : (!safe ? "Lepas gas ke langsam atau matikan mesin" : (store.ecuWriteRecord.shortcutInterrupted
                    ? "Tulis terakhir terputus, terapkan lagi agar ECU sesuai"
                    : "Ditulis aman lalu diperiksa, sekitar 3 sampai 6 detik"))
        let bg: Color = !connected ? JukenTheme.surfaceElevated : (!safe ? JukenTheme.red : JukenTheme.amber)
        let fg: Color = !connected ? JukenTheme.textMuted : .black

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
                    Image(systemName: canApply ? "bolt.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .black))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 12, weight: .black))
                        Text(subtitle)
                            .font(.system(size: 9, weight: .bold))
                            .opacity(0.85)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity)
                .background(bg)
                .foregroundColor(fg)
                .clipShape(RoundedRectangle(cornerRadius: 11))
            }
            .disabled(!canApply)
        }
        .padding(10)
        .background(Color(red: 0.05, green: 0.07, blue: 0.11).opacity(0.96))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(JukenTheme.amber.opacity(0.65), lineWidth: 1.2))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: Color.black.opacity(0.5), radius: 10, y: 4)
        .padding(.horizontal, 12)
    }

    private var pendingNote: some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.circle.fill")
            Text("Belum diterapkan. Tekan TERAPKAN KE ECU di bawah.")
        }
        .font(.system(size: 10, weight: .bold))
        .foregroundColor(JukenTheme.amber)
    }

    private func levelPicker(options: [(String, Bool)], selectedIndex: Int, onSelect: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(options.enumerated()), id: \.offset) { idx, opt in
                let selected = idx == selectedIndex
                let isOff = idx == 0
                let accent: Color = isOff ? JukenTheme.textSecondary : (opt.1 ? JukenTheme.red : JukenTheme.amber)
                Button {
                    onSelect(idx)
                } label: {
                    Text(opt.0)
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(selected ? accent.opacity(0.24) : JukenTheme.surfaceElevated)
                        .foregroundColor(selected ? (isOff ? JukenTheme.textPrimary : accent) : JukenTheme.textSecondary)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(selected ? accent : JukenTheme.border, lineWidth: selected ? 1.4 : 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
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
