import SwiftUI
import Charts

/// GPS dyno: tenaga roda dari GPS + sensor gerak iPhone, dengan RPM dan gas dari ECU.
struct DynoView: View {
    @EnvironmentObject private var store: JukenStore
    @StateObject private var recorder = DynoRecorder()

    @AppStorage("dyno_bike_kg") private var bikeKg: Double = DynoConfig().bikeKg
    @AppStorage("dyno_rider_kg") private var riderKg: Double = DynoConfig().riderKg
    @AppStorage("dyno_cda") private var cda: Double = DynoConfig().cda
    @AppStorage("dyno_roller_g") private var rollerGram: Double = 0
    @AppStorage("dyno_main_spring") private var mainSpringRpm: Double = 0
    @AppStorage("dyno_clutch_spring") private var clutchSpringRpm: Double = 0
    @AppStorage("dyno_target_rpm") private var targetRpm: Double = 0
    @AppStorage("dyno_setup") private var setupName: String = "Setelan 1"

    @State private var editSpec: NumericEditSpec?
    @FocusState private var nameFocused: Bool

    private var config: DynoConfig { DynoConfig(bikeKg: bikeKg, riderKg: riderKg, cda: cda) }

    private var cvt: DynoCvt {
        DynoCvt(rollerGram: rollerGram, mainSpringRpm: mainSpringRpm, clutchSpringRpm: clutchSpringRpm)
    }

    /// Nama ini sudah dipakai dengan CVT lain, jadi rata-ratanya akan tercampur.
    private var cvtConflict: Bool {
        recorder.pulls.contains { $0.setup == cleanSetup && $0.cvt != nil && $0.cvt != cvt }
    }

    private var limiterRpm: Double? {
        store.hasLoadedEcuMap && store.ecuMap.limiterRpm > 0 ? Double(store.ecuMap.limiterRpm) : nil
    }

    private var cleanSetup: String {
        let s = setupName.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "Tanpa nama" : s
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !store.isConnected {
                    Text("Sambungkan ke ESP32 dulu. Gas dan RPM dari ECU dipakai untuk memulai tarikan otomatis.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(JukenTheme.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                liveCard
                DynoLiveChart(trace: recorder.trace, pulling: recorder.live.pulling, last: recorder.pulls.first)
                    .equatable()
                setupCard
                if !recorder.armed {
                    DynoResultsView(
                        pulls: recorder.pulls, lastPullId: recorder.lastPullId,
                        targetRpm: targetRpm, limiterRpm: limiterRpm, onDelete: recorder.delete
                    )
                        .equatable()
                }
                noteCard
            }
            .padding(14)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("GPS DYNO")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editSpec) { spec in
            ManualNumericSheet(spec: spec)
        }
        .onAppear {
            store.onLiveSample = { [weak recorder = recorder] sample in recorder?.onEcu(sample) }
            recorder.startSensors()
        }
        .onDisappear {
            store.onLiveSample = nil
            recorder.stopSensors()
        }
        .onChange(of: store.isConnected) { connected in
            if !connected { recorder.disarm() }
        }
    }

    // MARK: Live

    private var liveCard: some View {
        JukenCard(padding: 14) {
            VStack(spacing: 10) {
                HStack {
                    StatusPill(label: stateLabel.text, color: stateLabel.color)
                    Spacer()
                    StatusPill(label: gpsLabel.text, color: gpsLabel.color)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(hpText(recorder.live.hp))
                        .font(.system(size: 84, weight: .black, design: .monospaced))
                        .foregroundColor(recorder.live.hp == nil ? JukenTheme.textMuted : JukenTheme.green)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text("HP")
                        .font(.system(size: 22, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.textSecondary)
                }

                HStack(spacing: 0) {
                    metric("KM/JAM", recorder.live.speedKmh.map { "\(Int($0.rounded()))" } ?? "--", JukenTheme.textPrimary)
                    metric("RPM", store.isConnected ? "\(store.live.rpm)" : "--", JukenTheme.amber)
                    metric("GAS", store.isConnected ? "\(store.live.tps)%" : "--", JukenTheme.cyan)
                }

                if let message = recorder.message {
                    Text(message)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(JukenTheme.amber)
                        .multilineTextAlignment(.center)
                }
                if recorder.gpsState == .denied {
                    Text("Izin lokasi ditolak. Buka Pengaturan iPhone > Alt Juken+ > Lokasi, pilih Saat Digunakan.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(JukenTheme.red)
                        .multilineTextAlignment(.center)
                } else if recorder.gpsState == .reduced {
                    Text("Aktifkan Lokasi Akurat untuk Alt Juken+ di Pengaturan iPhone.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(JukenTheme.red)
                        .multilineTextAlignment(.center)
                }

                if recorder.gpsState == .searching {
                    Text("Belum dapat sinyal. Coba di luar ruangan dengan langit terbuka dan tunggu sekitar 1 menit.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(JukenTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }

                Button {
                    nameFocused = false
                    if recorder.armed {
                        recorder.disarm()
                    } else {
                        recorder.arm(setup: cleanSetup, config: config, cvt: cvt)
                    }
                } label: {
                    Text(recorder.armed ? "SELESAI" : "SIAP")
                        .font(.system(size: 17, weight: .black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(armButtonColor)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(!canArm && !recorder.armed)
            }
        }
    }

    private var canArm: Bool {
        store.isConnected && recorder.gpsState != .denied && recorder.gpsState != .reduced
    }

    private var armButtonColor: Color {
        if recorder.armed { return JukenTheme.red }
        return canArm ? JukenTheme.green : JukenTheme.textMuted
    }

    private var stateLabel: (text: String, color: Color) {
        if recorder.live.pulling {
            return ("TARIKAN \(JukenFormat.fixed1(recorder.live.elapsed)) dtk", JukenTheme.red)
        }
        return recorder.armed ? ("MENUNGGU GAS PENUH", JukenTheme.green) : ("BELUM SIAP", JukenTheme.textSecondary)
    }

    private var gpsLabel: (text: String, color: Color) {
        switch recorder.gpsState {
        case .ready: return ("GPS OK", JukenTheme.green)
        case .standby: return ("GPS OK · DIAM", JukenTheme.green)
        case .searching: return ("MENCARI GPS", JukenTheme.amber)
        case .denied, .reduced: return ("GPS DITOLAK", JukenTheme.red)
        }
    }

    // MARK: Pengaturan

    private var setupCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                cardTitle("SETELAN YANG DITES")
                HStack(spacing: 8) {
                    TextField("Contoh: Map Asli, Roller 10g", text: $setupName)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(JukenTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(JukenTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    if !recorder.pulls.isEmpty {
                        Menu {
                            ForEach(dynoSetups(recorder.pulls), id: \.self) { name in
                                Button(name) { useSetup(name) }
                            }
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(JukenTheme.cyan)
                                .padding(8)
                        }
                    }
                }
                valueRow("Berat motor + bensin", bikeKg, "kg", min: 60, max: 300, decimals: 0) { bikeKg = $0 }
                valueRow("Berat rider + barang", riderKg, "kg", min: 30, max: 250, decimals: 0) { riderKg = $0 }
                valueRow("Hambatan angin (CdA)", cda, "m²", min: 0.3, max: 1.2, decimals: 2) { cda = $0 }

                cardTitle("CVT (UNTUK SARAN ROLLER DAN PER)")
                valueRow("Berat 1 roller", rollerGram, "g", min: 0, max: 30, decimals: 1, zeroMeansEmpty: true) { rollerGram = $0 }
                valueRow("Per CVT", mainSpringRpm, "rpm", min: 0, max: 5000, decimals: 0, zeroMeansEmpty: true) { mainSpringRpm = $0 }
                valueRow("Per kampas ganda", clutchSpringRpm, "rpm", min: 0, max: 5000, decimals: 0, zeroMeansEmpty: true) { clutchSpringRpm = $0 }
                valueRow("Target RPM (boleh kosong)", targetRpm, "rpm", min: 0, max: 14000, decimals: 0, zeroMeansEmpty: true) { targetRpm = $0 }
                if cvtConflict {
                    Text("Nama \"\(cleanSetup)\" sudah dipakai dengan setelan CVT lain. Ganti namanya, misalnya \"Roller 11g\", supaya hasilnya tidak tercampur.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(JukenTheme.amber)
                }
            }
            .disabled(recorder.armed)
            .opacity(recorder.armed ? 0.5 : 1)
        }
    }

    private func valueRow(
        _ title: String, _ value: Double, _ unit: String,
        min: Double, max: Double, decimals: Int, zeroMeansEmpty: Bool = false, commit: @escaping (Double) -> Void
    ) -> some View {
        let number: String
        switch decimals {
        case 0: number = "\(Int(value.rounded()))"
        case 1: number = JukenFormat.fixed1(value)
        default: number = JukenFormat.fixed2(value)
        }
        let text = zeroMeansEmpty && value <= 0 ? "Isi" : "\(number) \(unit)"
        return HStack {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(JukenTheme.textSecondary)
            Spacer()
            EditableValuePill(text: text, isEditable: true) {
                editSpec = NumericEditSpec(
                    title: title, subtitle: zeroMeansEmpty ? "Isi 0 untuk mengosongkan" : "", unit: unit, initialValue: value,
                    minValue: min, maxValue: max, decimals: decimals, onCommit: commit
                )
            }
        }
    }

    /// Memilih setelan lama sekaligus memuat CVT yang dipakai waktu itu.
    private func useSetup(_ name: String) {
        setupName = name
        guard let old = recorder.pulls.first(where: { $0.setup == name && $0.cvt != nil })?.cvt else { return }
        rollerGram = old.rollerGram
        mainSpringRpm = old.mainSpringRpm
        clutchSpringRpm = old.clutchSpringRpm
    }

    private var noteCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                cardTitle("CARA PAKAI")
                Text("Pasang iPhone kuat di motor. Tekan SIAP saat berhenti, lalu buka gas penuh minimal 3 detik di jalan lurus dan datar. Tarikan direkam sendiri dan berhenti saat gas ditutup, jadi beberapa tarikan bisa dilakukan tanpa menyentuh HP.")
                Text("Ulangi ke arah sebaliknya dengan nama setelan yang sama supaya pengaruh tanjakan dan angin saling mengurangi.")
                Text("Lakukan di tempat tertutup atau jalan yang benar-benar sepi, dan lihat hasilnya setelah berhenti. Angka HP adalah perkiraan; paling berguna untuk membandingkan dua setelan.")
            }
            .font(.system(size: 12))
            .foregroundColor(JukenTheme.textSecondary)
        }
    }
}

/// Grafik yang selalu tampil: bergerak langsung saat tarikan, lalu berganti ke hasil akhir tarikan terakhir.
private struct DynoLiveChart: View, Equatable {
    let trace: [DynoCurvePoint]
    let pulling: Bool
    let last: DynoPull?

    nonisolated static func == (a: DynoLiveChart, b: DynoLiveChart) -> Bool {
        a.pulling == b.pulling && a.last?.id == b.last?.id && a.trace == b.trace
    }

    private var showsTrace: Bool { pulling || !trace.isEmpty }

    private var title: String {
        if pulling { return "GRAFIK LANGSUNG" }
        if showsTrace { return "GRAFIK SEMENTARA" }
        return last.map { "GRAFIK TARIKAN TERAKHIR · \($0.setup)" } ?? "GRAFIK DYNO"
    }

    var body: some View {
        let lastCurve = last?.curve ?? []
        let main = showsTrace ? trace : lastCurve
        // Saat merekam, tarikan sebelumnya jadi pembanding
        let reference = showsTrace ? lastCurve : []
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                cardTitle(title)
                if !reference.isEmpty {
                    HStack(spacing: 14) {
                        legend("Sekarang", JukenTheme.green)
                        legend("Sebelumnya", JukenTheme.textSecondary)
                    }
                }
                axisTitle("HP terhadap km/jam")
                chart(main, reference, label: "HP", floor: 10, step: 5, markPeak: !showsTrace) { $0.hp }
                    .frame(height: 200)
                    .overlay {
                        if main.isEmpty && reference.isEmpty {
                            Text("Belum ada tarikan. Garis muncul di sini saat gas penuh.")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(JukenTheme.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 40)
                        }
                    }
                axisTitle("RPM terhadap km/jam")
                chart(main, reference, label: "RPM", floor: 10000, step: 2000, markPeak: false) { $0.rpm }
                    .frame(height: 120)
            }
        }
    }

    private func axisTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(JukenTheme.textSecondary)
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 14, height: 3)
            axisTitle(text)
        }
    }

    /// Batas sumbu dibulatkan supaya grafik tidak melompat-lompat saat garisnya bertambah.
    private func chart(
        _ main: [DynoCurvePoint], _ reference: [DynoCurvePoint],
        label: String, floor: Double, step: Double, markPeak: Bool,
        value: @escaping (DynoCurvePoint) -> Double
    ) -> some View {
        let all = main + reference
        let maxX = max(100, ((all.map { $0.speedKmh }.max() ?? 0) / 20).rounded(.up) * 20)
        let maxY = max(floor, ((all.map(value).max() ?? 0) * 1.15 / step).rounded(.up) * step)
        return Chart {
            ForEach(reference) { p in
                LineMark(
                    x: .value("km/jam", p.speedKmh),
                    y: .value(label, value(p)),
                    series: .value("Garis", "Sebelumnya")
                )
                .foregroundStyle(JukenTheme.textSecondary)
                .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
            ForEach(main) { p in
                LineMark(
                    x: .value("km/jam", p.speedKmh),
                    y: .value(label, value(p)),
                    series: .value("Garis", "Sekarang")
                )
                .foregroundStyle(JukenTheme.green)
                .lineStyle(StrokeStyle(lineWidth: 2.5))
            }
            if markPeak, let peak = DynoMath.peak(main) {
                PointMark(
                    x: .value("km/jam", peak.speedKmh),
                    y: .value(label, value(peak))
                )
                .foregroundStyle(JukenTheme.green)
                .annotation(position: .top) {
                    Text("\(hpText(peak.hp)) HP")
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .foregroundColor(JukenTheme.textPrimary)
                }
            }
        }
        .chartXScale(domain: 0...maxX)
        .chartYScale(domain: 0...maxY)
    }
}

/// Hasil dan perbandingan. Dipisah dan Equatable supaya kurva tidak dihitung ulang setiap data live masuk.
private struct DynoResultsView: View, Equatable {
    let pulls: [DynoPull]
    let lastPullId: UUID?
    let targetRpm: Double
    let limiterRpm: Double?
    let onDelete: (DynoPull) -> Void

    @State private var compareA: String? = nil
    @State private var compareB: String? = nil
    @State private var pullToDelete: DynoPull? = nil

    nonisolated static func == (a: DynoResultsView, b: DynoResultsView) -> Bool {
        a.lastPullId == b.lastPullId && a.targetRpm == b.targetRpm
            && a.limiterRpm == b.limiterRpm && a.pulls == b.pulls
    }

    private struct Series: Identifiable {
        let name: String
        let color: Color
        let pulls: [DynoPull]
        let curve: [DynoCurvePoint]
        var id: String { name }
        var peak: DynoCurvePoint? { DynoMath.peak(curve) }
    }

    private var setups: [String] { dynoSetups(pulls) }

    var body: some View {
        VStack(spacing: 14) {
            if let pull = pulls.first(where: { $0.id == lastPullId }) {
                resultCard(pull)
            }
            if !pulls.isEmpty {
                compareCard
                cvtCard
                historyCard
            }
        }
        .alert("Hapus tarikan ini?", isPresented: Binding(
            get: { pullToDelete != nil },
            set: { if !$0 { pullToDelete = nil } }
        ), presenting: pullToDelete) { pull in
            Button("Batal", role: .cancel) {}
            Button("Hapus", role: .destructive) { onDelete(pull) }
        } message: { pull in
            Text("\(pull.setup), \(hpText(pull.peak?.hp)) HP. Tidak bisa dikembalikan.")
        }
    }

    // MARK: Hasil

    private func resultCard(_ pull: DynoPull) -> some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                cardTitle("TARIKAN TERAKHIR · \(pull.setup)")
                HStack(spacing: 0) {
                    metric("PUNCAK HP", hpText(pull.peak?.hp), JukenTheme.green)
                    metric("DI KM/JAM", pull.peak.map { "\(Int($0.speedKmh))" } ?? "--", JukenTheme.textPrimary)
                    metric("DI RPM", pull.peak.map { "\(Int($0.rpm.rounded()))" } ?? "--", JukenTheme.amber)
                }
                HStack(spacing: 0) {
                    metric("0-60", secText(pull.time0to60), JukenTheme.textPrimary)
                    metric("60-80", secText(pull.time60to80), JukenTheme.textPrimary)
                    metric("RENTANG", "\(Int(pull.startKmh.rounded()))-\(Int(pull.endKmh.rounded()))", JukenTheme.textPrimary)
                }
            }
        }
    }

    // MARK: Perbandingan

    private var series: [Series] {
        let names = setups
        guard let a = compareA.flatMap({ names.contains($0) ? $0 : nil }) ?? names.first else { return [] }
        var out = [makeSeries(a, JukenTheme.green)]
        let fallback = names.first { $0 != a }
        if let b = compareB.flatMap({ names.contains($0) && $0 != a ? $0 : nil }) ?? fallback {
            out.append(makeSeries(b, JukenTheme.amber))
        }
        return out
    }

    private func makeSeries(_ name: String, _ color: Color) -> Series {
        let own = pulls.filter { $0.setup == name }
        return Series(name: name, color: color, pulls: own, curve: DynoMath.averageCurve(own))
    }

    private var compareCard: some View {
        let data = series
        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 12) {
                cardTitle("TENAGA RODA (HP) TERHADAP KM/JAM")
                ForEach(Array(data.enumerated()), id: \.element.id) { index, s in
                    seriesRow(s, isFirst: index == 0)
                }
                if data.allSatisfy({ $0.curve.isEmpty }) {
                    Text("Kecepatan tarikan dengan nama yang sama tidak saling bertemu, jadi rata-ratanya kosong.")
                        .font(.system(size: 12))
                        .foregroundColor(JukenTheme.textSecondary)
                } else {
                    curveChart(data, label: "HP") { $0.hp }
                        .frame(height: 210)
                    cardTitle("RPM TERHADAP KM/JAM")
                    curveChart(data, label: "RPM") { $0.rpm }
                        .frame(height: 130)
                }
                if data.count == 2, let d = difference(data[0], data[1]) {
                    Text("\(data[0].name) dibanding \(data[1].name): rata-rata \(d.hp >= 0 ? "+" : "")\(JukenFormat.fixed1(d.hp)) HP di \(d.from)-\(d.to) km/jam")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(JukenTheme.textPrimary)
                }
                if Set(data.flatMap { $0.pulls.map { $0.config } }).count > 1 {
                    Text("Berat atau CdA antar tarikan ini berbeda. Pastikan angkanya memang benar sebelum membandingkan.")
                        .font(.system(size: 12))
                        .foregroundColor(JukenTheme.amber)
                }
            }
        }
    }

    // MARK: Saran CVT

    private var cvtCard: some View {
        let data = series
        return JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 12) {
                cardTitle("KESIMPULAN DAN SARAN CVT")
                if data.count == 2 {
                    ForEach(CvtAdvisor.compare(nameA: data[0].name, data[0].curve, nameB: data[1].name, data[1].curve), id: \.self) { line in
                        Text(line)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(JukenTheme.textPrimary)
                    }
                }
                ForEach(data) { s in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(cvtText(s))
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundColor(s.color)
                        if Set(s.pulls.compactMap { $0.cvt }).count > 1 {
                            Text("Tarikan dengan nama ini memakai CVT yang berbeda-beda, jadi tidak bisa disimpulkan.")
                                .font(.system(size: 12))
                                .foregroundColor(JukenTheme.amber)
                        } else {
                            ForEach(CvtAdvisor.advise(curve: s.curve, cvt: s.pulls.first?.cvt, targetRpm: targetRpm, limiterRpm: limiterRpm)) { advice in
                                adviceRow(advice)
                            }
                            if s.pulls.count < 3 || !DynoMath.hasBothDirections(s.pulls) {
                                Text("Masih sementara: ambil minimal 3 tarikan dan dua arah.")
                                    .font(.system(size: 12))
                                    .foregroundColor(JukenTheme.textSecondary)
                            }
                        }
                    }
                }
                Text("Saran ini perkiraan. Ganti satu bagian saja setiap kali, lalu tes ulang.")
                    .font(.system(size: 12))
                    .foregroundColor(JukenTheme.textSecondary)
            }
        }
    }

    private func adviceRow(_ advice: CvtAdvice) -> some View {
        let color: Color
        let icon: String
        switch advice.kind {
        case .good: color = JukenTheme.green; icon = "checkmark.circle.fill"
        case .change: color = JukenTheme.amber; icon = "wrench.and.screwdriver.fill"
        case .info: color = JukenTheme.cyan; icon = "info.circle.fill"
        }
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(color)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(advice.title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(JukenTheme.textPrimary)
                Text(advice.detail)
                    .font(.system(size: 12))
                    .foregroundColor(JukenTheme.textSecondary)
            }
        }
    }

    private func cvtText(_ s: Series) -> String {
        guard let c = s.pulls.first?.cvt else { return s.name }
        var parts = [s.name]
        if c.rollerGram > 0 { parts.append("roller \(JukenFormat.fixed1(c.rollerGram)) g") }
        if c.mainSpringRpm > 0 { parts.append("per CVT \(Int(c.mainSpringRpm))") }
        if c.clutchSpringRpm > 0 { parts.append("per kampas \(Int(c.clutchSpringRpm))") }
        return parts.joined(separator: " · ")
    }

    private func seriesRow(_ s: Series, isFirst: Bool) -> some View {
        HStack(spacing: 8) {
            Circle().fill(s.color).frame(width: 9, height: 9)
            Menu {
                ForEach(setups, id: \.self) { name in
                    Button(name) {
                        if isFirst { compareA = name } else { compareB = name }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(s.name)
                        .font(.system(size: 14, weight: .heavy))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(JukenTheme.textPrimary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(hpText(s.peak?.hp)) HP")
                    .font(.system(size: 15, weight: .black, design: .monospaced))
                    .foregroundColor(s.color)
                Text("\(s.pulls.count) tarikan · \(DynoMath.hasBothDirections(s.pulls) ? "2 arah" : "1 arah")")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(JukenTheme.textSecondary)
            }
        }
    }

    private func curveChart(
        _ data: [Series], label: String, value: @escaping (DynoCurvePoint) -> Double
    ) -> some View {
        Chart {
            ForEach(data) { s in
                ForEach(s.curve) { p in
                    LineMark(
                        x: .value("km/jam", p.speedKmh),
                        y: .value(label, value(p)),
                        series: .value("Setelan", s.name)
                    )
                    .foregroundStyle(s.color)
                }
            }
        }
        .chartXScale(domain: .automatic(includesZero: false))
        .chartYScale(domain: .automatic(includesZero: label == "HP"))
    }

    /// Selisih rata-rata HP di kecepatan yang dilewati kedua setelan.
    private func difference(_ a: Series, _ b: Series) -> (hp: Double, from: Int, to: Int)? {
        let other = Dictionary(uniqueKeysWithValues: b.curve.map { ($0.speedKmh, $0.hp) })
        let same: [(speed: Double, diff: Double)] = a.curve.compactMap { p in
            other[p.speedKmh].map { (speed: p.speedKmh, diff: p.hp - $0) }
        }
        guard same.count >= 3, let first = same.first, let last = same.last else { return nil }
        let mean = same.reduce(0) { $0 + $1.diff } / Double(same.count)
        return (mean, Int(first.speed), Int(last.speed))
    }

    // MARK: Riwayat

    private var historyCard: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                cardTitle("RIWAYAT TARIKAN")
                ForEach(pulls) { pull in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pull.setup)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(JukenTheme.textPrimary)
                                .lineLimit(1)
                            Text("\(pull.date.formatted(date: .abbreviated, time: .shortened)) · \(Int(pull.startKmh.rounded()))-\(Int(pull.endKmh.rounded())) km/jam")
                                .font(.system(size: 11))
                                .foregroundColor(JukenTheme.textSecondary)
                        }
                        Spacer()
                        Text("\(hpText(pull.peak?.hp)) HP")
                            .font(.system(size: 14, weight: .heavy, design: .monospaced))
                            .foregroundColor(JukenTheme.green)
                        Button {
                            pullToDelete = pull
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(JukenTheme.red)
                                .padding(8)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Hapus tarikan")
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

// MARK: Pembantu

private func cardTitle(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 11, weight: .heavy, design: .monospaced))
        .foregroundColor(JukenTheme.textSecondary)
}

private func metric(_ title: String, _ value: String, _ color: Color) -> some View {
    VStack(spacing: 2) {
        Text(title)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundColor(JukenTheme.textMuted)
        Text(value)
            .font(.system(size: 21, weight: .heavy, design: .monospaced))
            .foregroundColor(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
    .frame(maxWidth: .infinity)
}

private func hpText(_ hp: Double?) -> String {
    hp.map { JukenFormat.fixed1($0) } ?? "--"
}

private func secText(_ s: Double?) -> String {
    s.map { "\(JukenFormat.fixed1($0)) dtk" } ?? "--"
}

/// Nama setelan, yang terbaru lebih dulu.
private func dynoSetups(_ pulls: [DynoPull]) -> [String] {
    var seen = Set<String>()
    return pulls.map { $0.setup }.filter { seen.insert($0).inserted }
}
