import SwiftUI
import UIKit

struct CompanionGifView: View {
    @EnvironmentObject private var store: JukenStore
    var embeddedInNavigation: Bool = false

    @State private var showConnectionSheet: Bool = false
    @State private var editingCondition: CompanionConditionId? = nil
    @State private var searchText: String = ""
    @State private var selectedCategory: CompanionGifCategory = .all
    @State private var confirmResetAlert: Bool = false

    private let reactionCols = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private let modeCols = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private let galleryCols = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private var liveCondition: CompanionConditionId {
        CompanionGifConfig.evaluateLiveCondition(
            ecuConnected: store.isConnected && (store.espStatus.ecuConnected || store.espStatus.demoMode),
            live: store.live,
            espRecording: store.espStatus.recording
        )
    }

    private var filteredGallery: [CompanionGifItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return CompanionGifCatalog.allItems.filter { item in
            if selectedCategory != .all && item.category != selectedCategory { return false }
            if !q.isEmpty && !item.file.lowercased().contains(q) { return false }
            return true
        }
    }

    var body: some View {
        Group {
            if embeddedInNavigation {
                mainContent
                    .navigationTitle("EMOTICON GIF GC9A01")
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                NavigationStack {
                    mainContent
                        .navigationBarHidden(true)
                }
            }
        }
        .sheet(isPresented: $showConnectionSheet) {
            ConnectionSheetView()
                .environmentObject(store)
        }
        .sheet(item: $editingCondition) { cond in
            CompanionGifPickerSheet(
                condition: cond,
                currentFile: store.companionConfig.gifFile(for: cond)
            ) { chosen in
                store.setCompanionMapping(condition: cond, gifFile: chosen)
                store.showToast("\(cond.title) → \(chosen)")
            }
        }
        .alert("Reset pemetaan 10 kondisi GIF?", isPresented: $confirmResetAlert) {
            Button("Batal", role: .cancel) {}
            Button("Reset Bawaan", role: .destructive) {
                store.resetCompanionMappings()
            }
        } message: {
            Text("Semua aturan kondisi motor akan dikembalikan ke pasangan GIF bawaan.")
        }
        .onAppear {
            if store.isConnected && store.companionFirmwareStatus == .unknown {
                Task { await store.probeCompanionFirmware() }
            }
        }
    }

    private var mainContent: some View {
        ZStack(alignment: .bottom) {
            JukenTheme.bg.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 13) {
                    if !embeddedInNavigation {
                        topHeaderBar
                        if !store.isConnected {
                            DisconnectedBanner(onOpenSettings: { showConnectionSheet = true })
                        }
                    }
                    roundScreenPreviewCard
                    displayOrientationAndBrightnessCard
                    displayModeAndTintCard
                    quickReactionsCard
                    conditionMappingCard
                    galleryBrowserCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 34)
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
                Text("Emoticon GIF · GC9A01 240x240")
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

    // MARK: - Preview Layar Bulat GC9A01 + Sinkronisasi

    private var roundScreenPreviewCard: some View {
        let cond = liveCondition
        let activeFile = store.isConnected
            ? store.companionConfig.gifFile(for: cond)
            : store.lastCompanionPreviewGif
        let activeTint: Color = store.companionConfig.tint == .auto
            ? cond.accentColor
            : store.companionConfig.tint.swatchColor
        let statusColor: Color = {
            switch store.companionFirmwareStatus {
            case .supported: return JukenTheme.green
            case .unsupported: return JukenTheme.amber
            case .unknown: return JukenTheme.textSecondary
            }
        }()

        return JukenCard(padding: 12) {
            VStack(spacing: 12) {
                HStack {
                    Label("LAYAR BULAT GC9A01", systemImage: "circle.circle.fill")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.cyan)
                    Spacer()
                    StatusPill(label: store.companionFirmwareStatus.badgeText, color: statusColor)
                }

                HStack(spacing: 14) {
                    // Miniatur layar bulat 240x240
                    ZStack {
                        Circle()
                            .fill(Color(red: 0.02, green: 0.03, blue: 0.06))
                            .overlay(Circle().stroke(activeTint.opacity(0.65), lineWidth: 2.5))

                        // Busur 11 titik LED RPM di sisi atas
                        ForEach(0..<11, id: \.self) { i in
                            let angle = (225.0 + Double(i) * 9.0) * Double.pi / 180.0
                            let litCount = min(11, max(0, (store.live.rpm - 1200) / 900))
                            let dotColor: Color = i < litCount
                                ? (i < 4 ? JukenTheme.green : (i < 8 ? JukenTheme.amber : JukenTheme.red))
                                : JukenTheme.border
                            Circle()
                                .fill(dotColor)
                                .frame(width: 4.5, height: 4.5)
                                .offset(x: CGFloat(cos(angle) * 56.0), y: CGFloat(sin(angle) * 56.0))
                        }

                        VStack(spacing: 4) {
                            Text(store.companionConfig.displayMode.title.uppercased())
                                .font(.system(size: 7.5, weight: .heavy, design: .monospaced))
                                .foregroundColor(activeTint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(activeTint.opacity(0.16))
                                .clipShape(Capsule())

                            Image(systemName: cond.symbolName)
                                .font(.system(size: 28, weight: .bold))
                                .foregroundColor(activeTint)

                            Text(activeFile)
                                .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                                .foregroundColor(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 10)

                            if store.companionConfig.displayMode != .clean {
                                Text("\(store.live.rpm) RPM · \(Int(store.live.eot.rounded()))°C")
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(JukenTheme.textSecondary)
                            }
                        }
                    }
                    .frame(width: 132, height: 132)
                    .rotationEffect(.degrees(Double(store.tftRotation * 90)))
                    .animation(.easeInOut(duration: 0.22), value: store.tftRotation)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("KONDISI AKTIF")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.textMuted)
                        Text(store.isConnected ? cond.title : store.lastCompanionPreviewLabel)
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundColor(JukenTheme.textPrimary)
                        Text("GIF: \(activeFile)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(activeTint)
                        Text("71 GIF koleksi 128×64 siap dipakai di kartu MicroSD ESP32-S3.")
                            .font(.system(size: 10))
                            .foregroundColor(JukenTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await store.syncCompanionConfigToEsp() }
                    } label: {
                        Label(
                            store.isSyncingCompanion ? "MENYINKRONKAN..." : "SINKRON KE ESP32",
                            systemImage: "arrow.triangle.2.circlepath.circle.fill"
                        )
                        .font(.system(size: 11.5, weight: .black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(store.isConnected ? JukenTheme.amber : JukenTheme.surfaceElevated)
                        .foregroundColor(store.isConnected ? .black : JukenTheme.textMuted)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .disabled(!store.isConnected || store.isSyncingCompanion)

                    Button {
                        UIPasteboard.general.string = store.companionConfig.exportMappingJSON()
                        store.showToast("Konfigurasi JSON 10 kondisi GIF disalin ke clipboard")
                    } label: {
                        Label("SALIN JSON", systemImage: "doc.on.clipboard")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(JukenTheme.surfaceElevated)
                            .foregroundColor(JukenTheme.cyan)
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
        }
    }

    // MARK: - Orientasi Putar Layar (0/90/180/270) & Kecerahan GC9A01

    private var displayOrientationAndBrightnessCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("ORIENTASI & KECERAHAN LAYAR", systemImage: "rotate.right.fill")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.cyan)
                    Spacer()
                    Text("\(store.tftRotation * 90)° · \(store.tftBrightness)%")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                }

                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { idx in
                        let selected = store.tftRotation == idx
                        Button {
                            store.setEspDisplayRotation(idx)
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(idx * 90)°")
                                    .font(.system(size: 12, weight: .black, design: .monospaced))
                                Text(idx == 0 ? "Normal" : (idx == 2 ? "Balik" : "Putar"))
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(selected ? JukenTheme.cyan.opacity(0.22) : JukenTheme.surfaceElevated)
                            .foregroundColor(selected ? JukenTheme.cyan : JukenTheme.textSecondary)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(selected ? JukenTheme.cyan : JukenTheme.border, lineWidth: selected ? 1.4 : 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("KECERAHAN BACKLIGHT")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                        Spacer()
                        HStack(spacing: 5) {
                            ForEach([25, 50, 75, 100], id: \.self) { pct in
                                let active = store.tftBrightness == pct
                                Button("\(pct)%") {
                                    store.setEspDisplayBrightness(pct)
                                }
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(active ? JukenTheme.amber : JukenTheme.surfaceElevated)
                                .foregroundColor(active ? .black : JukenTheme.textSecondary)
                                .clipShape(Capsule())
                            }
                        }
                    }

                    Slider(
                        value: Binding(
                            get: { Double(store.tftBrightness) },
                            set: { store.tftBrightness = Int($0.rounded()) }
                        ),
                        in: 10...100,
                        step: 5,
                        onEditingChanged: { editing in
                            if !editing {
                                store.setEspDisplayBrightness(store.tftBrightness, showFeedback: true)
                            }
                        }
                    )
                    .tint(JukenTheme.amber)
                }

                Text("Setelan putar layar dan kecerahan langsung tersimpan di memori NVS ESP32-S3 dan tetap bertahan saat kontak dimatikan.")
                    .font(.system(size: 10))
                    .foregroundColor(JukenTheme.textMuted)
            }
        }
    }

    // MARK: - Mode Tampilan & Warna Tint

    private var displayModeAndTintCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("MODE TAMPILAN LAYAR BULAT")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(JukenTheme.amber)

                LazyVGrid(columns: modeCols, spacing: 8) {
                    ForEach(CompanionDisplayMode.allCases) { mode in
                        let selected = store.companionConfig.displayMode == mode
                        Button {
                            store.setCompanionDisplayMode(mode)
                        } label: {
                            Text(mode.title)
                                .font(.system(size: 11.5, weight: .heavy))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(selected ? JukenTheme.amber.opacity(0.22) : JukenTheme.surfaceElevated)
                                .foregroundColor(selected ? JukenTheme.amber : JukenTheme.textSecondary)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9)
                                        .stroke(selected ? JukenTheme.amber : JukenTheme.border, lineWidth: selected ? 1.4 : 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text(store.companionConfig.displayMode.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textSecondary)

                Divider().background(JukenTheme.border)

                Text("WARNA TINT GIF MONOKROM")
                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                    .foregroundColor(JukenTheme.textSecondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(CompanionTintOption.allCases) { opt in
                            let selected = store.companionConfig.tint == opt
                            Button {
                                store.setCompanionTint(opt)
                            } label: {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(opt.swatchColor)
                                        .frame(width: 9, height: 9)
                                        .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 0.8))
                                    Text(opt.label)
                                        .font(.system(size: 11, weight: .bold))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(selected ? opt.swatchColor.opacity(0.24) : JukenTheme.surfaceElevated)
                                .foregroundColor(selected ? .white : JukenTheme.textSecondary)
                                .overlay(
                                    Capsule().stroke(selected ? opt.swatchColor : JukenTheme.border, lineWidth: selected ? 1.4 : 1)
                                )
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Reaksi Cepat 1 Ketuk

    private var quickReactionsCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("REAKSI CEPAT KE LAYAR BULAT")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.green)
                    Spacer()
                    Text("2.6 dtk")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.textMuted)
                }

                LazyVGrid(columns: reactionCols, spacing: 8) {
                    ForEach(CompanionGifCatalog.quickReactions) { item in
                        Button {
                            store.triggerCompanionGif(item.gifFile, label: "Reaksi: \(item.label)")
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundColor(item.color)
                                Text(item.label)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(JukenTheme.textPrimary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(JukenTheme.surfaceElevated)
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(item.color.opacity(0.35), lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Pemetaan 10 Kondisi Motor ke GIF

    private var conditionMappingCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("ATURAN 10 KONDISI MOTOR KE GIF")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    Spacer()
                    Button("Reset") {
                        confirmResetAlert = true
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(JukenTheme.red)
                }

                VStack(spacing: 7) {
                    ForEach(CompanionConditionId.allCases) { cond in
                        let assigned = store.companionConfig.gifFile(for: cond)
                        HStack(spacing: 8) {
                            Text("\(cond.priority)")
                                .font(.system(size: 10, weight: .black, design: .monospaced))
                                .foregroundColor(cond.accentColor)
                                .frame(width: 22, height: 22)
                                .background(cond.accentColor.opacity(0.16))
                                .clipShape(RoundedRectangle(cornerRadius: 6))

                            VStack(alignment: .leading, spacing: 1) {
                                Text(cond.title)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(JukenTheme.textPrimary)
                                    .lineLimit(1)
                                Text(cond.triggerText)
                                    .font(.system(size: 9.5))
                                    .foregroundColor(JukenTheme.textSecondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            Button {
                                editingCondition = cond
                            } label: {
                                HStack(spacing: 4) {
                                    Text(assigned.replacingOccurrences(of: ".gif", with: ""))
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .foregroundColor(JukenTheme.cyan)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundColor(JukenTheme.textMuted)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(JukenTheme.surfaceElevated)
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(JukenTheme.border, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)

                            Button {
                                store.triggerCompanionGif(assigned, label: "Tes: \(cond.title)")
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.black)
                                    .frame(width: 26, height: 26)
                                    .background(cond.accentColor)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(8)
                        .background(JukenTheme.bg.opacity(0.55))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(JukenTheme.border.opacity(0.75), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
        }
    }

    // MARK: - Galeri 71 GIF Koleksi Lokal

    private var galleryBrowserCard: some View {
        let items = filteredGallery
        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("GALERI 71 GIF KOLEKSI ANDA")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.cyan)
                    Spacer()
                    Text("\(items.count) / \(CompanionGifCatalog.allFiles.count)")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.textSecondary)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundColor(JukenTheme.textMuted)
                    TextField("Cari GIF, misal speed, angry, dasai...", text: $searchText)
                        .font(.system(size: 12.5))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(JukenTheme.textMuted)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(JukenTheme.surfaceElevated)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(CompanionGifCategory.allCases) { cat in
                            let active = selectedCategory == cat
                            Button {
                                selectedCategory = cat
                            } label: {
                                Text(cat.rawValue)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(active ? JukenTheme.amber : JukenTheme.surfaceElevated)
                                    .foregroundColor(active ? .black : JukenTheme.textSecondary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                LazyVGrid(columns: galleryCols, spacing: 7) {
                    ForEach(items) { item in
                        let selected = store.lastCompanionPreviewGif == item.file
                        Button {
                            store.triggerCompanionGif(item.file, label: "Manual: \(item.key)")
                        } label: {
                            VStack(spacing: 3) {
                                Text(item.key)
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(selected ? JukenTheme.amber : JukenTheme.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Text(item.category.rawValue)
                                    .font(.system(size: 9))
                                    .foregroundColor(JukenTheme.textMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 8)
                            .background(selected ? JukenTheme.amber.opacity(0.16) : JukenTheme.surfaceElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(selected ? JukenTheme.amber : JukenTheme.border, lineWidth: selected ? 1.3 : 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - Sheet Pemilih GIF untuk Kondisi Motor

struct CompanionGifPickerSheet: View {
    let condition: CompanionConditionId
    let currentFile: String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var category: CompanionGifCategory = .all

    private var filtered: [CompanionGifItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return CompanionGifCatalog.allItems.filter { item in
            if category != .all && item.category != category { return false }
            if !q.isEmpty && !item.file.lowercased().contains(q) { return false }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(condition.title)
                        .font(.system(size: 14, weight: .heavy))
                        .foregroundColor(condition.accentColor)
                    Text("Pemicu: \(condition.triggerText)")
                        .font(.system(size: 11))
                        .foregroundColor(JukenTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(JukenTheme.textMuted)
                    TextField("Cari nama file GIF...", text: $query)
                        .font(.system(size: 13))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(JukenTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 14)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(CompanionGifCategory.allCases) { cat in
                            let active = category == cat
                            Button {
                                category = cat
                            } label: {
                                Text(cat.rawValue)
                                    .font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(active ? JukenTheme.amber : JukenTheme.surfaceElevated)
                                    .foregroundColor(active ? .black : JukenTheme.textSecondary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                }

                List(filtered) { item in
                    Button {
                        onSelect(item.file)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.file)
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundColor(item.file == currentFile ? JukenTheme.amber : JukenTheme.textPrimary)
                                Text(item.category.rawValue)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(JukenTheme.textSecondary)
                            }
                            Spacer()
                            if item.file == currentFile {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(JukenTheme.amber)
                            }
                        }
                    }
                    .listRowBackground(JukenTheme.surface)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .padding(.top, 10)
            .background(JukenTheme.bg.ignoresSafeArea())
            .navigationTitle("Pilih GIF (71 File)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
