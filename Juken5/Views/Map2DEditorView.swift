import SwiftUI
import Charts

struct Map2DEditorView: View {
    @EnvironmentObject private var store: JukenStore
    let initialKind: Map2DKind
    let liveFollowDefault: Bool

    @State private var selectedKind: Map2DKind = .baseMap
    @State private var liveFollow: Bool = false
    @State private var showFull16k: Bool = false
    @State private var showChart: Bool = false
    @State private var blockSelectMode: Bool = false

    @State private var rowStart: Int = 5
    @State private var rowEnd: Int = 5
    @State private var colStart: Int = 8
    @State private var colEnd: Int = 8

    @State private var showSetValuePrompt = false
    @State private var manualValueText = ""

    private let tpsHeaderW: CGFloat = 44
    private let rpmHeaderH: CGFloat = 26
    private let cellW: CGFloat = 50
    private let cellH: CGFloat = 28

    private var visibleCols: Int {
        showFull16k ? JukenAxes.cols : 41 // 41 kolom = 1000..11000 RPM
    }

    private var normRowRange: ClosedRange<Int> {
        min(rowStart, rowEnd)...max(rowStart, rowEnd)
    }

    private var normColRange: ClosedRange<Int> {
        min(colStart, colEnd)...max(colStart, colEnd)
    }

    var body: some View {
        VStack(spacing: 8) {
            topToolbar
            if liveFollow {
                liveTelemetryBanner
            }
            if store.showMapTrail && store.trailVisitedCellsCount > 0 {
                trailLegendBar
            }
            if showChart {
                rpmCurveChart
            }
            mapCanvasGrid
            bottomInspectorAndEditor
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle(liveFollow ? "MAPPING LIVE" : selectedKind.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            selectedKind = initialKind
            liveFollow = liveFollowDefault
        }
        .alert("Set Nilai Sel", isPresented: $showSetValuePrompt) {
            TextField("Nilai (\(selectedKind.unit))", text: $manualValueText)
                .keyboardType(.numbersAndPunctuation)
            Button("Batal", role: .cancel) {}
            Button("Terapkan") {
                if let val = Double(manualValueText.replacingOccurrences(of: ",", with: ".")) {
                    store.updateCurrentMap { map in
                        for r in normRowRange {
                            for c in normColRange {
                                map.setCellValue(kind: selectedKind, row: r, col: c, value: val)
                            }
                        }
                    }
                }
            }
        } message: {
            Text("Masukkan nilai baru untuk blok TPS \(JukenAxes.tps[normRowRange.lowerBound])–\(JukenAxes.tps[normRowRange.upperBound])% @ \(JukenAxes.rpm[normColRange.lowerBound])–\(JukenAxes.rpm[normColRange.upperBound]) RPM")
        }
    }

    // MARK: - Toolbar Atas

    private var topToolbar: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach([Map2DKind.baseMap, .fuelCorrection, .ignitionTiming, .injectorTiming, .effectivePulse]) { kind in
                        Button {
                            selectedKind = kind
                        } label: {
                            Text(kind.rawValue)
                                .font(.system(size: 11, weight: .heavy))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(selectedKind == kind ? JukenTheme.amber : JukenTheme.surface)
                                .foregroundColor(selectedKind == kind ? .black : JukenTheme.textSecondary)
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Picker("Sumber", selection: $store.activeSource) {
                    Text("ECU").tag(MapSource.ecuData)
                    Text("FILE").tag(MapSource.fileData)
                }
                .pickerStyle(.segmented)
                .frame(width: 106)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chipToggle("LIVE", active: liveFollow, color: JukenTheme.green) {
                            liveFollow.toggle()
                        }
                        chipToggle("JEJAK", active: store.showMapTrail, color: JukenTheme.red) {
                            store.showMapTrail.toggle()
                        }
                        if store.trailVisitedCellsCount > 0 {
                            chipToggle("RESET", active: false, color: JukenTheme.red) {
                                store.resetTrailHistory()
                            }
                        }
                        chipToggle("KURVA", active: showChart, color: JukenTheme.cyan) {
                            showChart.toggle()
                        }
                        chipToggle("SELISIH", active: store.compareWithEcu, color: JukenTheme.purple) {
                            store.compareWithEcu.toggle()
                        }
                        chipToggle(showFull16k ? "16K" : "11K", active: showFull16k, color: JukenTheme.amber) {
                            showFull16k.toggle()
                        }
                    }
                }
            }
        }
    }

    private func chipToggle(_ label: String, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(active ? color.opacity(0.22) : JukenTheme.surface)
                .foregroundColor(active ? color : JukenTheme.textSecondary)
                .overlay(Capsule().stroke(active ? color : JukenTheme.border, lineWidth: 1))
                .clipShape(Capsule())
        }
    }

    private var liveTelemetryBanner: some View {
        HStack(spacing: 12) {
            Label("\(store.live.rpm) RPM", systemImage: "scope")
                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                .foregroundColor(JukenTheme.green)
            Text("TPS \(store.live.tps)%")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(JukenTheme.cyan)
            Text(store.live.afr > 0 ? String(format: "AFR %.1f", store.live.afr) : "AFR --")
                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                .foregroundColor(store.live.afr > 0 ? JukenTheme.afrColor(store.live.afr) : JukenTheme.textMuted)
            Spacer()
            Text(String(format: "PW %.2fms", store.live.injPulseMs))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(JukenTheme.amber)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(JukenTheme.surface)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.green.opacity(0.45), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var trailLegendBar: some View {
        HStack(spacing: 8) {
            Text("JEJAK")
                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                .foregroundColor(JukenTheme.red)

            Text("Jarang")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(JukenTheme.textSecondary)

            LinearGradient(
                colors: [
                    JukenTheme.trailFillColor(intensity: 0.05),
                    JukenTheme.trailFillColor(intensity: 0.50),
                    JukenTheme.trailFillColor(intensity: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 58, height: 8)
            .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.6))
            .clipShape(Capsule())

            Text("Sering")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(JukenTheme.textSecondary)

            Spacer(minLength: 4)

            Text("\(store.trailVisitedCellsCount) sel · max \(store.trailMaxCellHits)×")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(JukenTheme.textPrimary)

            Button("Reset") {
                store.resetTrailHistory()
            }
            .font(.system(size: 9, weight: .heavy, design: .monospaced))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(JukenTheme.red.opacity(0.20))
            .foregroundColor(JukenTheme.red)
            .overlay(Capsule().stroke(JukenTheme.red.opacity(0.55), lineWidth: 0.8))
            .clipShape(Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(JukenTheme.surface)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.red.opacity(0.35), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Grafik Kurva 2D (SwiftCharts) untuk Baris TPS Terpilih

    private var rpmCurveChart: some View {
        let activeRow = liveFollow ? store.live.activeTpsRow : normRowRange.lowerBound
        let map = store.currentMap
        let points: [(rpm: Int, val: Double)] = (0..<visibleCols).map { c in
            (JukenAxes.rpm[c], map.cellValue(kind: selectedKind, row: activeRow, col: c))
        }

        return JukenCard(padding: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Kurva TPS \(JukenAxes.tps[activeRow])% (\(selectedKind.unit))")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.cyan)
                    Spacer()
                    if liveFollow {
                        Text("RPM Aktual: \(store.live.rpm)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.green)
                    }
                }
                Chart {
                    ForEach(points, id: \.rpm) { pt in
                        LineMark(
                            x: .value("RPM", pt.rpm),
                            y: .value("Nilai", pt.val)
                        )
                        .foregroundStyle(JukenTheme.cyan)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    if liveFollow && store.live.rpm >= 1000 {
                        RuleMark(x: .value("Live RPM", store.live.rpm))
                            .foregroundStyle(JukenTheme.green)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                }
                .frame(height: 110)
            }
        }
    }

    // MARK: - Tabel Heatmap 2D Berbasis Canvas (120 FPS + Jejak Merah Gradasi)

    private var mapCanvasGrid: some View {
        let cols = visibleCols
        let totalW = tpsHeaderW + CGFloat(cols) * cellW
        let totalH = rpmHeaderH + CGFloat(JukenAxes.rows) * cellH
        let map = store.currentMap
        let ecuRef = store.ecuMap
        let showDelta = store.compareWithEcu && store.activeSource == .fileData
        let showTrail = store.showMapTrail
        let hasAnyTrail = showTrail && store.trailVisitedCellsCount > 0
        let trailHits = store.trailCellHits
        let trailMax = store.trailMaxCellHits
        let rowVisited = store.trailRowVisited
        let colVisited = store.trailColVisited
        let engineRunning = store.isConnected && store.live.rpm >= 300
        let showLiveCursor = engineRunning || liveFollow
        let liveR = store.live.activeTpsRow
        let liveC = store.live.activeRpmCol
        let selRows = normRowRange
        let selCols = normColRange

        return ScrollView([.horizontal, .vertical]) {
            Canvas { ctx, _ in
                // 1. Pojok kiri atas "TPS"
                let cornerRect = CGRect(x: 0, y: 0, width: tpsHeaderW, height: rpmHeaderH)
                ctx.fill(Path(cornerRect), with: .color(JukenTheme.surfaceElevated))
                ctx.draw(
                    Text("TPS").font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundColor(JukenTheme.amber),
                    at: CGPoint(x: cornerRect.midX, y: cornerRect.midY)
                )

                // 2. Header Kolom RPM
                for c in 0..<cols {
                    let x = tpsHeaderW + CGFloat(c) * cellW
                    let rRect = CGRect(x: x, y: 0, width: cellW - 1, height: rpmHeaderH - 1)
                    let isLiveCol = showLiveCursor && engineRunning && c == liveC
                    let isVisitedCol = hasAnyTrail && colVisited[c]
                    ctx.fill(Path(rRect), with: .color(isLiveCol ? JukenTheme.green.opacity(0.30) : JukenTheme.surfaceElevated))
                    if isVisitedCol && !isLiveCol {
                        let bar = CGRect(x: x, y: rpmHeaderH - 3.5, width: cellW - 1, height: 2.5)
                        ctx.fill(Path(bar), with: .color(JukenTheme.red.opacity(0.85)))
                    }
                    ctx.draw(
                        Text("\(JukenAxes.rpm[c])")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(isLiveCol ? JukenTheme.green : (isVisitedCol ? .white : JukenTheme.textSecondary)),
                        at: CGPoint(x: rRect.midX, y: rRect.midY)
                    )
                }

                // 3. Header Baris TPS & Sel Nilai
                for r in 0..<JukenAxes.rows {
                    let y = rpmHeaderH + CGFloat(r) * cellH
                    let hRect = CGRect(x: 0, y: y, width: tpsHeaderW - 1, height: cellH - 1)
                    let isLiveRow = showLiveCursor && engineRunning && r == liveR
                    let isVisitedRow = hasAnyTrail && rowVisited[r]
                    ctx.fill(Path(hRect), with: .color(isLiveRow ? JukenTheme.green.opacity(0.30) : JukenTheme.surfaceElevated))
                    if isVisitedRow && !isLiveRow {
                        let bar = CGRect(x: tpsHeaderW - 3.5, y: y, width: 2.5, height: cellH - 1)
                        ctx.fill(Path(bar), with: .color(JukenTheme.red.opacity(0.85)))
                    }
                    ctx.draw(
                        Text("\(JukenAxes.tps[r])%")
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .foregroundColor(isLiveRow ? JukenTheme.green : (isVisitedRow ? .white : JukenTheme.amber)),
                        at: CGPoint(x: hRect.midX, y: hRect.midY)
                    )

                    let rowBase = r * JukenAxes.cols
                    for c in 0..<cols {
                        let x = tpsHeaderW + CGFloat(c) * cellW
                        let cRect = CGRect(x: x, y: y, width: cellW - 1, height: cellH - 1)
                        let val = map.cellValue(kind: selectedKind, row: r, col: c)
                        let hits = showTrail ? trailHits[rowBase + c] : 0
                        let intensity = hits > 0 ? JukenTheme.trailIntensity(hits: hits, maxHits: trailMax) : 0.0

                        if showDelta {
                            let refVal = ecuRef.cellValue(kind: selectedKind, row: r, col: c)
                            let diff = val - refVal
                            let bg: Color = abs(diff) < 0.005
                                ? JukenTheme.surface
                                : (diff > 0 ? JukenTheme.green.opacity(0.35) : JukenTheme.red.opacity(0.35))
                            ctx.fill(Path(cRect), with: .color(bg))
                            if hits > 0 {
                                ctx.fill(Path(cRect), with: .color(JukenTheme.trailFillColor(intensity: intensity).opacity(0.32)))
                                ctx.stroke(Path(cRect.insetBy(dx: 0.9, dy: 0.9)), with: .color(JukenTheme.trailBorderColor(intensity: intensity)), lineWidth: 1.6)
                            }
                            let txt = abs(diff) < 0.005 ? "0" : (diff > 0 ? "+\(selectedKind.format(diff))" : selectedKind.format(diff))
                            if hits > 0 {
                                ctx.draw(
                                    Text(txt)
                                        .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                                        .foregroundColor(Color.black.opacity(0.65)),
                                    at: CGPoint(x: cRect.midX, y: cRect.midY + 0.8)
                                )
                            }
                            ctx.draw(
                                Text(txt)
                                    .font(.system(size: hits > 0 ? 10.5 : 10, weight: hits > 0 ? .heavy : .bold, design: .monospaced))
                                    .foregroundColor((abs(diff) < 0.005 && hits == 0) ? JukenTheme.textMuted : .white),
                                at: CGPoint(x: cRect.midX, y: cRect.midY)
                            )
                        } else if hits > 0 {
                            // Sel yang pernah dilewati: gradasi merah berkontras tinggi + bayangan halus agar angka tetap sangat jelas
                            ctx.fill(Path(cRect), with: .color(JukenTheme.trailFillColor(intensity: intensity)))
                            ctx.stroke(
                                Path(cRect.insetBy(dx: 0.5, dy: 0.5)),
                                with: .color(JukenTheme.trailBorderColor(intensity: intensity)),
                                lineWidth: 0.9
                            )
                            let label = selectedKind.format(val)
                            ctx.draw(
                                Text(label)
                                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                                    .foregroundColor(Color.black.opacity(0.65)),
                                at: CGPoint(x: cRect.midX, y: cRect.midY + 0.8)
                            )
                            ctx.draw(
                                Text(label)
                                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                                    .foregroundColor(.white),
                                at: CGPoint(x: cRect.midX, y: cRect.midY)
                            )
                        } else {
                            // Saat ada jejak merah aktif, redam sedikit heatmap sel belum dilewati agar jejak merah tidak tertukar warna coklat/oranye
                            if hasAnyTrail {
                                ctx.fill(Path(cRect), with: .color(JukenTheme.surface))
                                ctx.fill(Path(cRect), with: .color(JukenTheme.heatmapColor(kind: selectedKind, value: val).opacity(0.32)))
                            } else {
                                ctx.fill(Path(cRect), with: .color(JukenTheme.heatmapColor(kind: selectedKind, value: val)))
                            }
                            ctx.draw(
                                Text(selectedKind.format(val))
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundColor(JukenTheme.textPrimary),
                                at: CGPoint(x: cRect.midX, y: cRect.midY)
                            )
                        }
                    }
                }

                // 4. Bingkai Blok Pilihan Pengguna
                let clampedEndCol = min(cols - 1, selCols.upperBound)
                if selCols.lowerBound <= clampedEndCol {
                    let sx = tpsHeaderW + CGFloat(selCols.lowerBound) * cellW
                    let sy = rpmHeaderH + CGFloat(selRows.lowerBound) * cellH
                    let sw = CGFloat(clampedEndCol - selCols.lowerBound + 1) * cellW - 1
                    let sh = CGFloat(selRows.count) * cellH - 1
                    let selRect = CGRect(x: sx, y: sy, width: sw, height: sh)
                    ctx.stroke(Path(selRect), with: .color(JukenTheme.amber), lineWidth: 2.2)
                }

                // 5. Crosshair Sel Aktif Mesin (Live) — kontras putih + hijau agar jelas di atas jejak merah
                if showLiveCursor && engineRunning && liveC < cols {
                    let lx = tpsHeaderW + CGFloat(liveC) * cellW
                    let ly = rpmHeaderH + CGFloat(liveR) * cellH
                    let lRect = CGRect(x: lx - 1, y: ly - 1, width: cellW + 1, height: cellH + 1)
                    ctx.stroke(Path(lRect), with: .color(Color.white), lineWidth: 2.5)
                    ctx.stroke(Path(lRect.insetBy(dx: -2, dy: -2)), with: .color(JukenTheme.green), lineWidth: 1.8)
                }
            }
            .frame(width: totalW, height: totalH)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { pt in
                guard pt.x >= tpsHeaderW, pt.y >= rpmHeaderH else { return }
                let tappedCol = max(0, min(cols - 1, Int((pt.x - tpsHeaderW) / cellW)))
                let tappedRow = max(0, min(JukenAxes.rows - 1, Int((pt.y - rpmHeaderH) / cellH)))
                if blockSelectMode {
                    rowEnd = tappedRow
                    colEnd = tappedCol
                    blockSelectMode = false
                } else {
                    rowStart = tappedRow
                    rowEnd = tappedRow
                    colStart = tappedCol
                    colEnd = tappedCol
                }
            }
        }
        .background(JukenTheme.surface)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(JukenTheme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Panel Inspeksi & Edit Sel Bawah

    private var bottomInspectorAndEditor: some View {
        let r = normRowRange.lowerBound
        let c = normColRange.lowerBound
        let curVal = store.currentMap.cellValue(kind: selectedKind, row: r, col: c)
        let duty = store.currentMap.dutyCyclePct(row: r, col: c)
        let multiCount = normRowRange.count * normColRange.count
        let selectedCellHits = store.trailHits(row: r, col: c)
        let selectedCellAfr = store.trailAverageAfr(row: r, col: c)
        let blockHits: Int = {
            guard multiCount > 1 else { return selectedCellHits }
            var total = 0
            for rr in normRowRange {
                for cc in normColRange {
                    total += store.trailHits(row: rr, col: cc)
                }
            }
            return total
        }()

        return JukenCard(padding: 10) {
            VStack(spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if multiCount == 1 {
                            Text("TPS \(JukenAxes.tps[r])% @ \(JukenAxes.rpm[c]) RPM")
                                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                .foregroundColor(JukenTheme.amber)
                        } else {
                            Text("BLOK \(multiCount) SEL · TPS \(JukenAxes.tps[normRowRange.lowerBound])–\(JukenAxes.tps[normRowRange.upperBound])% @ \(JukenAxes.rpm[normColRange.lowerBound])–\(JukenAxes.rpm[normColRange.upperBound])")
                                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                .foregroundColor(JukenTheme.amber)
                                .lineLimit(1)
                        }
                        Text("Nilai: \(selectedKind.format(curVal)) \(selectedKind.unit) · Duty Inj: \(String(format: "%.0f%%", duty))")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)

                        if multiCount == 1 && selectedCellHits > 0 {
                            if let avgAfr = selectedCellAfr {
                                Text(String(format: "Jejak: %d× dilewati · AFR rata-rata %.1f", selectedCellHits, avgAfr))
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(JukenTheme.red)
                            } else {
                                Text("Jejak: \(selectedCellHits)× dilewati")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(JukenTheme.red)
                            }
                        } else if multiCount > 1 && blockHits > 0 {
                            Text("Jejak blok: \(blockHits)× dilewati")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(JukenTheme.red)
                        }
                    }
                    Spacer()

                    Button {
                        blockSelectMode.toggle()
                        if blockSelectMode {
                            store.showToast("Ketuk sel sudut akhir untuk memilih blok")
                        }
                    } label: {
                        Text(blockSelectMode ? "KETUK AKHIR..." : "PILIH BLOK")
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(blockSelectMode ? JukenTheme.amber : JukenTheme.surfaceElevated)
                            .foregroundColor(blockSelectMode ? .black : JukenTheme.textPrimary)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }

                if !selectedKind.isEditable {
                    Text("Tabel ini hasil kalkulasi otomatis dari Base Map × (1 + Fuel Correction%).")
                        .font(.system(size: 11))
                        .foregroundColor(JukenTheme.textSecondary)
                } else if store.activeSource == .ecuData {
                    HStack {
                        Image(systemName: "lock.fill")
                            .foregroundColor(JukenTheme.cyan)
                        Text("ECU DATA bersifat Read-Only.")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(JukenTheme.textSecondary)
                        Spacer()
                        Button("Salin & Edit di FILE") {
                            store.copyEcuToFileData()
                        }
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(JukenTheme.amber)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                    }
                } else {
                    HStack(spacing: 6) {
                        stepBtn("-\(cleanNum(selectedKind.stepLarge))", delta: -selectedKind.stepLarge, color: JukenTheme.cyan)
                        stepBtn("-\(cleanNum(selectedKind.stepSmall))", delta: -selectedKind.stepSmall, color: JukenTheme.cyan)

                        Button {
                            manualValueText = selectedKind.format(curVal)
                            showSetValuePrompt = true
                        } label: {
                            Text("SET NILAI")
                                .font(.system(size: 11, weight: .heavy))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(JukenTheme.amber)
                                .foregroundColor(.black)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }

                        stepBtn("+\(cleanNum(selectedKind.stepSmall))", delta: selectedKind.stepSmall, color: JukenTheme.green)
                        stepBtn("+\(cleanNum(selectedKind.stepLarge))", delta: selectedKind.stepLarge, color: JukenTheme.green)
                    }
                }
            }
        }
    }

    private func stepBtn(_ title: String, delta: Double, color: Color) -> some View {
        Button {
            store.updateCurrentMap { map in
                map.adjustCells(kind: selectedKind, rows: normRowRange, cols: normColRange, delta: delta)
            }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                .frame(minWidth: 46)
                .padding(.vertical, 8)
                .background(color.opacity(0.18))
                .foregroundColor(color)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(color.opacity(0.45), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func cleanNum(_ v: Double) -> String {
        v.truncatingRemainder(dividingBy: 1.0) == 0 ? String(format: "%.0f", v) : String(format: "%g", v)
    }
}
