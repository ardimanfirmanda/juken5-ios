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

    @State private var editSpec: NumericEditSpec? = nil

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
        let _ = store.trailRevision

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
        .sheet(item: $editSpec) { spec in
            ManualNumericSheet(spec: spec)
        }
    }

    private func openManualEditForSelection() {
        guard selectedKind.isEditable else {
            store.showToast("Effective Bensin dihitung otomatis dari Base Map dan Fuel Correction")
            return
        }
        guard store.isEditingAllowed else {
            store.showToast("ECU DATA bersifat Read-Only. Salin atau pindah ke FILE DATA dulu.")
            return
        }
        let rRange = normRowRange
        let cRange = normColRange
        let curVal = store.currentMap.cellValue(kind: selectedKind, row: rRange.lowerBound, col: cRange.lowerBound)
        let count = rRange.count * cRange.count
        let sub: String
        if count == 1 {
            sub = "Sel TPS \(JukenAxes.tps[rRange.lowerBound])% @ \(JukenAxes.rpm[cRange.lowerBound]) RPM"
        } else {
            sub = "Blok \(count) sel · TPS \(JukenAxes.tps[rRange.lowerBound])–\(JukenAxes.tps[rRange.upperBound])% @ \(JukenAxes.rpm[cRange.lowerBound])–\(JukenAxes.rpm[cRange.upperBound]) RPM"
        }

        let targetKind = selectedKind
        editSpec = NumericEditSpec(
            title: targetKind.rawValue,
            subtitle: sub,
            unit: targetKind.unit,
            initialValue: curVal,
            minValue: targetKind.minAllowed,
            maxValue: targetKind.maxAllowed,
            decimals: targetKind.decimals
        ) { newVal in
            store.updateCurrentMap { map in
                for rr in rRange {
                    for cc in cRange {
                        map.setCellValue(kind: targetKind, row: rr, col: cc, value: newVal)
                    }
                }
            }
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
            Text("AFR \(JukenTheme.afrText(store.live.afr))")
                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                .foregroundColor(JukenTheme.afrColor(store.live.afr))
            Spacer()
            Text(store.liveMapCell.map { "PW map \(JukenFormat.fixed2($0.pulseMs))ms" } ?? "PW map --")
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

    // MARK: - Tabel Heatmap 2D Berbasis Canvas (Ringan, 1 Draw Teks per Sel, Tap ke-2 Ketik Manual)

    private var mapCanvasGrid: some View {
        let cols = visibleCols
        let totalW = tpsHeaderW + CGFloat(cols) * cellW
        let totalH = rpmHeaderH + CGFloat(JukenAxes.rows) * cellH
        let showTrail = store.showMapTrail && store.trailVisitedCellsCount > 0

        return ScrollView([.horizontal, .vertical]) {
            MapGridCanvas(
                kind: selectedKind,
                cols: cols,
                map: store.currentMap,
                ecuRef: store.compareWithEcu && store.activeSource == .fileData ? store.ecuMap : nil,
                trail: showTrail ? store.trailSnapshot : nil,
                tpsHeaderW: tpsHeaderW, rpmHeaderH: rpmHeaderH, cellW: cellW, cellH: cellH
            )
            .equatable()
            .frame(width: totalW, height: totalH)
            .overlay(alignment: .topLeading) { gridMarkers(cols: cols) }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { pt in
                guard pt.x >= tpsHeaderW, pt.y >= rpmHeaderH else { return }
                let tappedCol = max(0, min(cols - 1, Int((pt.x - tpsHeaderW) / cellW)))
                let tappedRow = max(0, min(JukenAxes.rows - 1, Int((pt.y - rpmHeaderH) / cellH)))
                if blockSelectMode {
                    rowEnd = tappedRow
                    colEnd = tappedCol
                    blockSelectMode = false
                } else if rowStart == tappedRow && rowEnd == tappedRow && colStart == tappedCol && colEnd == tappedCol {
                    // Ketuk kedua pada sel yang sudah terpilih langsung membuka papan ketik angka manual
                    openManualEditForSelection()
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

    /// Penanda yang sering berpindah. Dipisah dari tabel supaya ratusan selnya tidak ikut digambar ulang.
    private func gridMarkers(cols: Int) -> some View {
        let engineRunning = store.isConnected && store.live.rpm >= 300
        let liveR = store.live.activeTpsRow
        let liveC = store.live.activeRpmCol
        let selRows = normRowRange
        let selCols = normColRange
        let selEndCol = min(cols - 1, selCols.upperBound)

        return ZStack(alignment: .topLeading) {
            Color.clear
            if selCols.lowerBound <= selEndCol {
                Rectangle()
                    .stroke(JukenTheme.amber, lineWidth: 2.2)
                    .frame(
                        width: CGFloat(selEndCol - selCols.lowerBound + 1) * cellW - 1,
                        height: CGFloat(selRows.count) * cellH - 1
                    )
                    .offset(
                        x: tpsHeaderW + CGFloat(selCols.lowerBound) * cellW,
                        y: rpmHeaderH + CGFloat(selRows.lowerBound) * cellH
                    )
            }
            if engineRunning {
                liveHeader("\(JukenAxes.tps[liveR])%", size: 10, weight: .heavy, width: tpsHeaderW - 1, height: cellH - 1)
                    .offset(x: 0, y: rpmHeaderH + CGFloat(liveR) * cellH)
                if liveC < cols {
                    let x = tpsHeaderW + CGFloat(liveC) * cellW
                    liveHeader("\(JukenAxes.rpm[liveC])", size: 9, weight: .bold, width: cellW - 1, height: rpmHeaderH - 1)
                        .offset(x: x, y: 0)
                    ZStack {
                        Rectangle().stroke(Color.white, lineWidth: 2.5)
                        Rectangle().inset(by: -2).stroke(JukenTheme.green, lineWidth: 1.8)
                    }
                    .frame(width: cellW + 1, height: cellH + 1)
                    .offset(x: x - 1, y: rpmHeaderH + CGFloat(liveR) * cellH - 1)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func liveHeader(_ text: String, size: CGFloat, weight: Font.Weight, width: CGFloat, height: CGFloat) -> some View {
        Text(text)
            .font(.system(size: size, weight: weight, design: .monospaced))
            .foregroundColor(JukenTheme.green)
            .frame(width: width, height: height)
            .background(JukenTheme.green.opacity(0.30))
            .background(JukenTheme.surfaceElevated)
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
        let canEdit = selectedKind.isEditable && store.isEditingAllowed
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
                HStack(spacing: 8) {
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
                        Text("Duty Inj: \(Int(duty.rounded()))%\(canEdit ? " · Ketuk angka/sel untuk ketik" : "")")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)

                        if multiCount == 1 && selectedCellHits > 0 {
                            if let avgAfr = selectedCellAfr {
                                Text("Jejak: \(selectedCellHits)× dilewati · AFR rata-rata \(JukenFormat.fixed1(avgAfr))")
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

                    EditableValuePill(
                        text: "\(selectedKind.format(curVal)) \(selectedKind.unit)",
                        isEditable: canEdit,
                        fontSize: 13,
                        accent: JukenTheme.textPrimary
                    ) {
                        openManualEditForSelection()
                    }

                    Button {
                        blockSelectMode.toggle()
                        if blockSelectMode {
                            store.showToast("Ketuk sel sudut akhir untuk memilih blok")
                        }
                    } label: {
                        Text(blockSelectMode ? "AKHIR..." : "BLOK")
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 8)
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
                            openManualEditForSelection()
                        } label: {
                            Label("KETIK ANGKA", systemImage: "keyboard")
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
        v.truncatingRemainder(dividingBy: 1.0) == 0 ? "\(Int(v.rounded()))" : String(format: "%g", v)
    }
}

/// Isi tabel tanpa penanda. Equatable: digambar ulang hanya bila nilai map atau jejaknya berubah.
private struct MapGridCanvas: View, Equatable {
    let kind: Map2DKind
    let cols: Int
    let map: JukenMapData
    /// Terisi = tampilkan selisih terhadap map ECU.
    let ecuRef: JukenMapData?
    let trail: MapTrailSnapshot?
    let tpsHeaderW: CGFloat
    let rpmHeaderH: CGFloat
    let cellW: CGFloat
    let cellH: CGFloat

    nonisolated static func == (a: MapGridCanvas, b: MapGridCanvas) -> Bool {
        a.kind == b.kind && a.cols == b.cols && a.trail?.id == b.trail?.id
            && a.map == b.map && a.ecuRef == b.ecuRef
    }

    var body: some View {
        let totalW = tpsHeaderW + CGFloat(cols) * cellW
        let totalH = rpmHeaderH + CGFloat(JukenAxes.rows) * cellH
        Canvas { ctx, _ in
            // Latar dasar tunggal seluruh grid untuk menghemat ratusan operasi fill
            ctx.fill(Path(CGRect(x: 0, y: 0, width: totalW, height: totalH)), with: .color(JukenTheme.bg))
            ctx.fill(
                Path(CGRect(x: tpsHeaderW, y: rpmHeaderH, width: totalW - tpsHeaderW, height: totalH - rpmHeaderH)),
                with: .color(JukenTheme.surface)
            )

            // 1. Pojok kiri atas "TPS"
            let cornerRect = CGRect(x: 0, y: 0, width: tpsHeaderW - 1, height: rpmHeaderH - 1)
            ctx.fill(Path(cornerRect), with: .color(JukenTheme.surfaceElevated))
            ctx.draw(
                Text("TPS").font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundColor(JukenTheme.amber),
                at: CGPoint(x: cornerRect.midX, y: cornerRect.midY)
            )

            // 2. Header Kolom RPM
            for c in 0..<cols {
                let x = tpsHeaderW + CGFloat(c) * cellW
                let rRect = CGRect(x: x, y: 0, width: cellW - 1, height: rpmHeaderH - 1)
                let isVisitedCol = trail?.colVisited[c] ?? false
                ctx.fill(Path(rRect), with: .color(JukenTheme.surfaceElevated))
                if isVisitedCol {
                    let bar = CGRect(x: x, y: rpmHeaderH - 3.5, width: cellW - 1, height: 2.5)
                    ctx.fill(Path(bar), with: .color(JukenTheme.red.opacity(0.85)))
                }
                ctx.draw(
                    Text("\(JukenAxes.rpm[c])")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(isVisitedCol ? .white : JukenTheme.textSecondary),
                    at: CGPoint(x: rRect.midX, y: rRect.midY)
                )
            }

            // 3. Header Baris TPS & Sel Nilai (1 ctx.draw per sel tanpa double-draw)
            for r in 0..<JukenAxes.rows {
                let y = rpmHeaderH + CGFloat(r) * cellH
                let hRect = CGRect(x: 0, y: y, width: tpsHeaderW - 1, height: cellH - 1)
                let isVisitedRow = trail?.rowVisited[r] ?? false
                ctx.fill(Path(hRect), with: .color(JukenTheme.surfaceElevated))
                if isVisitedRow {
                    let bar = CGRect(x: tpsHeaderW - 3.5, y: y, width: 2.5, height: cellH - 1)
                    ctx.fill(Path(bar), with: .color(JukenTheme.red.opacity(0.85)))
                }
                ctx.draw(
                    Text("\(JukenAxes.tps[r])%")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .foregroundColor(isVisitedRow ? .white : JukenTheme.amber),
                    at: CGPoint(x: hRect.midX, y: hRect.midY)
                )

                let rowBase = r * JukenAxes.cols
                for c in 0..<cols {
                    let x = tpsHeaderW + CGFloat(c) * cellW
                    let cRect = CGRect(x: x, y: y, width: cellW - 1, height: cellH - 1)
                    let val = map.cellValue(kind: kind, row: r, col: c)
                    let hits = trail?.hits[rowBase + c] ?? 0
                    let intensity = hits > 0 ? JukenTheme.trailIntensity(hits: hits, maxHits: trail?.maxHits ?? 0) : 0.0

                    if let ecuRef {
                        let refVal = ecuRef.cellValue(kind: kind, row: r, col: c)
                        let diff = val - refVal
                        if abs(diff) >= 0.005 {
                            let bg: Color = diff > 0 ? JukenTheme.green.opacity(0.35) : JukenTheme.red.opacity(0.35)
                            ctx.fill(Path(cRect), with: .color(bg))
                        }
                        if hits > 0 {
                            ctx.fill(Path(cRect), with: .color(JukenTheme.trailFillColor(intensity: intensity).opacity(0.30)))
                            ctx.stroke(Path(cRect.insetBy(dx: 0.8, dy: 0.8)), with: .color(JukenTheme.trailBorderColor(intensity: intensity)), lineWidth: 1.5)
                        }
                        let txt = abs(diff) < 0.005 ? "0" : (diff > 0 ? "+\(kind.format(diff))" : kind.format(diff))
                        ctx.draw(
                            Text(txt)
                                .font(.system(size: hits > 0 ? 10.5 : 10, weight: hits > 0 ? .heavy : .bold, design: .monospaced))
                                .foregroundColor((abs(diff) < 0.005 && hits == 0) ? JukenTheme.textMuted : .white),
                            at: CGPoint(x: cRect.midX, y: cRect.midY)
                        )
                    } else if hits > 0 {
                        ctx.fill(Path(cRect), with: .color(JukenTheme.trailFillColor(intensity: intensity)))
                        ctx.stroke(
                            Path(cRect.insetBy(dx: 0.5, dy: 0.5)),
                            with: .color(JukenTheme.trailBorderColor(intensity: intensity)),
                            lineWidth: 0.9
                        )
                        ctx.draw(
                            Text(kind.format(val))
                                .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                                .foregroundColor(.white),
                            at: CGPoint(x: cRect.midX, y: cRect.midY)
                        )
                    } else {
                        let hmCol = JukenTheme.heatmapColor(kind: kind, value: val)
                        ctx.fill(Path(cRect), with: .color(trail != nil ? hmCol.opacity(0.32) : hmCol))
                        ctx.draw(
                            Text(kind.format(val))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundColor(JukenTheme.textPrimary),
                            at: CGPoint(x: cRect.midX, y: cRect.midY)
                        )
                    }
                }
            }
        }
    }
}
