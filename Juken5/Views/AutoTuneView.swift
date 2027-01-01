import SwiftUI

struct AutoTuneView: View {
    @EnvironmentObject private var store: JukenStore
    var embeddedInNavigation: Bool = false

    @State private var tableMode: AutoTuneTableMode = .afr
    @State private var showFull16k: Bool = false
    @State private var lockTableFocus: Bool = false
    @State private var showSettings: Bool = false
    @State private var showConnectionSheet: Bool = false
    @State private var showClearAlert: Bool = false
    @State private var showWriteSheet: Bool = false
    @State private var editSpec: NumericEditSpec? = nil

    @State private var selectedRow: Int = 6
    @State private var selectedCol: Int = 12

    private let tpsHeaderW: CGFloat = 42
    private let rpmHeaderH: CGFloat = 24
    private let cellW: CGFloat = 46
    private let cellH: CGFloat = 25

    private var visibleCols: Int {
        showFull16k ? JukenAxes.cols : 41
    }

    var body: some View {
        let _ = store.autoTuneRevision
        let data = store.autoTuneSnapshot()

        Group {
            if embeddedInNavigation {
                mainContent(data)
                    .navigationTitle("AUTO TUNE AFR")
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                NavigationStack {
                    mainContent(data)
                        .navigationBarHidden(true)
                }
            }
        }
        .sheet(isPresented: $showConnectionSheet) {
            ConnectionSheetView()
                .environmentObject(store)
        }
        .sheet(item: $editSpec) { spec in
            ManualNumericSheet(spec: spec)
        }
        .sheet(isPresented: $showWriteSheet) {
            AutoTuneWriteConfirmSheet()
                .environmentObject(store)
        }
        .alert("Hapus semua sampel Auto Tune?", isPresented: $showClearAlert) {
            Button("Batal", role: .cancel) {}
            Button("Hapus Data", role: .destructive) {
                store.clearAutoTuneData()
            }
        } message: {
            Text("Semua data AFR yang direkam untuk map saat ini akan dikosongkan. Map di ECU dan FILE DATA tidak berubah.")
        }
    }

    private func mainContent(_ data: AutoTuneSnapshot) -> some View {
        ZStack(alignment: .bottom) {
            JukenTheme.bg.ignoresSafeArea()

            GeometryReader { proxy in
                if lockTableFocus {
                    VStack(spacing: 8) {
                        lockedFocusTopBar
                        tableAndInspectorCard(data, expandTable: true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                    .clipped()
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 12) {
                            if !embeddedInNavigation {
                                topHeaderBar
                                if !store.isConnected {
                                    DisconnectedBanner(onOpenSettings: { showConnectionSheet = true })
                                }
                            }
                            controlDeckCard(data)
                            settingsDisclosureCard
                            tableAndInspectorCard(data, expandTable: false)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .padding(.bottom, 34)
                        .frame(width: proxy.size.width, alignment: .top)
                        .clipped()
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }

            if !embeddedInNavigation, let toast = store.toastMessage {
                Text(toast)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.90))
                    .overlay(Capsule().stroke(JukenTheme.amber.opacity(0.6), lineWidth: 1))
                    .clipShape(Capsule())
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.toastMessage)
    }

    // MARK: - Header

    private var topHeaderBar: some View {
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
                Text("Auto Tune AFR · Juken 5++ \(store.ecuCoreLabel)")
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
                    Text(store.isConnected ? store.activeChannel.rawValue : "KONEK")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.textPrimary)
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 12, weight: .bold))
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

    // MARK: - Deck Kontrol Auto Tune

    private func controlDeckCard(_ data: AutoTuneSnapshot) -> some View {
        let totalSuggest = data.counts.measured + data.counts.estimated
        let totalSamples = data.totalSamples
        let usableCells = data.usableCells
        let pendingWriteCells = store.pendingAutoTuneFuelDiffCount
        let canRecord = store.autoTuneRecording || (store.isConnected && store.autoTuneEngine.isReady)

        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verdictHeadline)
                            .font(.system(size: 12, weight: .heavy, design: .monospaced))
                            .foregroundColor(verdictColor)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("\(totalSamples) sampel · \(usableCells) sel cukup data · Core \(store.ecuLoadedCore > 0 ? "\(store.ecuLoadedCore)" : "-")")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 4)
                    StatusPill(
                        label: store.autoTuneRecording ? "MEREKAM" : (store.autoTuneEngine.isReady ? "SIAP" : "GET MAP"),
                        color: store.autoTuneRecording ? JukenTheme.red : (store.autoTuneEngine.isReady ? JukenTheme.green : JukenTheme.amber)
                    )
                }

                // Live AFR / TPS / RPM / EOT strip
                HStack(spacing: 0) {
                    quickMetric("RPM", "\(store.live.rpm)", JukenTheme.amber)
                    Divider().frame(height: 24).background(JukenTheme.border)
                    quickMetric("TPS", "\(store.live.tps)%", JukenTheme.cyan)
                    Divider().frame(height: 24).background(JukenTheme.border)
                    quickMetric("AFR", JukenTheme.afrText(store.live.afr), JukenTheme.afrColor(store.live.afr))
                    Divider().frame(height: 24).background(JukenTheme.border)
                    quickMetric("EOT", store.isConnected ? "\(Int(store.live.eot.rounded()))°C" : "--", store.live.eot >= store.autoTuneSettings.minEotC ? JukenTheme.green : JukenTheme.amber)
                }
                .padding(.vertical, 6)
                .background(JukenTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                if store.isGettingMap {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: store.getMapProgress).tint(JukenTheme.cyan)
                        Text(store.getMapStatusText)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.cyan)
                    }
                }

                if store.isWritingEcu {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: store.writeProgress).tint(JukenTheme.amber)
                        Text(store.writeStatusText)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.amber)
                    }
                }

                if !store.autoTuneEngine.isReady {
                    Button {
                        Task { await store.performGetMap() }
                    } label: {
                        Label(store.isGettingMap ? "MEMBACA MAP ECU..." : "JALANKAN GET MAP ECU DULU", systemImage: "arrow.down.doc.fill")
                            .font(.system(size: 12, weight: .black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(store.isConnected ? JukenTheme.amber : JukenTheme.surfaceElevated)
                            .foregroundColor(store.isConnected ? .black : JukenTheme.textMuted)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .disabled(!store.isConnected || store.isGettingMap || store.isWritingEcu)
                }

                HStack(spacing: 8) {
                    Button {
                        store.toggleAutoTuneRecording()
                    } label: {
                        Label(store.autoTuneRecording ? "STOP REKAM" : "MULAI REKAM AFR", systemImage: store.autoTuneRecording ? "stop.circle.fill" : "record.circle")
                            .font(.system(size: 11.5, weight: .black))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(store.autoTuneRecording ? JukenTheme.red : (canRecord ? JukenTheme.green : JukenTheme.surfaceElevated))
                            .foregroundColor(store.autoTuneRecording ? .white : (canRecord ? .black : JukenTheme.textMuted))
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .disabled(!canRecord || store.isWritingEcu || store.isGettingMap)

                    Button {
                        _ = store.applyAutoTuneSuggestionsToFileData()
                    } label: {
                        Label("TERAPKAN (\(totalSuggest))", systemImage: "wand.and.stars")
                            .font(.system(size: 11.5, weight: .black))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(totalSuggest > 0 ? JukenTheme.cyan : JukenTheme.surfaceElevated)
                            .foregroundColor(totalSuggest > 0 ? .black : JukenTheme.textMuted)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .disabled(totalSuggest == 0 || store.isWritingEcu || store.isGettingMap)
                }

                if pendingWriteCells > 0 {
                    Button {
                        showWriteSheet = true
                    } label: {
                        Label("KIRIM B2 KE ECU (\(pendingWriteCells) SEL)", systemImage: "arrow.up.doc.fill")
                            .font(.system(size: 11.5, weight: .black))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(JukenTheme.amber)
                            .foregroundColor(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .disabled(!store.isConnected || store.isWritingEcu || store.isGettingMap)
                }

                if store.autoTuneUndoFuelCorrection != nil || totalSamples > 0 {
                    HStack(spacing: 8) {
                        if store.autoTuneUndoFuelCorrection != nil {
                            Button {
                                store.undoAutoTuneApply()
                            } label: {
                                Label("URUNGKAN", systemImage: "arrow.uturn.backward")
                                    .font(.system(size: 11, weight: .bold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 9)
                                    .background(JukenTheme.surfaceElevated)
                                    .foregroundColor(JukenTheme.amber)
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.amber.opacity(0.45), lineWidth: 1))
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                            }
                        }

                        if totalSamples > 0 {
                            ShareLink(
                                item: LazyCSVExport.forAutoTune(
                                    engine: store.autoTuneEngine,
                                    ecuMap: store.ecuMap
                                ),
                                preview: SharePreview("Data Auto Tune AFR (CSV)")
                            ) {
                                Label("CSV", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 9)
                                    .background(JukenTheme.surfaceElevated)
                                    .foregroundColor(JukenTheme.textPrimary)
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.border, lineWidth: 1))
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                            }

                            Spacer(minLength: 0)

                            Button {
                                showClearAlert = true
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12, weight: .bold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 9)
                                    .background(JukenTheme.red.opacity(0.18))
                                    .foregroundColor(JukenTheme.red)
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.red.opacity(0.45), lineWidth: 1))
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                            }
                        }
                    }
                }

                Text("Wajib sensor AFR wideband tersambung ke Juken. Terapkan hanya mengubah Fuel Correction di FILE DATA dan tidak langsung menulis ke ECU.")
                    .font(.system(size: 10))
                    .foregroundColor(JukenTheme.amber.opacity(0.9))
            }
        }
    }

    private var verdictHeadline: String {
        if !store.isConnected { return "OFFLINE — BELUM TERHUBUNG" }
        if !store.autoTuneEngine.isReady { return "JALANKAN GET MAP ECU DULU" }
        if !store.autoTuneRecording { return "SIAP MEREKAM AFR" }
        guard let v = store.autoTuneLastVerdict else { return "MENUNGGU LIVE DATA" }
        return v == .recorded ? "MEREKAM AFR STABIL" : "TIDAK DIREKAM: \(v.label.uppercased())"
    }

    private var verdictColor: Color {
        if !store.isConnected { return JukenTheme.textSecondary }
        if !store.autoTuneEngine.isReady { return JukenTheme.amber }
        if !store.autoTuneRecording { return JukenTheme.cyan }
        return store.autoTuneLastVerdict == .recorded ? JukenTheme.green : JukenTheme.amber
    }

    private func quickMetric(_ title: String, _ val: String, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundColor(JukenTheme.textMuted)
            Text(val)
                .font(.system(size: 13, weight: .heavy, design: .monospaced))
                .foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Pengaturan Parameter Auto Tune

    private var settingsDisclosureCard: some View {
        let s = store.autoTuneSettings
        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showSettings.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Label("TARGET AFR & FILTER", systemImage: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .foregroundColor(JukenTheme.cyan)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Text("\(JukenFormat.fixed1(s.targetLowTps))→\(JukenFormat.fixed1(s.targetWot)) · ±\(Int(s.maxStepPct.rounded()))%")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: showSettings ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(JukenTheme.textSecondary)
                    }
                }
                .buttonStyle(.plain)

                if showSettings {
                    Divider().background(JukenTheme.border)
                    VStack(spacing: 8) {
                        paramRow("Target AFR Gas Kecil", val: JukenFormat.fixed1(s.targetLowTps), accent: JukenTheme.cyan) {
                            editSpec = NumericEditSpec(
                                title: "TARGET AFR GAS KECIL",
                                subtitle: "Dipakai saat TPS 0% bila Target AFR di map bernilai 0",
                                unit: "AFR",
                                initialValue: s.targetLowTps,
                                minValue: 11.5,
                                maxValue: 15.0,
                                decimals: 1
                            ) { v in store.updateAutoTuneSettings { $0.targetLowTps = v } }
                        }
                        paramRow("Target AFR Gas Penuh (WOT)", val: JukenFormat.fixed1(s.targetWot), accent: JukenTheme.amber) {
                            editSpec = NumericEditSpec(
                                title: "TARGET AFR GAS PENUH",
                                subtitle: "Dipakai saat TPS 100% bila Target AFR di map bernilai 0",
                                unit: "AFR",
                                initialValue: s.targetWot,
                                minValue: 11.5,
                                maxValue: 14.0,
                                decimals: 1
                            ) { v in store.updateAutoTuneSettings { $0.targetWot = v } }
                        }
                        paramRow("Suhu Mesin Minimal (EOT)", val: "\(Int(s.minEotC.rounded())) °C", accent: JukenTheme.green) {
                            editSpec = NumericEditSpec(
                                title: "SUHU MESIN MINIMAL",
                                subtitle: "Paket AFR di bawah suhu ini tidak direkam",
                                unit: "°C",
                                initialValue: s.minEotC,
                                minValue: 40,
                                maxValue: 110,
                                decimals: 0
                            ) { v in store.updateAutoTuneSettings { $0.minEotC = v.rounded() } }
                        }
                        paramRow("Sampel Minimal per Sel", val: "\(s.minSamples)", accent: JukenTheme.purple) {
                            editSpec = NumericEditSpec(
                                title: "SAMPEL MINIMAL PER SEL",
                                subtitle: "Jumlah paket stabil minimal sebelum sel diberi saran",
                                unit: "sampel",
                                initialValue: Double(s.minSamples),
                                minValue: 3,
                                maxValue: 200,
                                decimals: 0
                            ) { v in store.updateAutoTuneSettings { $0.minSamples = Int(v.rounded()) } }
                        }
                        paramRow("Batas Perubahan per Putaran", val: "\(Int(s.maxStepPct.rounded())) %", accent: JukenTheme.red) {
                            editSpec = NumericEditSpec(
                                title: "BATAS PERUBAHAN BENSIN",
                                subtitle: "Koreksi maksimal Fuel Correction per putaran Auto Tune",
                                unit: "%",
                                initialValue: s.maxStepPct,
                                minValue: 1,
                                maxValue: 10,
                                decimals: 0
                            ) { v in store.updateAutoTuneSettings { $0.maxStepPct = v.rounded() } }
                        }

                        Toggle(isOn: Binding(
                            get: { store.autoTuneSettings.fillEmpty },
                            set: { v in store.updateAutoTuneSettings { $0.fillEmpty = v } }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Perkirakan sel kosong di sekitarnya (~)")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(JukenTheme.textPrimary)
                                Text("Jangkauan maks 3 baris TPS / 1500 RPM, pengurangan bensin dibatasi 2%.")
                                    .font(.system(size: 10))
                                    .foregroundColor(JukenTheme.textMuted)
                            }
                        }
                        .tint(JukenTheme.amber)
                    }
                }
            }
        }
    }

    private func paramRow(_ label: String, val: String, accent: Color, onTap: @escaping () -> Void) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(JukenTheme.textPrimary)
            Spacer()
            EditableValuePill(text: val, isEditable: true, fontSize: 12, accent: accent, onTap: onTap)
        }
    }

    // MARK: - Bar Ringkas Saat Mode Kunci Fokus Tabel Aktif

    private var lockedFocusTopBar: some View {
        let canRecord = store.autoTuneRecording || (store.isConnected && store.autoTuneEngine.isReady)
        return JukenCard(padding: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    Text("\(store.live.rpm) RPM")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    Text("\(store.live.tps)%")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.cyan)
                    Text("AFR \(JukenTheme.afrText(store.live.afr))")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.afrColor(store.live.afr))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                Button {
                    store.toggleAutoTuneRecording()
                } label: {
                    Image(systemName: store.autoTuneRecording ? "stop.circle.fill" : "record.circle")
                        .font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(store.autoTuneRecording ? JukenTheme.red : (canRecord ? JukenTheme.green : JukenTheme.surfaceElevated))
                        .foregroundColor(store.autoTuneRecording ? .white : (canRecord ? .black : JukenTheme.textMuted))
                        .clipShape(Capsule())
                }
                .disabled(!canRecord || store.isWritingEcu || store.isGettingMap)

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        lockTableFocus = false
                    }
                } label: {
                    Label("BUKA KUNCI", systemImage: "lock.fill")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(JukenTheme.amber)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                }
            }
        }
    }

    // MARK: - Tabel 21x61 Canvas + Inspektor Sel

    private func shortTableModeTitle(_ mode: AutoTuneTableMode) -> String {
        switch mode {
        case .afr: return "AFR"
        case .suggestion: return "Saran %"
        case .samples: return "Sampel"
        }
    }

    private func tableAndInspectorCard(_ data: AutoTuneSnapshot, expandTable: Bool) -> some View {
        let cols = visibleCols
        let totalW = tpsHeaderW + CGFloat(cols) * cellW
        let totalH = rpmHeaderH + CGFloat(JukenAxes.rows) * cellH
        let mapMatches = store.autoTuneEngine.matchesMap(b2Crc: store.ecuMap.crcB2)
        let liveCell: (row: Int, col: Int)? = (store.isConnected && store.live.rpm >= 1000)
            ? (store.live.activeTpsRow, store.live.activeRpmCol)
            : nil

        return JukenCard(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        ForEach(AutoTuneTableMode.allCases) { m in
                            let selected = (tableMode == m)
                            Button {
                                tableMode = m
                            } label: {
                                Text(shortTableModeTitle(m))
                                    .font(.system(size: 10.5, weight: .heavy))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(selected ? JukenTheme.amber : Color.clear)
                                    .foregroundColor(selected ? .black : JukenTheme.textSecondary)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(JukenTheme.surfaceElevated)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .frame(maxWidth: .infinity)

                    Button {
                        showFull16k.toggle()
                    } label: {
                        Text(showFull16k ? "16K" : "11K")
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(showFull16k ? JukenTheme.amber.opacity(0.22) : JukenTheme.surfaceElevated)
                            .foregroundColor(showFull16k ? JukenTheme.amber : JukenTheme.textSecondary)
                            .overlay(Capsule().stroke(showFull16k ? JukenTheme.amber : JukenTheme.border, lineWidth: 1))
                            .clipShape(Capsule())
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            lockTableFocus.toggle()
                        }
                    } label: {
                        Image(systemName: lockTableFocus ? "lock.fill" : "lock.open.fill")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(lockTableFocus ? JukenTheme.amber : JukenTheme.surfaceElevated)
                            .foregroundColor(lockTableFocus ? .black : JukenTheme.textSecondary)
                            .overlay(Capsule().stroke(lockTableFocus ? JukenTheme.amber : JukenTheme.border, lineWidth: 1))
                            .clipShape(Capsule())
                    }
                    .accessibilityLabel(lockTableFocus ? "Buka kunci halaman" : "Kunci halaman untuk fokus tabel")
                }

                Text(tableLegendText(mapMatches: mapMatches, data: data))
                    .font(.system(size: 10.5))
                    .foregroundColor(JukenTheme.textSecondary)

                ScrollView([.horizontal, .vertical]) {
                    AutoTuneGridCanvas(
                        data: data, mode: tableMode, cols: cols,
                        tpsHeaderW: tpsHeaderW, rpmHeaderH: rpmHeaderH, cellW: cellW, cellH: cellH
                    )
                    .equatable()
                    .frame(width: totalW, height: totalH)
                    .overlay(alignment: .topLeading) { gridMarkers(cols: cols, liveCell: liveCell) }
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { pt in
                        guard pt.x >= tpsHeaderW, pt.y >= rpmHeaderH else { return }
                        let col = Int((pt.x - tpsHeaderW) / cellW)
                        let row = Int((pt.y - rpmHeaderH) / cellH)
                        if row >= 0 && row < JukenAxes.rows && col >= 0 && col < cols {
                            selectedRow = row
                            selectedCol = col
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: expandTable ? 140 : 320, maxHeight: expandTable ? .infinity : 320)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.border, lineWidth: 1))

                selectedCellInspector(suggestions: data.suggestions)
            }
        }
    }

    private func selectedCellInspector(suggestions: [AutoTuneSuggestion?]) -> some View {
        let r = selectedRow
        let c = selectedCol
        let stat = store.autoTuneEngine.cell(row: r, col: c)
        let target = store.autoTuneSettings.targetAfr(in: store.ecuMap, row: r, col: c)
        let idx = r * JukenAxes.cols + c
        let sugg = idx < suggestions.count ? suggestions[idx] : nil

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("SEL TPS \(JukenAxes.tps[r])% · \(JukenAxes.rpm[c]) RPM")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(JukenTheme.cyan)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text("Target AFR \(JukenFormat.fixed1(target))")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(JukenTheme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            if stat.count > 0 {
                Text("AFR rata-rata \(JukenFormat.fixed2(stat.mean)) (±\(JukenFormat.fixed2(stat.stdDev)), \(stat.count) sampel)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(stat.isUsable(minSamples: store.autoTuneSettings.minSamples) ? JukenTheme.green : JukenTheme.amber)
            } else {
                Text("Belum ada sampel stabil di sel ini.")
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textMuted)
            }

            if let g = sugg {
                let kindLbl = g.estimated ? "perkiraan ~" : "terukur"
                Text("Saran Fuel Correction: \(signedPct(g.oldPct)) → \(signedPct(g.newPct)) (\(kindLbl))")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(g.newPct == g.oldPct ? JukenTheme.green : JukenTheme.amber)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JukenTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func tableLegendText(mapMatches: Bool, data: AutoTuneSnapshot) -> String {
        switch tableMode {
        case .afr:
            return "Hijau = sesuai target, merah = terlalu kering, biru = terlalu basah, abu-abu = sampel kurang / belum stabil."
        case .suggestion:
            if data.totalSamples > 0 && !mapMatches {
                return "Map ECU saat ini bukan map waktu rekaman. Jalankan GET MAP lagi."
            }
            return "\(data.counts.measured) sel dari pengukuran, \(data.counts.estimated) sel perkiraan (tanda ~, warna redup)."
        case .samples:
            return "Hijau = memenuhi sampel minimal & stabil, abu-abu = masih kurang atau simpangan AFR > 0.8."
        }
    }

    /// Penanda yang sering berpindah. Dipisah dari tabel supaya ratusan selnya tidak ikut digambar ulang.
    private func gridMarkers(cols: Int, liveCell: (row: Int, col: Int)?) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if selectedCol < cols {
                cellMarker(JukenTheme.cyan, lineWidth: 1.6, inset: 0.8, row: selectedRow, col: selectedCol)
            }
            if let live = liveCell {
                liveHeader("\(JukenAxes.tps[live.row])%", size: 9.5, weight: .heavy, width: tpsHeaderW - 1, height: cellH - 1)
                    .offset(x: 0, y: rpmHeaderH + CGFloat(live.row) * cellH)
                if live.col < cols {
                    liveHeader("\(JukenAxes.rpm[live.col])", size: 8.5, weight: .bold, width: cellW - 1, height: rpmHeaderH - 1)
                        .offset(x: tpsHeaderW + CGFloat(live.col) * cellW, y: 0)
                    cellMarker(JukenTheme.amber, lineWidth: 2.0, inset: 1.0, row: live.row, col: live.col)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func cellMarker(_ color: Color, lineWidth: CGFloat, inset: CGFloat, row: Int, col: Int) -> some View {
        Rectangle()
            .inset(by: inset)
            .stroke(color, lineWidth: lineWidth)
            .frame(width: cellW - 1, height: cellH - 1)
            .offset(x: tpsHeaderW + CGFloat(col) * cellW, y: rpmHeaderH + CGFloat(row) * cellH)
    }

    private func liveHeader(_ text: String, size: CGFloat, weight: Font.Weight, width: CGFloat, height: CGFloat) -> some View {
        Text(text)
            .font(.system(size: size, weight: weight, design: .monospaced))
            .foregroundColor(JukenTheme.amber)
            .frame(width: width, height: height)
            .background(JukenTheme.amber.opacity(0.28))
            .background(JukenTheme.surfaceElevated)
    }

    private func signedPct(_ v: Int) -> String {
        "\(signedNum(v))%"
    }
}

private func signedNum(_ v: Int) -> String {
    v >= 0 ? "+\(v)" : "\(v)"
}

/// Isi tabel tanpa penanda. Equatable: digambar ulang hanya bila datanya dihitung ulang atau modenya diganti.
private struct AutoTuneGridCanvas: View, Equatable {
    let data: AutoTuneSnapshot
    let mode: AutoTuneTableMode
    let cols: Int
    let tpsHeaderW: CGFloat
    let rpmHeaderH: CGFloat
    let cellW: CGFloat
    let cellH: CGFloat

    nonisolated static func == (a: AutoTuneGridCanvas, b: AutoTuneGridCanvas) -> Bool {
        a.data.id == b.data.id && a.mode == b.mode && a.cols == b.cols
    }

    var body: some View {
        let totalW = tpsHeaderW + CGFloat(cols) * cellW
        let totalH = rpmHeaderH + CGFloat(JukenAxes.rows) * cellH
        Canvas { ctx, _ in
            ctx.fill(Path(CGRect(x: 0, y: 0, width: totalW, height: totalH)), with: .color(JukenTheme.bg))

            let corner = CGRect(x: 0, y: 0, width: tpsHeaderW - 1, height: rpmHeaderH - 1)
            ctx.fill(Path(corner), with: .color(JukenTheme.surfaceElevated))
            ctx.draw(
                Text("TPS").font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundColor(JukenTheme.amber),
                at: CGPoint(x: corner.midX, y: corner.midY)
            )

            for c in 0..<cols {
                let x = tpsHeaderW + CGFloat(c) * cellW
                let rRect = CGRect(x: x, y: 0, width: cellW - 1, height: rpmHeaderH - 1)
                ctx.fill(Path(rRect), with: .color(JukenTheme.surfaceElevated))
                ctx.draw(
                    Text("\(JukenAxes.rpm[c])")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.textSecondary),
                    at: CGPoint(x: rRect.midX, y: rRect.midY)
                )
            }

            for r in 0..<JukenAxes.rows {
                let y = rpmHeaderH + CGFloat(r) * cellH
                let hRect = CGRect(x: 0, y: y, width: tpsHeaderW - 1, height: cellH - 1)
                ctx.fill(Path(hRect), with: .color(JukenTheme.surfaceElevated))
                ctx.draw(
                    Text("\(JukenAxes.tps[r])%")
                        .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.textSecondary),
                    at: CGPoint(x: hRect.midX, y: hRect.midY)
                )

                for c in 0..<cols {
                    let x = tpsHeaderW + CGFloat(c) * cellW
                    let cRect = CGRect(x: x, y: y, width: cellW - 1, height: cellH - 1)
                    let look = cellAppearance(row: r, col: c)
                    ctx.fill(Path(cRect), with: .color(look.fill))
                    if !look.text.isEmpty {
                        ctx.draw(
                            Text(look.text)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundColor(.white),
                            at: CGPoint(x: cRect.midX, y: cRect.midY)
                        )
                    }
                }
            }
        }
    }

    private func cellAppearance(row: Int, col: Int) -> (fill: Color, text: String) {
        let emptyBg = Color(red: 0.078, green: 0.114, blue: 0.188)
        let slateBg = Color(red: 0.20, green: 0.255, blue: 0.333)
        let settings = data.engine.settings
        let stat = data.engine.cell(row: row, col: col)
        let usable = stat.isUsable(minSamples: settings.minSamples)

        switch mode {
        case .afr:
            guard stat.count > 0 else { return (emptyBg, "") }
            let target = settings.targetAfr(stored: data.afrTarget[row * JukenAxes.cols + col], row: row)
            let errPct = target > 0.1 ? (stat.mean / target - 1.0) * 100.0 : 0.0
            let fill = usable ? autoTuneErrorColor(errPct) : slateBg
            return (fill, JukenFormat.fixed1(stat.mean))

        case .samples:
            guard stat.count > 0 else { return (emptyBg, "") }
            let fill = usable ? Color(red: 0.082, green: 0.502, blue: 0.239) : slateBg
            return (fill, "\(stat.count)")

        case .suggestion:
            let idx = row * JukenAxes.cols + col
            guard idx < data.suggestions.count, let s = data.suggestions[idx] else {
                return (emptyBg, "")
            }
            let base = autoTuneErrorColor(Double(s.newPct - s.oldPct))
            if s.estimated {
                return (base.opacity(0.45), "~\(signedNum(s.newPct))")
            } else {
                return (base, signedNum(s.newPct))
            }
        }
    }

    /// Positif = terlalu kering / tambah bensin (merah), negatif = terlalu basah / kurangi (biru).
    private func autoTuneErrorColor(_ pct: Double) -> Color {
        let t = min(1.0, abs(pct) / 8.0)
        let gR = 0.082, gG = 0.502, gB = 0.239
        if pct > 0 {
            return Color(
                red: gR + (0.863 - gR) * t,
                green: gG + (0.149 - gG) * t,
                blue: gB + (0.149 - gB) * t
            )
        } else {
            return Color(
                red: gR + (0.145 - gR) * t,
                green: gG + (0.388 - gG) * t,
                blue: gB + (0.922 - gB) * t
            )
        }
    }
}

// MARK: - Modal Konfirmasi Keamanan Kirim Fuel Correction (#B2#) ke ECU

struct AutoTuneWriteConfirmSheet: View {
    @EnvironmentObject private var store: JukenStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRunningEngine: Bool = false

    private var diffSummary: (count: Int, minDelta: Int, maxDelta: Int) {
        var count = 0
        var minD = 0
        var maxD = 0
        for i in 0..<JukenAxes.cellCount {
            let d = store.fileMap.fuelCorrection[i] - store.ecuMap.fuelCorrection[i]
            if d != 0 {
                count += 1
                if d < minD { minD = d }
                if d > maxD { maxD = d }
            }
        }
        return (count, minD, maxD)
    }

    var body: some View {
        let sum = diffSummary
        let engineRunning = store.live.rpm >= 300
        let rpmTooHigh = !store.isSafeRpmForWrite
        let coreMismatch = store.live.ecuCore != 0 && store.ecuLoadedCore != 0 && store.live.ecuCore != store.ecuLoadedCore
        let canSend = store.isConnected
            && store.pendingAutoTuneFuelDiffCount > 0
            && !rpmTooHigh
            && !coreMismatch
            && (!engineRunning || confirmRunningEngine)
            && !store.isWritingEcu

        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                JukenCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("RINGKASAN KIRIM FUEL CORRECTION (#B2#)", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                            .foregroundColor(JukenTheme.amber)

                        infoLine("Target Core ECU", "Core \(store.ecuLoadedCore > 0 ? "\(store.ecuLoadedCore)" : "-") (Live: \(store.ecuCoreLabel))")
                        infoLine("Sel Fuel Correction Berubah", "\(sum.count) sel")
                        infoLine("Rentang Koreksi", "\(formatSignedPct(sum.minDelta)) s/d \(formatSignedPct(sum.maxDelta))")
                        infoLine("Tabel Lain (Base/Ign/Inj)", "TIDAK DIUBAH (100% utuh)")
                        infoLine("RPM Saat Ini", "\(store.live.rpm) RPM")
                    }
                }

                if coreMismatch {
                    warningBox("Core aktif ECU (\(store.live.ecuCore)) berbeda dengan Core saat GET MAP (\(store.ecuLoadedCore)). Pengiriman ditolak demi keamanan.", color: JukenTheme.red)
                } else if rpmTooHigh {
                    warningBox("RPM di atas 2800. Lepas gas ke langsam atau matikan mesin (kontak ON) sebelum menulis ECU.", color: JukenTheme.red)
                } else if engineRunning {
                    JukenCard(padding: 12) {
                        Toggle(isOn: $confirmRunningEngine) {
                            Text("Mesin sedang hidup (\(store.live.rpm) RPM). Saya mengerti dan tetap izinkan penulisan Fuel Correction.")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(JukenTheme.amber)
                        }
                        .tint(JukenTheme.amber)
                    }
                }

                Text("Proses tulis melewati verifikasi PIN ESP32-S3 v5 dan STM32 CRC-32. Setelah berhasil, data sampel AFR Auto Tune otomatis direset agar siap untuk putaran berikutnya.")
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textSecondary)

                Spacer()

                HStack(spacing: 10) {
                    Button {
                        dismiss()
                    } label: {
                        Text("BATAL")
                            .font(.system(size: 13, weight: .heavy))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(JukenTheme.surfaceElevated)
                            .foregroundColor(JukenTheme.textSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    Button {
                        let allowRun = confirmRunningEngine
                        dismiss()
                        Task {
                            await store.writeAutoTuneFuelCorrectionToEcu(allowEngineRunning: allowRun)
                        }
                    } label: {
                        Text("KIRIM B2 KE ECU")
                            .font(.system(size: 13, weight: .black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(canSend ? JukenTheme.amber : JukenTheme.surfaceElevated)
                            .foregroundColor(canSend ? .black : JukenTheme.textMuted)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(!canSend)
                }
            }
            .padding(14)
            .background(JukenTheme.bg.ignoresSafeArea())
            .navigationTitle("Konfirmasi Tulis ECU")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func infoLine(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
                .font(.system(size: 11.5))
                .foregroundColor(JukenTheme.textSecondary)
            Spacer()
            Text(v)
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundColor(JukenTheme.textPrimary)
        }
    }

    private func formatSignedPct(_ v: Int) -> String {
        v >= 0 ? "+\(v)%" : "\(v)%"
    }

    private func warningBox(_ text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(color)
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(color)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.14))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.45), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
