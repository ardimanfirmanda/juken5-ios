import SwiftUI

enum JukenRoute: Hashable {
    case liveMeter
    case mappingLive
    case map2D(Map2DKind)
    case fuelIgnStart
    case warmUp
    case idleDecelJet
    case limiterAndTemp
    case dwellAndTps
    case dataLogger
    case diagnostic
    case fileManager
}

struct HomeMenuView: View {
    @EnvironmentObject private var store: JukenStore
    var onSwitchToShortcut: () -> Void = {}
    @State private var navPath = NavigationPath()
    @State private var showConnectionSheet = false
    @State private var showReadOnlyInfo = false

    private let gridCols = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack(alignment: .bottom) {
                JukenTheme.bg.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 14) {
                        topHeaderBar
                        quickModeStrip
                        ecuControlDeck
                        liveMiniStrip
                        menuSections
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }

                if let toast = store.toastMessage {
                    toastBanner(toast)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .padding(.bottom, 12)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: store.toastMessage)
            .navigationBarHidden(true)
            .navigationDestination(for: JukenRoute.self) { route in
                destinationView(for: route)
            }
            .sheet(isPresented: $showConnectionSheet) {
                ConnectionSheetView()
                    .environmentObject(store)
            }
            .alert("Mode Aman Read-Only Aktif", isPresented: $showReadOnlyInfo) {
                Button("Mengerti", role: .cancel) {}
            } message: {
                Text("Untuk melindungi ECU motor, fitur EXECUTE (Tulis ke ECU) masih dikunci. Semua fitur GET MAP (baca semua tabel asli ECU), Live Tuning View, Edit di FILE DATA, Bandingkan Map, Ekspor Excel CSV, dan Data Logger MicroSD sudah aktif 100%.")
            }
        }
    }

    // MARK: - Header, Mode Strip & Control Deck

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
                    Text("v3.3.1")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(JukenTheme.green.opacity(0.18))
                        .foregroundColor(JukenTheme.green)
                        .clipShape(Capsule())
                }
                Text(store.currentMap.ecuModelName + " · " + store.currentMap.firmwareVersion)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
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
                        Text(store.connectionMode.rawValue)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(JukenTheme.textPrimary)
                        Text(shortConnSubLabel)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(shortConnSubColor)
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

    private var shortConnSubLabel: String {
        guard store.isConnected else { return "TERPUTUS" }
        if store.connectionMode == .both && store.isWifiConnected && store.isBleConnected {
            return store.espStatus.ecuConnected ? "WF+BT · ECU" : "WIFI + BT"
        }
        if store.espStatus.ecuConnected { return "\(store.activeChannel.rawValue) · ECU" }
        return "\(store.activeChannel.rawValue) AKTIF"
    }

    private var shortConnSubColor: Color {
        guard store.isConnected else { return JukenTheme.red }
        return store.espStatus.ecuConnected ? JukenTheme.green : JukenTheme.cyan
    }

    private var quickModeStrip: some View {
        JukenCard(padding: 10) {
            VStack(alignment: .leading, spacing: 7) {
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
                        if store.isConnected {
                            showConnectionSheet = true
                        } else {
                            store.connectSelectedMode()
                        }
                    } label: {
                        Image(systemName: store.isConnected ? "checkmark.circle.fill" : "arrow.clockwise.circle.fill")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(store.isConnected ? JukenTheme.green : JukenTheme.amber)
                            .padding(.leading, 4)
                    }
                }

                Text(store.connectionStage)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(store.isConnected ? JukenTheme.green : JukenTheme.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    private var ecuControlDeck: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker("Sumber Map", selection: $store.activeSource) {
                        ForEach(MapSource.allCases) { src in
                            Text(src.rawValue).tag(src)
                        }
                    }
                    .pickerStyle(.segmented)

                    Button {
                        showReadOnlyInfo = true
                    } label: {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 16))
                            .foregroundColor(JukenTheme.green)
                            .padding(7)
                            .background(JukenTheme.green.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.currentMap.name)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(JukenTheme.textPrimary)
                            .lineLimit(1)
                        Text("Limiter \(store.currentMap.limiterRpm) RPM · CRC \(JukenBinaryCodec.hexCRC(store.currentMap.crcB2))")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                    }
                    Spacer()
                    StatusPill(
                        label: store.activeSource == .ecuData ? "READ-ONLY" : "SIAP EDIT",
                        color: store.activeSource == .ecuData ? JukenTheme.cyan : JukenTheme.amber
                    )
                }

                if store.isGettingMap {
                    VStack(alignment: .leading, spacing: 5) {
                        ProgressView(value: store.getMapProgress)
                            .tint(JukenTheme.green)
                        Text(store.getMapStatusText)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(JukenTheme.green)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await store.performGetMap() }
                    } label: {
                        Label(store.isGettingMap ? "MEMBACA..." : "GET MAP", systemImage: "arrow.down.doc.fill")
                            .font(.system(size: 12, weight: .heavy))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(JukenTheme.green)
                            .foregroundColor(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .disabled(store.isGettingMap)

                    Button {
                        store.copyEcuToFileData()
                    } label: {
                        Label("SALIN FILE", systemImage: "doc.on.doc.fill")
                            .font(.system(size: 12, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(JukenTheme.surfaceElevated)
                            .foregroundColor(JukenTheme.textPrimary)
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }

                    Button {
                        onSwitchToShortcut()
                    } label: {
                        Label("SHORTCUT", systemImage: "bolt.shield.fill")
                            .font(.system(size: 12, weight: .black))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(JukenTheme.amber.opacity(0.22))
                            .foregroundColor(JukenTheme.amber)
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.amber.opacity(0.55), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
        }
    }

    private var liveMiniStrip: some View {
        Button {
            navPath.append(JukenRoute.liveMeter)
        } label: {
            JukenCard(padding: 10) {
                HStack(spacing: 0) {
                    miniMetric("RPM", "\(store.live.rpm)", JukenTheme.amber)
                    Divider().frame(height: 28).background(JukenTheme.border)
                    miniMetric("TPS", "\(store.live.tps)%", JukenTheme.cyan)
                    Divider().frame(height: 28).background(JukenTheme.border)
                    miniMetric("AFR", store.live.afr > 0 ? String(format: "%.1f", store.live.afr) : "--", store.live.afr > 0 ? JukenTheme.afrColor(store.live.afr) : JukenTheme.textMuted)
                    Divider().frame(height: 28).background(JukenTheme.border)
                    miniMetric("IGN", store.isConnected ? String(format: "%.1f°", store.live.ignTiming) : "--", JukenTheme.purple)
                    Divider().frame(height: 28).background(JukenTheme.border)
                    miniMetric("EOT", store.isConnected ? String(format: "%.0f°C", store.live.eot) : "--", store.live.eot >= 98 ? JukenTheme.red : JukenTheme.green)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func miniMetric(_ label: String, _ val: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(JukenTheme.textMuted)
            Text(val)
                .font(.system(size: 14, weight: .heavy, design: .monospaced))
                .foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Grid Menu Khas APK Juken 5+

    private var menuSections: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle("LIVE & DATA LOGGER")
            LazyVGrid(columns: gridCols, spacing: 10) {
                menuTile(
                    title: "LIVE METER",
                    sub: "Tachometer · AFR · 6 Sensor",
                    badge: "\(store.live.rpm) RPM",
                    icon: "gauge.with.dots.needle.67percent",
                    accent: JukenTheme.amber,
                    route: .liveMeter
                )
                menuTile(
                    title: "MAPPING LIVE",
                    sub: "Live Tuning · Crosshair Sel",
                    badge: "\(JukenAxes.tps[store.live.activeTpsRow])% @ \(JukenAxes.rpm[store.live.activeRpmCol])",
                    icon: "scope",
                    accent: JukenTheme.green,
                    route: .mappingLive
                )
                menuTile(
                    title: "DATA LOGGER",
                    sub: "Rekam · MicroSD · AFR Map",
                    badge: store.isRecording ? "MEREKAM" : "\(store.savedLogs.count) Sesi",
                    icon: "waveform.path.ecg.rectangle",
                    accent: store.isRecording ? JukenTheme.red : JukenTheme.cyan,
                    route: .dataLogger
                )
                menuTile(
                    title: "DIAGNOSTIC",
                    sub: "8 Sensor ECU & Serial Monitor",
                    badge: store.crcVerified ? "CRC OK" : "CEK ECU",
                    icon: "stethoscope",
                    accent: JukenTheme.purple,
                    route: .diagnostic
                )
            }

            sectionTitle("TABEL BENSIN & INJEKTOR (21 × 61)")
            LazyVGrid(columns: gridCols, spacing: 10) {
                menuTile(
                    title: "BASE MAP",
                    sub: "Durasi Dasar Injektor (ms)",
                    badge: "Max \(JukenFormat.fixed2(store.currentMapStats.maxBaseMapMs)) ms",
                    icon: "square.grid.3x3.topleft.filled",
                    accent: JukenTheme.cyan,
                    route: .map2D(.baseMap)
                )
                menuTile(
                    title: "FUEL CORRECTION",
                    sub: "Koreksi Bensin (%)",
                    badge: "\(store.currentMapStats.minFuelCorr)%..\(store.currentMapStats.maxFuelCorr)%",
                    icon: "slider.horizontal.below.square.and.square.filled",
                    accent: JukenTheme.green,
                    route: .map2D(.fuelCorrection)
                )
                menuTile(
                    title: "EFFECTIVE BENSIN",
                    sub: "Hasil PW Nyata & Duty %",
                    badge: "Kalkulasi Otomatis",
                    icon: "drop.halffull",
                    accent: JukenTheme.amber,
                    route: .map2D(.effectivePulse)
                )
                menuTile(
                    title: "INJECTOR TIMING",
                    sub: "Sudut Semprotan (0–720°)",
                    badge: "\(store.currentMapStats.firstInjTiming)°..\(store.currentMapStats.maxInjTiming)°",
                    icon: "timer",
                    accent: JukenTheme.purple,
                    route: .map2D(.injectorTiming)
                )
            }

            sectionTitle("PENGAPIAN, SUHU & KALIBRASI MESIN")
            LazyVGrid(columns: gridCols, spacing: 10) {
                menuTile(
                    title: "IGNITION TIMING",
                    sub: "Derajat Pengapian (° BTDC)",
                    badge: "Max \(JukenFormat.fixed1(store.currentMapStats.maxIgnTiming))°",
                    icon: "bolt.fill",
                    accent: JukenTheme.amber,
                    route: .map2D(.ignitionTiming)
                )
                menuTile(
                    title: "FUEL & IGN START",
                    sub: "Bensin Starter & Ign Start",
                    badge: String(format: "Ign %.1f°", store.currentMap.ignitionStartDeg),
                    icon: "power.circle.fill",
                    accent: JukenTheme.green,
                    route: .fuelIgnStart
                )
                menuTile(
                    title: "WARM UP",
                    sub: "Koreksi Mesin Dingin (0–150°C)",
                    badge: warnWarmUp ? "⚠️ CEK +23°" : "Aman",
                    icon: "thermometer.medium",
                    accent: warnWarmUp ? JukenTheme.red : JukenTheme.cyan,
                    route: .warmUp
                )
                menuTile(
                    title: "IDLE · DECEL · JET",
                    sub: "Langsam, Deselerasi & Pompa",
                    badge: "JFP \(store.currentMap.jetFuelPump)",
                    icon: "fuelpump.fill",
                    accent: JukenTheme.green,
                    route: .idleDecelJet
                )
                menuTile(
                    title: "LIMITER & FAN",
                    sub: "ECU Limiter, VVA & Overheat",
                    badge: "\(store.currentMap.limiterRpm) RPM",
                    icon: "speedometer",
                    accent: JukenTheme.red,
                    route: .limiterAndTemp
                )
                menuTile(
                    title: "DWELL & KALIB TPS",
                    sub: "Dwell Koil & Kalibrasi Gas",
                    badge: "\(store.currentMap.tpsMinRaw)–\(store.currentMap.tpsMaxRaw)",
                    icon: "tuningfork",
                    accent: JukenTheme.purple,
                    route: .dwellAndTps
                )
            }

            sectionTitle("MANAJEMEN FILE & PRESET")
            menuTileWide(
                title: "FILE DATA · PRESET KZR 59mm · EKSPOR EXCEL",
                sub: "Simpan/buka map di iPhone, bandingkan Map Asli vs Usulan Safe, dan bagikan CSV ke Excel",
                badge: "\(store.savedMapFiles.count) File",
                icon: "folder.fill.badge.gearshape",
                accent: JukenTheme.amber,
                route: .fileManager
            )
        }
    }

    private var warnWarmUp: Bool {
        store.currentMapStats.maxIgnWarmUp > 8.0
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .heavy, design: .monospaced))
            .foregroundColor(JukenTheme.textSecondary)
            .padding(.top, 2)
    }

    private func menuTile(title: String, sub: String, badge: String, icon: String, accent: Color, route: JukenRoute) -> some View {
        Button {
            navPath.append(route)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(accent)
                        .frame(width: 34, height: 34)
                        .background(accent.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    Spacer()
                    Text(badge)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(accent.opacity(0.12))
                        .clipShape(Capsule())
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundColor(JukenTheme.textPrimary)
                        .lineLimit(1)
                    Text(sub)
                        .font(.system(size: 11))
                        .foregroundColor(JukenTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(JukenTheme.surface)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(JukenTheme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func menuTileWide(title: String, sub: String, badge: String, icon: String, accent: Color, route: JukenRoute) -> some View {
        Button {
            navPath.append(route)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(accent)
                    .frame(width: 42, height: 42)
                    .background(accent.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(title)
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundColor(JukenTheme.textPrimary)
                        Spacer()
                        Text(badge)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(accent)
                    }
                    Text(sub)
                        .font(.system(size: 11))
                        .foregroundColor(JukenTheme.textSecondary)
                        .lineLimit(2)
                }
            }
            .padding(12)
            .background(JukenTheme.surface)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(JukenTheme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func toastBanner(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.88))
            .overlay(Capsule().stroke(JukenTheme.amber.opacity(0.6), lineWidth: 1))
            .clipShape(Capsule())
            .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func destinationView(for route: JukenRoute) -> some View {
        switch route {
        case .liveMeter:
            LiveMeterView()
        case .mappingLive:
            Map2DEditorView(initialKind: .fuelCorrection, liveFollowDefault: true)
        case .map2D(let kind):
            Map2DEditorView(initialKind: kind, liveFollowDefault: false)
        case .fuelIgnStart:
            FuelIgnitionStartView()
        case .warmUp:
            WarmUpEditorView()
        case .idleDecelJet:
            IdleDecelJetView()
        case .limiterAndTemp:
            LimiterAndTempView()
        case .dwellAndTps:
            DwellAndTpsView()
        case .dataLogger:
            DataLoggerAndAfrView()
        case .diagnostic:
            DiagnosticAndSerialView()
        case .fileManager:
            FileDataManagerView()
        }
    }
}
