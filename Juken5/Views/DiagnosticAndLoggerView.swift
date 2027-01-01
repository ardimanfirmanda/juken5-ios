import SwiftUI
import Charts

// MARK: - 1. DIAGNOSTIC SENSOR & MONITOR SERIAL

struct DiagnosticAndSerialView: View {
    @EnvironmentObject private var store: JukenStore

    private let sensorMeta: [(key: String, title: String, icon: String)] = [
        ("tps", "TPS SENSOR", "dial.high.fill"),
        ("eot", "ENGINE TEMP", "thermometer.medium"),
        ("iat", "INTAKE TEMP", "wind"),
        ("map", "MAP SENSOR", "barometer"),
        ("pump", "FUEL PUMP", "fuelpump.fill"),
        ("injector", "INJECTOR", "drop.fill"),
        ("coil", "IGNITION COIL", "bolt.fill"),
        ("choke", "AUTO CHOKE", "fanblades.fill")
    ]

    private let cols = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                JukenCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("INTEGRITAS CRC32 ECU")
                                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                .foregroundColor(JukenTheme.amber)
                            Spacer()
                            StatusPill(label: store.crcVerified ? "CRC VALID" : "BELUM VERIFIKASI", color: store.crcVerified ? JukenTheme.green : JukenTheme.amber)
                        }
                        Text("CRC #B1# (Kalibrasi) : \(JukenBinaryCodec.hexCRC(store.ecuMap.crcB1))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                        Text("CRC #B2# (5 Tabel 2D): \(JukenBinaryCodec.hexCRC(store.ecuMap.crcB2))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                    }
                }

                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(sensorMeta, id: \.key) { item in
                        let st = store.live.sensors[item.key] ?? .notAvailable
                        let col = colorForSensor(st)
                        JukenCard(padding: 10) {
                            HStack(spacing: 10) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(col)
                                    .frame(width: 32, height: 32)
                                    .background(col.opacity(0.15))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(JukenTheme.textSecondary)
                                    Text(st.rawValue)
                                        .font(.system(size: 14, weight: .black, design: .monospaced))
                                        .foregroundColor(col)
                                }
                                Spacer()
                            }
                        }
                    }
                }

                JukenCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("MONITOR PROTOKOL SERIAL (TX / RX)")
                                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                .foregroundColor(JukenTheme.cyan)
                            Spacer()
                            Button("Segarkan 1616") {
                                store.sendCommand("1616")
                            }
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(JukenTheme.amber)
                        }

                        if store.serialTraces.isEmpty {
                            Text("Belum ada lalu lintas paket serial.")
                                .font(.system(size: 11))
                                .foregroundColor(JukenTheme.textMuted)
                                .padding(.vertical, 8)
                        } else {
                            ForEach(store.serialTraces.prefix(25)) { entry in
                                HStack(alignment: .top, spacing: 6) {
                                    Text("[\(entry.time)]")
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundColor(JukenTheme.textMuted)
                                    Text(entry.dir)
                                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                                        .foregroundColor(entry.dir == "TX" ? JukenTheme.amber : JukenTheme.green)
                                    Text(entry.summary)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(JukenTheme.textPrimary)
                                        .lineLimit(2)
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("DIAGNOSTIC")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func colorForSensor(_ s: SensorHealth) -> Color {
        switch s {
        case .ok: return JukenTheme.green
        case .engineOff: return JukenTheme.amber
        case .error: return JukenTheme.red
        case .notAvailable: return JukenTheme.textMuted
        }
    }
}

// MARK: - 2. DATA LOGGER, MODE SAKU ESP32 & AFR HISTORY HEATMAP

struct DataLoggerAndAfrView: View {
    @EnvironmentObject private var store: JukenStore
    @State private var sourceTab = 0 // 0 = iPhone, 1 = ESP32 Mode Saku
    @State private var selectedSession: DataLogSession? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                phoneRecorderCard

                Picker("Sumber Log", selection: $sourceTab) {
                    Text("Log di iPhone (\(store.savedLogs.count))").tag(0)
                    Text("MicroSD ESP32 (\(store.espLogs.count))").tag(1)
                }
                .pickerStyle(.segmented)

                if sourceTab == 0 {
                    iphoneLogsList
                } else {
                    espPocketLogsSection
                }
            }
            .padding(14)
        }
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("DATA LOGGER & AFR")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedSession) { session in
            LogSessionDetailSheet(session: session)
                .equatable()
        }
    }

    private var phoneRecorderCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    StatusPill(
                        label: store.isRecording ? "SEDANG MEREKAM" : "SIAP MEREKAM",
                        color: store.isRecording ? JukenTheme.red : JukenTheme.green
                    )
                    Spacer()
                    Text("\(store.live.rpm) RPM · AFR \(JukenTheme.afrText(store.live.afr))")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                }

                if store.isRecording {
                    Text("\(store.recTitle) · \(store.recSampleCount) sampel · \(String(format: "%.1f dtk", Double(store.recElapsedMs) / 1000.0))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(JukenTheme.textPrimary)
                }

                HStack(spacing: 10) {
                    Button {
                        store.toggleRecording()
                    } label: {
                        Label(store.isRecording ? "STOP & SIMPAN" : "MULAI REKAM DI iPHONE", systemImage: store.isRecording ? "stop.fill" : "record.circle")
                            .font(.system(size: 12, weight: .heavy))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(store.isRecording ? JukenTheme.red : JukenTheme.green)
                            .foregroundColor(store.isRecording ? .white : .black)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }

                    if store.isRecording {
                        Button {
                            store.addLogMarker()
                        } label: {
                            Label("TANDA", systemImage: "flag.fill")
                                .font(.system(size: 12, weight: .bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(JukenTheme.amber)
                                .foregroundColor(.black)
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }
            }
        }
    }

    private var iphoneLogsList: some View {
        VStack(spacing: 10) {
            if store.savedLogs.isEmpty {
                JukenCard {
                    Text("Belum ada sesi rekaman tersimpan di iPhone.")
                        .font(.system(size: 12))
                        .foregroundColor(JukenTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            } else {
                ForEach(store.savedLogs) { session in
                    JukenCard(padding: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(session.title)
                                    .font(.system(size: 13, weight: .heavy))
                                    .foregroundColor(JukenTheme.textPrimary)
                                Spacer()
                                Text("\(session.peakRpm) RPM")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(JukenTheme.amber)
                            }
                            Text(String(format: "%d sampel · %.1f dtk · AFR %@–%@ · EOT max %.1f°C",
                                        session.samples.count,
                                        Double(session.durationMs) / 1000.0,
                                        JukenTheme.afrText(session.minAfr), JukenTheme.afrText(session.maxAfr),
                                        session.peakEot))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(JukenTheme.textSecondary)

                            HStack(spacing: 8) {
                                Button {
                                    selectedSession = session
                                } label: {
                                    Label("GRAFIK & AFR HEATMAP", systemImage: "chart.xyaxis.line")
                                        .font(.system(size: 11, weight: .heavy))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(JukenTheme.cyan.opacity(0.2))
                                        .foregroundColor(JukenTheme.cyan)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }

                                ShareLink(
                                    item: LazyCSVExport.forLog(session),
                                    preview: SharePreview("\(session.title).csv")
                                ) {
                                    Label("CSV", systemImage: "square.and.arrow.up")
                                        .font(.system(size: 11, weight: .bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(JukenTheme.surfaceElevated)
                                        .foregroundColor(JukenTheme.textPrimary)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }

                                Spacer()

                                Button(role: .destructive) {
                                    store.deleteLogSession(session)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 13))
                                        .foregroundColor(JukenTheme.red)
                                        .padding(7)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var espPocketLogsSection: some View {
        VStack(spacing: 10) {
            JukenCard(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("PEREKAM MICRO SD ESP32")
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .foregroundColor(JukenTheme.green)
                        Spacer()
                        StatusPill(
                            label: store.espStatus.recording ? "MEREKAM SD" : "SIAGA",
                            color: store.espStatus.recording ? JukenTheme.red : JukenTheme.green
                        )
                        Button("Segarkan") {
                            store.refreshEspBlackbox()
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(JukenTheme.amber)
                    }

                    if store.espStatus.recording {
                        Text(String(format: "Sesi aktif di ESP32: %d sampel · %.1f dtk",
                                    store.espStatus.currentSamples,
                                    Double(store.espStatus.currentDurationMs) / 1000.0))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.amber)
                    }

                    Toggle(isOn: Binding(
                        get: { store.espStatus.autoRecordOnEngine },
                        set: { store.setEspAutoRecord($0) }
                    )) {
                        Text("Auto-Rekam saat Mesin Hidup (>550 RPM)")
                            .font(.system(size: 12))
                            .foregroundColor(JukenTheme.textPrimary)
                    }
                    .tint(JukenTheme.green)

                    if store.isConnected {
                        HStack(spacing: 8) {
                            if store.espStatus.recording {
                                Button {
                                    store.markEspPocketRecording()
                                } label: {
                                    Label("TANDA SD", systemImage: "flag.fill")
                                        .font(.system(size: 11, weight: .heavy))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(JukenTheme.amber)
                                        .foregroundColor(.black)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }

                                Button {
                                    store.stopEspPocketRecording()
                                } label: {
                                    Label("STOP REKAM MICRO SD", systemImage: "stop.fill")
                                        .font(.system(size: 11, weight: .heavy))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(JukenTheme.red)
                                        .foregroundColor(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            } else {
                                Button {
                                    store.startEspPocketRecording()
                                } label: {
                                    Label("MULAI REKAM DI MICRO SD ESP32", systemImage: "sdcard.fill")
                                        .font(.system(size: 11, weight: .heavy))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(JukenTheme.surfaceElevated)
                                        .foregroundColor(JukenTheme.green)
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.green.opacity(0.45), lineWidth: 1))
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }

                    Text("MicroSD bebas: \(store.espStatus.freeKb / 1024) MB (\(store.espStatus.freeKb) KB) · Terpakai: \(store.espStatus.usedKb) KB")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(JukenTheme.textSecondary)
                }
            }

            if store.espLogs.isEmpty {
                JukenCard {
                    Text(!store.isConnected ? "Belum terhubung ke ESP32. Sambungkan lewat Wi-Fi Only, BT Only, atau Keduanya untuk melihat log MicroSD." : "Belum ada file rekaman CSV di MicroSD ESP32.")
                        .font(.system(size: 11))
                        .foregroundColor(JukenTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            } else {
                ForEach(store.espLogs) { item in
                    JukenCard(padding: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(JukenTheme.textPrimary)
                                Text("\(item.sampleCount) sampel · \(item.peakRpm) RPM")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(JukenTheme.textSecondary)
                            }
                            Spacer()
                            Button {
                                store.pullEspLog(item.id)
                            } label: {
                                Text(store.downloadingEspId == item.id ? "MENGUNDUH..." : "TARIK KE iPHONE")
                                    .font(.system(size: 11, weight: .heavy))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(JukenTheme.green)
                                    .foregroundColor(.black)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .disabled(store.downloadingEspId != nil)

                            Button {
                                store.deleteEspLog(item.id)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(JukenTheme.red)
                                    .padding(6)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Detail Grafik Log & AFR History Heatmap (21 x 41)

/// Tidak memakai store: data live tidak boleh membuat grafik dan heatmap rekaman dihitung ulang terus.
struct LogSessionDetailSheet: View, Equatable {
    @Environment(\.dismiss) private var dismiss
    let session: DataLogSession
    @State private var tab = 0

    nonisolated static func == (a: LogSessionDetailSheet, b: LogSessionDetailSheet) -> Bool {
        a.session.id == b.session.id
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Mode Analisa", selection: $tab) {
                        Text("Grafik Waktu").tag(0)
                        Text("AFR History Heatmap").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if tab == 0 {
                        timeSeriesCharts
                    } else {
                        afrHistoryHeatmap
                    }
                }
                .padding(14)
            }
            .background(JukenTheme.bg.ignoresSafeArea())
            .navigationTitle(session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var timeSeriesCharts: some View {
        let strideStep = max(1, session.samples.count / 220)
        let plotted = stride(from: 0, to: session.samples.count, by: strideStep).map { session.samples[$0] }
        let afrPlotted = plotted.filter { AfrSignal.isValid($0.afr) }
        let hasMap = plotted.contains { ($0.mapKpa ?? 0.0) > 0 }

        return VStack(spacing: 12) {
            JukenCard(padding: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("PUTARAN MESIN (RPM)")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    Chart(plotted) { s in
                        LineMark(x: .value("Detik", Double(s.tMs) / 1000.0), y: .value("RPM", s.rpm))
                            .foregroundStyle(JukenTheme.amber)
                    }
                    .frame(height: 150)
                }
            }

            JukenCard(padding: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AIR FUEL RATIO (AFR) · TARGET POWER 12.8–13.2")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.green)
                    if afrPlotted.isEmpty {
                        Text("AFR tidak terbaca di rekaman ini. Pastikan sensor wideband terpasang dan menyala.")
                            .font(.system(size: 11))
                            .foregroundColor(JukenTheme.textMuted)
                    } else {
                        Chart(afrPlotted) { s in
                            LineMark(x: .value("Detik", Double(s.tMs) / 1000.0), y: .value("AFR", s.afr))
                                .foregroundStyle(JukenTheme.green)
                            RuleMark(y: .value("Target WOT", 13.0))
                                .foregroundStyle(JukenTheme.amber.opacity(0.6))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                        .frame(height: 150)
                    }
                }
            }

            JukenCard(padding: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(hasMap ? "TPS (%) & MAP (kPa)" : "TPS (%)")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.cyan)
                    Chart(plotted) { s in
                        LineMark(
                            x: .value("Detik", Double(s.tMs) / 1000.0),
                            y: .value("Nilai", Double(s.tps)),
                            series: .value("Kanal", "TPS %")
                        )
                        .foregroundStyle(JukenTheme.cyan)

                        if hasMap {
                            LineMark(
                                x: .value("Detik", Double(s.tMs) / 1000.0),
                                y: .value("Nilai", s.mapKpa ?? 0.0),
                                series: .value("Kanal", "MAP kPa")
                            )
                            .foregroundStyle(JukenTheme.purple)
                        }
                    }
                    .frame(height: 140)
                }
            }
        }
    }

    private var afrHistoryHeatmap: some View {
        let cols = 41
        var sum = [Double](repeating: 0, count: JukenAxes.cellCount)
        var cnt = [Int](repeating: 0, count: JukenAxes.cellCount)
        for s in session.samples where s.rpm >= 900 && AfrSignal.isValid(s.afr) {
            let r = JukenAxes.nearestTpsRow(s.tps)
            let c = JukenAxes.nearestRpmCol(s.rpm)
            let idx = r * JukenAxes.cols + c
            sum[idx] += s.afr
            cnt[idx] += 1
        }
        let cellW: CGFloat = 48
        let cellH: CGFloat = 26
        let hdrW: CGFloat = 42
        let hdrH: CGFloat = 24

        return JukenCard(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text("AFR HISTORY PER SEL (TPS × RPM) — Rata-rata AFR terekam")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(JukenTheme.textSecondary)

                ScrollView([.horizontal, .vertical]) {
                    Canvas { ctx, _ in
                        for c in 0..<cols {
                            let rRect = CGRect(x: hdrW + CGFloat(c) * cellW, y: 0, width: cellW - 1, height: hdrH - 1)
                            ctx.fill(Path(rRect), with: .color(JukenTheme.surfaceElevated))
                            ctx.draw(Text("\(JukenAxes.rpm[c])").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(JukenTheme.textSecondary), at: CGPoint(x: rRect.midX, y: rRect.midY))
                        }
                        for r in 0..<JukenAxes.rows {
                            let y = hdrH + CGFloat(r) * cellH
                            let hRect = CGRect(x: 0, y: y, width: hdrW - 1, height: cellH - 1)
                            ctx.fill(Path(hRect), with: .color(JukenTheme.surfaceElevated))
                            ctx.draw(Text("\(JukenAxes.tps[r])%").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(JukenTheme.amber), at: CGPoint(x: hRect.midX, y: hRect.midY))

                            for c in 0..<cols {
                                let idx = r * JukenAxes.cols + c
                                let x = hdrW + CGFloat(c) * cellW
                                let cRect = CGRect(x: x, y: y, width: cellW - 1, height: cellH - 1)
                                if cnt[idx] > 0 {
                                    let avg = sum[idx] / Double(cnt[idx])
                                    ctx.fill(Path(cRect), with: .color(JukenTheme.heatmapColor(kind: .afrTarget, value: avg)))
                                    ctx.draw(Text(String(format: "%.1f", avg)).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(.white), at: CGPoint(x: cRect.midX, y: cRect.midY))
                                } else {
                                    ctx.fill(Path(cRect), with: .color(JukenTheme.surface))
                                    ctx.draw(Text("·").font(.system(size: 10)).foregroundColor(JukenTheme.textMuted), at: CGPoint(x: cRect.midX, y: cRect.midY))
                                }
                            }
                        }
                    }
                    .frame(width: hdrW + CGFloat(cols) * cellW, height: hdrH + CGFloat(JukenAxes.rows) * cellH)
                }
                .frame(height: 430)
            }
        }
    }
}
