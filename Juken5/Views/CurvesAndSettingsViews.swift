import SwiftUI
import Charts

// MARK: - 1. FUEL START & IGNITION START

struct FuelIgnitionStartView: View {
    @EnvironmentObject private var store: JukenStore
    @State private var editSpec: NumericEditSpec? = nil

    var body: some View {
        let _ = store.trailRevision

        ScrollView {
            VStack(spacing: 14) {
                SourceSwitchHeader()

                JukenCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("IGNITION START (SAAT STARTER)")
                                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                .foregroundColor(JukenTheme.amber)
                            Spacer()
                            EditableValuePill(
                                text: "\(JukenFormat.fixed1(store.currentMap.ignitionStartDeg))° BTDC",
                                isEditable: store.isEditingAllowed,
                                fontSize: 17,
                                accent: JukenTheme.green
                            ) {
                                openManual(
                                    title: "IGNITION START",
                                    subtitle: "Sudut pengapian saat tombol starter ditekan",
                                    unit: "° BTDC",
                                    initial: store.currentMap.ignitionStartDeg,
                                    min: 0.0,
                                    max: 20.0,
                                    decimals: 1
                                ) { v in
                                    store.updateCurrentMap { $0.ignitionStartDeg = (v * 10.0).rounded() / 10.0 }
                                }
                            }
                        }
                        Text("Rekomendasi Juken: 4° s/d 12°. Ketuk angka di kanan atas untuk ketik manual, atau geser slider.")
                            .font(.system(size: 11))
                            .foregroundColor(JukenTheme.textSecondary)

                        if store.isEditingAllowed {
                            HStack(spacing: 10) {
                                Button("-0.5°") {
                                    store.updateCurrentMap { $0.ignitionStartDeg = max(0.0, $0.ignitionStartDeg - 0.5) }
                                }
                                .buttonStyle(StepPillStyle(color: JukenTheme.cyan))

                                Slider(
                                    value: Binding(
                                        get: { store.currentMap.ignitionStartDeg },
                                        set: { v in store.updateCurrentMap { $0.ignitionStartDeg = (v * 2).rounded() / 2 } }
                                    ),
                                    in: 0...15, step: 0.5
                                )
                                .tint(JukenTheme.amber)

                                Button("+0.5°") {
                                    store.updateCurrentMap { $0.ignitionStartDeg = min(20.0, $0.ignitionStartDeg + 0.5) }
                                }
                                .buttonStyle(StepPillStyle(color: JukenTheme.green))
                            }
                        }
                    }
                }

                JukenCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("KURVA FUEL START (0–150 °C)")
                                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                .foregroundColor(JukenTheme.cyan)
                            Spacer()
                            TrailControlPills(hasTrail: store.trailMaxTempHits > 0)
                        }
                        Chart {
                            ForEach(0..<16, id: \.self) { i in
                                LineMark(
                                    x: .value("Suhu °C", Double(JukenAxes.temp[i])),
                                    y: .value("Tambahan (ms)", store.currentMap.fuelStartMs[i])
                                )
                                .foregroundStyle(JukenTheme.cyan)
                                PointMark(
                                    x: .value("Suhu °C", Double(JukenAxes.temp[i])),
                                    y: .value("Tambahan (ms)", store.currentMap.fuelStartMs[i])
                                )
                                .foregroundStyle(
                                    (store.showMapTrail && store.trailTempHits[i] > 0)
                                        ? JukenTheme.trailFillColor(intensity: JukenTheme.trailIntensity(hits: store.trailTempHits[i], maxHits: store.trailMaxTempHits))
                                        : JukenTheme.amber
                                )
                            }
                            if store.isConnected && store.live.eot > 0 {
                                RuleMark(x: .value("EOT Aktual", store.live.eot))
                                    .foregroundStyle(JukenTheme.green)
                                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            }
                        }
                        .frame(height: 150)

                        ForEach(0..<16, id: \.self) { idx in
                            let tC = JukenAxes.temp[idx]
                            tempRow(
                                tempC: tC,
                                valueText: "+\(JukenFormat.fixed2(store.currentMap.fuelStartMs[idx])) ms",
                                isCurrentTemp: store.isConnected && store.live.rpm >= 300 && store.live.eot > 0 && JukenAxes.nearestTempIdx(store.live.eot) == idx,
                                trailHits: store.trailTempHits[idx],
                                trailMaxHits: store.trailMaxTempHits,
                                onTapValue: {
                                    openManual(
                                        title: "FUEL START (\(tC) °C)",
                                        subtitle: "Tambahan semprotan bensin starter pada suhu \(tC) °C",
                                        unit: "ms",
                                        initial: store.currentMap.fuelStartMs[idx],
                                        min: 0.0,
                                        max: 15.0,
                                        decimals: 2
                                    ) { v in
                                        store.updateCurrentMap {
                                            $0.fuelStartMs[idx] = (v * 100.0).rounded() / 100.0
                                        }
                                    }
                                },
                                onMinus: {
                                    store.updateCurrentMap {
                                        $0.fuelStartMs[idx] = max(0.0, (($0.fuelStartMs[idx] - 0.10) * 100).rounded() / 100)
                                    }
                                },
                                onPlus: {
                                    store.updateCurrentMap {
                                        $0.fuelStartMs[idx] = min(15.0, (($0.fuelStartMs[idx] + 0.10) * 100).rounded() / 100)
                                    }
                                }
                            )
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("FUEL & IGN START")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editSpec) { spec in
            ManualNumericSheet(spec: spec)
        }
    }

    private func openManual(
        title: String, subtitle: String, unit: String,
        initial: Double, min: Double, max: Double, decimals: Int,
        commit: @escaping (Double) -> Void
    ) {
        guard store.isEditingAllowed else {
            store.showToast("ECU DATA bersifat Read-Only. Ketuk Edit di FILE untuk mengetik angka.")
            return
        }
        editSpec = NumericEditSpec(
            title: title, subtitle: subtitle, unit: unit,
            initialValue: initial, minValue: min, maxValue: max, decimals: decimals,
            onCommit: commit
        )
    }
}

// MARK: - 2. WARM UP (FUEL & IGNITION)

struct WarmUpEditorView: View {
    @EnvironmentObject private var store: JukenStore
    @State private var tab = 0 // 0 = Ign Warm Up, 1 = Fuel Warm Up
    @State private var editSpec: NumericEditSpec? = nil

    var body: some View {
        let _ = store.trailRevision
        let maxIgnWarm = store.currentMapStats.maxIgnWarmUp

        ScrollView {
            VStack(spacing: 14) {
                SourceSwitchHeader()

                if maxIgnWarm > 8.0 {
                    JukenCard(padding: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(JukenTheme.red)
                                Text("PERINGATAN IGNITION WARM UP (+\(Int(maxIgnWarm.rounded()))°)")
                                    .font(.system(size: 12, weight: .heavy))
                                    .foregroundColor(JukenTheme.red)
                            }
                            Text("Panduan Juken menganjurkan 2–4°. Tanpa termostat (bypass), suhu mesin lebih lama di 40–70°C sehingga pengapian berlebih ini rawan memicu ngelitik/detonasi pada kompresi 12:1.")
                                .font(.system(size: 11))
                                .foregroundColor(JukenTheme.textPrimary)

                            if store.isEditingAllowed {
                                Button {
                                    store.updateCurrentMap {
                                        $0.ignWarmUpDeg = [4.0, 4.0, 4.0, 4.0, 3.0, 2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
                                    }
                                    store.showToast("Ignition Warm Up disetel ke kurva aman (4° → 0°)")
                                } label: {
                                    Text("TERAPKAN KURVA AMAN (4° → 0° MULAI 60°C)")
                                        .font(.system(size: 11, weight: .heavy))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(JukenTheme.green)
                                        .foregroundColor(.black)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                }

                Picker("Jenis Warm Up", selection: $tab) {
                    Text("IGNITION WARM UP (°)").tag(0)
                    Text("FUEL WARM UP (ms)").tag(1)
                }
                .pickerStyle(.segmented)

                JukenCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(tab == 0 ? "TAMBAHAN DERAJAT PENGAPIAN" : "TAMBAHAN DURASI BENSIN")
                                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                .foregroundColor(tab == 0 ? JukenTheme.amber : JukenTheme.cyan)
                            Spacer()
                            Text(store.isConnected && store.live.eot > 0 ? "EOT: \(JukenFormat.fixed1(store.live.eot))°C" : "EOT: --")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(JukenTheme.green)
                            TrailControlPills(hasTrail: store.trailMaxTempHits > 0)
                        }

                        Chart {
                            ForEach(0..<16, id: \.self) { i in
                                let yVal = tab == 0 ? store.currentMap.ignWarmUpDeg[i] : store.currentMap.fuelWarmUpMs[i]
                                LineMark(
                                    x: .value("Suhu °C", Double(JukenAxes.temp[i])),
                                    y: .value("Add", yVal)
                                )
                                .foregroundStyle(tab == 0 ? JukenTheme.amber : JukenTheme.cyan)
                                PointMark(
                                    x: .value("Suhu °C", Double(JukenAxes.temp[i])),
                                    y: .value("Add", yVal)
                                )
                                .foregroundStyle(
                                    (store.showMapTrail && store.trailTempHits[i] > 0)
                                        ? JukenTheme.trailFillColor(intensity: JukenTheme.trailIntensity(hits: store.trailTempHits[i], maxHits: store.trailMaxTempHits))
                                        : (tab == 0 && yVal > 8 ? JukenTheme.red : JukenTheme.green)
                                )
                            }
                            if store.isConnected && store.live.eot > 0 {
                                RuleMark(x: .value("EOT", store.live.eot))
                                    .foregroundStyle(JukenTheme.green)
                                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            }
                        }
                        .frame(height: 150)

                        ForEach(0..<16, id: \.self) { idx in
                            let tC = JukenAxes.temp[idx]
                            let isLiveTemp = store.isConnected && store.live.rpm >= 300 && store.live.eot > 0 && JukenAxes.nearestTempIdx(store.live.eot) == idx
                            if tab == 0 {
                                let deg = store.currentMap.ignWarmUpDeg[idx]
                                tempRow(
                                    tempC: tC,
                                    valueText: "\(deg >= 0 ? "+" : "")\(JukenFormat.fixed1(deg))°",
                                    isCurrentTemp: isLiveTemp,
                                    trailHits: store.trailTempHits[idx],
                                    trailMaxHits: store.trailMaxTempHits,
                                    onTapValue: {
                                        openManual(
                                            title: "IGNITION WARM UP (\(tC) °C)",
                                            subtitle: "Koreksi sudut pengapian pada suhu mesin \(tC) °C",
                                            unit: "°",
                                            initial: deg,
                                            min: -10.0,
                                            max: 30.0,
                                            decimals: 1
                                        ) { v in
                                            store.updateCurrentMap {
                                                $0.ignWarmUpDeg[idx] = (v * 10.0).rounded() / 10.0
                                            }
                                        }
                                    },
                                    onMinus: {
                                        store.updateCurrentMap {
                                            $0.ignWarmUpDeg[idx] = max(-10.0, (($0.ignWarmUpDeg[idx] - 0.5) * 10).rounded() / 10)
                                        }
                                    },
                                    onPlus: {
                                        store.updateCurrentMap {
                                            $0.ignWarmUpDeg[idx] = min(30.0, (($0.ignWarmUpDeg[idx] + 0.5) * 10).rounded() / 10)
                                        }
                                    }
                                )
                            } else {
                                let ms = store.currentMap.fuelWarmUpMs[idx]
                                tempRow(
                                    tempC: tC,
                                    valueText: "+\(JukenFormat.fixed2(ms)) ms",
                                    isCurrentTemp: isLiveTemp,
                                    trailHits: store.trailTempHits[idx],
                                    trailMaxHits: store.trailMaxTempHits,
                                    onTapValue: {
                                        openManual(
                                            title: "FUEL WARM UP (\(tC) °C)",
                                            subtitle: "Tambahan semprotan bensin pada suhu mesin \(tC) °C",
                                            unit: "ms",
                                            initial: ms,
                                            min: 0.0,
                                            max: 10.0,
                                            decimals: 2
                                        ) { v in
                                            store.updateCurrentMap {
                                                $0.fuelWarmUpMs[idx] = (v * 100.0).rounded() / 100.0
                                            }
                                        }
                                    },
                                    onMinus: {
                                        store.updateCurrentMap {
                                            $0.fuelWarmUpMs[idx] = max(0.0, (($0.fuelWarmUpMs[idx] - 0.10) * 100).rounded() / 100)
                                        }
                                    },
                                    onPlus: {
                                        store.updateCurrentMap {
                                            $0.fuelWarmUpMs[idx] = min(10.0, (($0.fuelWarmUpMs[idx] + 0.10) * 100).rounded() / 100)
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("WARM UP")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editSpec) { spec in
            ManualNumericSheet(spec: spec)
        }
    }

    private func openManual(
        title: String, subtitle: String, unit: String,
        initial: Double, min: Double, max: Double, decimals: Int,
        commit: @escaping (Double) -> Void
    ) {
        guard store.isEditingAllowed else {
            store.showToast("ECU DATA bersifat Read-Only. Ketuk Edit di FILE untuk mengetik angka.")
            return
        }
        editSpec = NumericEditSpec(
            title: title, subtitle: subtitle, unit: unit,
            initialValue: initial, minValue: min, maxValue: max, decimals: decimals,
            onCommit: commit
        )
    }
}

// MARK: - 3. IDLE, DECELERATION & JET FUEL

struct IdleDecelJetView: View {
    @EnvironmentObject private var store: JukenStore
    @State private var editSpec: NumericEditSpec? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SourceSwitchHeader()

                scalarStepperCard(
                    title: "IDLE FUEL (KOREKSI LANGSAM)",
                    subtitle: "Koreksi persentase semprotan bensin saat bukaan gas 0% di putaran stasioner.",
                    valueText: "\(store.currentMap.idleFuel)%",
                    accent: JukenTheme.green,
                    onTapValue: {
                        openManual(
                            title: "IDLE FUEL",
                            subtitle: "Koreksi bensin langsam pada TPS 0%",
                            unit: "%",
                            initial: Double(store.currentMap.idleFuel),
                            min: -50, max: 50, decimals: 0
                        ) { v in
                            store.updateCurrentMap { $0.idleFuel = Int(v.rounded()) }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.idleFuel = max(-50, $0.idleFuel - 1) } },
                    onPlus: { store.updateCurrentMap { $0.idleFuel = min(50, $0.idleFuel + 1) } }
                )

                scalarStepperCard(
                    title: "DECELERATION FUEL TIME",
                    subtitle: "Durasi pengayaan bensin saat tutup gas mendadak dari RPM tinggi untuk mencegah nembak di knalpot.",
                    valueText: "\(JukenFormat.fixed1(store.currentMap.decelFuelTime)) dtk",
                    accent: JukenTheme.cyan,
                    onTapValue: {
                        openManual(
                            title: "DECELERATION FUEL TIME",
                            subtitle: "Durasi bensin ekstra saat tutup gas mendadak",
                            unit: "dtk",
                            initial: store.currentMap.decelFuelTime,
                            min: 0.0, max: 15.0, decimals: 1
                        ) { v in
                            store.updateCurrentMap { $0.decelFuelTime = (v * 10.0).rounded() / 10.0 }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.decelFuelTime = max(0.0, (($0.decelFuelTime - 0.5) * 10).rounded() / 10) } },
                    onPlus: { store.updateCurrentMap { $0.decelFuelTime = min(15.0, (($0.decelFuelTime + 0.5) * 10).rounded() / 10) } }
                )

                scalarStepperCard(
                    title: "JET FUEL SENSITIVITY (JFP)",
                    subtitle: "Kepekaan pompa akselerasi terhadap sentakan bukaan TPS mendadak.",
                    valueText: "\(store.currentMap.jetFuelPump)",
                    accent: JukenTheme.amber,
                    onTapValue: {
                        openManual(
                            title: "JET FUEL SENSITIVITY",
                            subtitle: "Kepekaan deteksi sentakan bukaan TPS",
                            unit: "",
                            initial: Double(store.currentMap.jetFuelPump),
                            min: 0, max: 100, decimals: 0
                        ) { v in
                            store.updateCurrentMap { $0.jetFuelPump = Int(v.rounded()) }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.jetFuelPump = max(0, $0.jetFuelPump - 1) } },
                    onPlus: { store.updateCurrentMap { $0.jetFuelPump = min(100, $0.jetFuelPump + 1) } }
                )

                scalarStepperCard(
                    title: "JET FUEL PULSE WIDTH (JFW)",
                    subtitle: "Tambahan semprotan bensin ekstra (ms) saat akselerasi spontan.",
                    valueText: "\(JukenFormat.fixed1(store.currentMap.jetFuelWidth)) ms",
                    accent: JukenTheme.purple,
                    onTapValue: {
                        openManual(
                            title: "JET FUEL PULSE WIDTH",
                            subtitle: "Tambahan semprotan bensin akselerasi spontan",
                            unit: "ms",
                            initial: store.currentMap.jetFuelWidth,
                            min: 0.0, max: 15.0, decimals: 1
                        ) { v in
                            store.updateCurrentMap { $0.jetFuelWidth = (v * 10.0).rounded() / 10.0 }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.jetFuelWidth = max(0.0, (($0.jetFuelWidth - 0.1) * 10).rounded() / 10) } },
                    onPlus: { store.updateCurrentMap { $0.jetFuelWidth = min(15.0, (($0.jetFuelWidth + 0.1) * 10).rounded() / 10) } }
                )

                scalarStepperCard(
                    title: "ISM / STEPPER IDLE",
                    subtitle: "Target bukaan katup udara langsam (bila memakai ISC elektrik; tidak berpengaruh pada ISC manual).",
                    valueText: "\(store.currentMap.ismStep) step",
                    accent: JukenTheme.textPrimary,
                    onTapValue: {
                        openManual(
                            title: "ISM / STEPPER IDLE",
                            subtitle: "Target langkah katup udara langsam elektrik",
                            unit: "step",
                            initial: Double(store.currentMap.ismStep),
                            min: 0, max: 120, decimals: 0
                        ) { v in
                            store.updateCurrentMap { $0.ismStep = Int(v.rounded()) }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.ismStep = max(0, $0.ismStep - 1) } },
                    onPlus: { store.updateCurrentMap { $0.ismStep = min(120, $0.ismStep + 1) } }
                )
            }
            .padding(14)
        }
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("IDLE · DECEL · JET")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editSpec) { spec in
            ManualNumericSheet(spec: spec)
        }
    }

    private func openManual(
        title: String, subtitle: String, unit: String,
        initial: Double, min: Double, max: Double, decimals: Int,
        commit: @escaping (Double) -> Void
    ) {
        guard store.isEditingAllowed else {
            store.showToast("ECU DATA bersifat Read-Only. Ketuk Edit di FILE untuk mengetik angka.")
            return
        }
        editSpec = NumericEditSpec(
            title: title, subtitle: subtitle, unit: unit,
            initialValue: initial, minValue: min, maxValue: max, decimals: decimals,
            onCommit: commit
        )
    }
}

// MARK: - 4. ECU LIMITER, FAN & OVERHEAT PROTECT

struct LimiterAndTempView: View {
    @EnvironmentObject private var store: JukenStore
    @State private var editSpec: NumericEditSpec? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                SourceSwitchHeader()

                scalarStepperCard(
                    title: "ECU RPM LIMITER",
                    subtitle: "Batas putaran mesin maksimum (fuel/spark cut). Ketuk angka untuk ketik langsung.",
                    valueText: "\(store.currentMap.limiterRpm) RPM",
                    accent: JukenTheme.red,
                    onTapValue: {
                        openManual(
                            title: "ECU RPM LIMITER",
                            subtitle: "Batas putaran mesin maksimum",
                            unit: "RPM",
                            initial: Double(store.currentMap.limiterRpm),
                            min: 5000, max: 16000, decimals: 0
                        ) { v in
                            store.updateCurrentMap { $0.limiterRpm = Int(v.rounded()) }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.limiterRpm = max(5000, $0.limiterRpm - 100) } },
                    onPlus: { store.updateCurrentMap { $0.limiterRpm = min(16000, $0.limiterRpm + 100) } }
                )

                scalarStepperCard(
                    title: "FAN RADIATOR ON TEMP",
                    subtitle: "Suhu cairan pendingin saat kipas elektrik diaktifkan oleh ECU.",
                    valueText: "\(store.currentMap.fanTempC) °C",
                    accent: JukenTheme.cyan,
                    onTapValue: {
                        openManual(
                            title: "FAN RADIATOR ON TEMP",
                            subtitle: "Suhu aktif kipas radiator elektrik",
                            unit: "°C",
                            initial: Double(store.currentMap.fanTempC),
                            min: 65, max: 115, decimals: 0
                        ) { v in
                            store.updateCurrentMap { $0.fanTempC = Int(v.rounded()) }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.fanTempC = max(65, $0.fanTempC - 1) } },
                    onPlus: { store.updateCurrentMap { $0.fanTempC = min(115, $0.fanTempC + 1) } }
                )

                scalarStepperCard(
                    title: "OVERHEAT RETARD TEMP",
                    subtitle: "Ambang suhu mesin untuk memundurkan pengapian otomatis demi melindungi piston.",
                    valueText: "\(store.currentMap.overheatRetardTempC) °C",
                    accent: JukenTheme.amber,
                    onTapValue: {
                        openManual(
                            title: "OVERHEAT RETARD TEMP",
                            subtitle: "Ambang suhu proteksi mundur pengapian",
                            unit: "°C",
                            initial: Double(store.currentMap.overheatRetardTempC),
                            min: 80, max: 135, decimals: 0
                        ) { v in
                            store.updateCurrentMap { $0.overheatRetardTempC = Int(v.rounded()) }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.overheatRetardTempC = max(80, $0.overheatRetardTempC - 1) } },
                    onPlus: { store.updateCurrentMap { $0.overheatRetardTempC = min(135, $0.overheatRetardTempC + 1) } }
                )

                scalarStepperCard(
                    title: "OVERHEAT RETARD ANGLE",
                    subtitle: "Besarnya pemunduran sudut pengapian ketika suhu melewati ambang overheat.",
                    valueText: "-\(JukenFormat.fixed1(store.currentMap.overheatRetardDeg))°",
                    accent: JukenTheme.purple,
                    onTapValue: {
                        openManual(
                            title: "OVERHEAT RETARD ANGLE",
                            subtitle: "Besar sudut pemunduran pengapian saat overheat",
                            unit: "°",
                            initial: store.currentMap.overheatRetardDeg,
                            min: 0.0, max: 12.0, decimals: 1
                        ) { v in
                            store.updateCurrentMap { $0.overheatRetardDeg = (v * 10.0).rounded() / 10.0 }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.overheatRetardDeg = max(0.0, (($0.overheatRetardDeg - 0.5) * 10).rounded() / 10) } },
                    onPlus: { store.updateCurrentMap { $0.overheatRetardDeg = min(12.0, (($0.overheatRetardDeg + 0.5) * 10).rounded() / 10) } }
                )

                scalarStepperCard(
                    title: "VVA / SOLENOID RPM",
                    subtitle: "Putaran aktif VVA (hanya dipakai pada tipe mesin dengan aktuator VVA).",
                    valueText: "\(store.currentMap.vvaRpm) RPM",
                    accent: JukenTheme.green,
                    onTapValue: {
                        openManual(
                            title: "VVA / SOLENOID RPM",
                            subtitle: "Putaran mesin saat solenoid VVA diaktifkan",
                            unit: "RPM",
                            initial: Double(store.currentMap.vvaRpm),
                            min: 3000, max: 13000, decimals: 0
                        ) { v in
                            store.updateCurrentMap { $0.vvaRpm = Int(v.rounded()) }
                        }
                    },
                    onMinus: { store.updateCurrentMap { $0.vvaRpm = max(3000, $0.vvaRpm - 100) } },
                    onPlus: { store.updateCurrentMap { $0.vvaRpm = min(13000, $0.vvaRpm + 100) } }
                )
            }
            .padding(14)
        }
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("LIMITER & SUHU")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editSpec) { spec in
            ManualNumericSheet(spec: spec)
        }
    }

    private func openManual(
        title: String, subtitle: String, unit: String,
        initial: Double, min: Double, max: Double, decimals: Int,
        commit: @escaping (Double) -> Void
    ) {
        guard store.isEditingAllowed else {
            store.showToast("ECU DATA bersifat Read-Only. Ketuk Edit di FILE untuk mengetik angka.")
            return
        }
        editSpec = NumericEditSpec(
            title: title, subtitle: subtitle, unit: unit,
            initialValue: initial, minValue: min, maxValue: max, decimals: decimals,
            onCommit: commit
        )
    }
}

// MARK: - 5. DWELL & KALIBRASI TPS

struct DwellAndTpsView: View {
    @EnvironmentObject private var store: JukenStore
    @State private var editSpec: NumericEditSpec? = nil

    var body: some View {
        let _ = store.trailRevision

        ScrollView {
            VStack(spacing: 14) {
                SourceSwitchHeader()

                JukenCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("KALIBRASI SENSOR TPS (12-BIT ADC)")
                                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                .foregroundColor(JukenTheme.amber)
                            Spacer()
                            Text("Live: \(store.live.tps)%")
                                .font(.system(size: 14, weight: .black, design: .monospaced))
                                .foregroundColor(JukenTheme.cyan)
                        }
                        ProgressView(value: Double(store.live.tps), total: 100.0)
                            .tint(JukenTheme.cyan)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("TPS TUTUP (0%)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(JukenTheme.textMuted)
                                EditableValuePill(
                                    text: "\(store.currentMap.tpsMinRaw) ADC",
                                    isEditable: store.isEditingAllowed,
                                    fontSize: 15,
                                    accent: JukenTheme.green
                                ) {
                                    openManual(
                                        title: "TPS TUTUP (0%)",
                                        subtitle: "Nilai ADC 12-bit saat gas tertutup penuh",
                                        unit: "ADC",
                                        initial: Double(store.currentMap.tpsMinRaw),
                                        min: 0,
                                        max: Double(max(50, store.currentMap.tpsMaxRaw - 50)),
                                        decimals: 0
                                    ) { v in
                                        store.updateCurrentMap { $0.tpsMinRaw = Int(v.rounded()) }
                                    }
                                }
                                Text("≈ \(JukenFormat.fixed2(Double(store.currentMap.tpsMinRaw) / 4095.0 * 5.0)) V")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(JukenTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("TPS PENUH (100%)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(JukenTheme.textMuted)
                                EditableValuePill(
                                    text: "\(store.currentMap.tpsMaxRaw) ADC",
                                    isEditable: store.isEditingAllowed,
                                    fontSize: 15,
                                    accent: JukenTheme.amber
                                ) {
                                    openManual(
                                        title: "TPS PENUH (100%)",
                                        subtitle: "Nilai ADC 12-bit saat gas dibuka penuh",
                                        unit: "ADC",
                                        initial: Double(store.currentMap.tpsMaxRaw),
                                        min: Double(min(4045, store.currentMap.tpsMinRaw + 50)),
                                        max: 4095,
                                        decimals: 0
                                    ) { v in
                                        store.updateCurrentMap { $0.tpsMaxRaw = Int(v.rounded()) }
                                    }
                                }
                                Text("≈ \(JukenFormat.fixed2(Double(store.currentMap.tpsMaxRaw) / 4095.0 * 5.0)) V")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(JukenTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                JukenCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("KURVA DWELL KOIL (ms)")
                                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                .foregroundColor(JukenTheme.purple)
                            Spacer()
                            TrailControlPills(hasTrail: store.trailMaxRpmColHits > 0)
                        }

                        Chart {
                            ForEach(0..<41, id: \.self) { c in
                                LineMark(
                                    x: .value("RPM", JukenAxes.rpm[c]),
                                    y: .value("Dwell (ms)", store.currentMap.dwellMs[c])
                                )
                                .foregroundStyle(JukenTheme.purple)
                            }
                            if store.isConnected && store.live.rpm >= 1000 {
                                RuleMark(x: .value("Live RPM", store.live.rpm))
                                    .foregroundStyle(JukenTheme.green)
                                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            }
                        }
                        .frame(height: 140)

                        let dwellMax = store.dwellMaxBucketHits
                        ForEach(stride(from: 0, to: 41, by: 4).map { $0 }, id: \.self) { c in
                            let rpmVal = JukenAxes.rpm[c]
                            tempRow(
                                tempC: rpmVal,
                                unitLabel: "RPM",
                                valueText: "\(JukenFormat.fixed2(store.currentMap.dwellMs[c])) ms",
                                isCurrentTemp: store.isConnected && store.live.rpm >= 300 && abs(store.live.activeRpmCol - c) <= 1,
                                trailHits: store.dwellBucketHits(centerCol: c),
                                trailMaxHits: dwellMax,
                                onTapValue: {
                                    openManual(
                                        title: "DWELL KOIL (\(rpmVal) RPM)",
                                        subtitle: "Durasi pengisian koil pengapian di sekitar \(rpmVal) RPM",
                                        unit: "ms",
                                        initial: store.currentMap.dwellMs[c],
                                        min: 1.0,
                                        max: 6.0,
                                        decimals: 2
                                    ) { v in
                                        let rounded = (v * 100.0).rounded() / 100.0
                                        store.updateCurrentMap {
                                            for k in max(0, c - 1)...min(60, c + 2) {
                                                $0.dwellMs[k] = rounded
                                            }
                                        }
                                    }
                                },
                                onMinus: {
                                    store.updateCurrentMap {
                                        for k in max(0, c - 1)...min(60, c + 2) {
                                            $0.dwellMs[k] = max(1.0, (($0.dwellMs[k] - 0.10) * 100).rounded() / 100)
                                        }
                                    }
                                },
                                onPlus: {
                                    store.updateCurrentMap {
                                        for k in max(0, c - 1)...min(60, c + 2) {
                                            $0.dwellMs[k] = min(6.0, (($0.dwellMs[k] + 0.10) * 100).rounded() / 100)
                                        }
                                    }
                                }
                            )
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("DWELL & KALIB TPS")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editSpec) { spec in
            ManualNumericSheet(spec: spec)
        }
    }

    private func openManual(
        title: String, subtitle: String, unit: String,
        initial: Double, min: Double, max: Double, decimals: Int,
        commit: @escaping (Double) -> Void
    ) {
        guard store.isEditingAllowed else {
            store.showToast("ECU DATA bersifat Read-Only. Ketuk Edit di FILE untuk mengetik angka.")
            return
        }
        editSpec = NumericEditSpec(
            title: title, subtitle: subtitle, unit: unit,
            initialValue: initial, minValue: min, maxValue: max, decimals: decimals,
            onCommit: commit
        )
    }
}

// MARK: - Komponen Bantu Bersama

struct SourceSwitchHeader: View {
    @EnvironmentObject private var store: JukenStore

    var body: some View {
        HStack {
            Picker("Sumber", selection: $store.activeSource) {
                ForEach(MapSource.allCases) { s in
                    Text(s.rawValue).tag(s)
                }
            }
            .pickerStyle(.segmented)

            if store.activeSource == .ecuData {
                Button("Edit di FILE") {
                    store.copyEcuToFileData()
                }
                .font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(JukenTheme.amber)
                .foregroundColor(.black)
                .clipShape(Capsule())
            }
        }
    }
}

private struct TrailControlPills: View {
    @EnvironmentObject private var store: JukenStore
    let hasTrail: Bool

    var body: some View {
        HStack(spacing: 5) {
            Button {
                store.showMapTrail.toggle()
            } label: {
                Text("JEJAK")
                    .font(.system(size: 9, weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(store.showMapTrail ? JukenTheme.red.opacity(0.24) : JukenTheme.surfaceElevated)
                    .foregroundColor(store.showMapTrail ? JukenTheme.red : JukenTheme.textSecondary)
                    .overlay(Capsule().stroke(store.showMapTrail ? JukenTheme.red : JukenTheme.border, lineWidth: 0.9))
                    .clipShape(Capsule())
            }
            if hasTrail {
                Button {
                    store.resetTrailHistory()
                } label: {
                    Text("RESET")
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(JukenTheme.surfaceElevated)
                        .foregroundColor(JukenTheme.textPrimary)
                        .overlay(Capsule().stroke(JukenTheme.red.opacity(0.5), lineWidth: 0.9))
                        .clipShape(Capsule())
                }
            }
        }
    }
}

struct StepPillStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .heavy, design: .monospaced))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                ZStack {
                    JukenTheme.bg.opacity(0.65)
                    color.opacity(configuration.isPressed ? 0.35 : 0.20)
                }
            )
            .foregroundColor(color)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(color.opacity(0.55), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

@MainActor
private func tempRow(
    tempC: Int,
    unitLabel: String = "°C",
    valueText: String,
    isCurrentTemp: Bool,
    trailHits: Int = 0,
    trailMaxHits: Int = 0,
    onTapValue: @escaping () -> Void,
    onMinus: @escaping () -> Void,
    onPlus: @escaping () -> Void
) -> some View {
    TempRowView(
        tempC: tempC,
        unitLabel: unitLabel,
        valueText: valueText,
        isCurrentTemp: isCurrentTemp,
        trailHits: trailHits,
        trailMaxHits: trailMaxHits,
        onTapValue: onTapValue,
        onMinus: onMinus,
        onPlus: onPlus
    )
}

private struct TempRowView: View {
    @EnvironmentObject private var store: JukenStore
    let tempC: Int
    let unitLabel: String
    let valueText: String
    let isCurrentTemp: Bool
    let trailHits: Int
    let trailMaxHits: Int
    let onTapValue: () -> Void
    let onMinus: () -> Void
    let onPlus: () -> Void

    var body: some View {
        let showHit = store.showMapTrail && trailHits > 0
        let intensity = showHit ? JukenTheme.trailIntensity(hits: trailHits, maxHits: trailMaxHits) : 0.0

        HStack(spacing: 6) {
            Text("\(tempC) \(unitLabel)")
                .font(.system(size: 12, weight: showHit ? .heavy : .bold, design: .monospaced))
                .foregroundColor(isCurrentTemp ? JukenTheme.green : (showHit ? .white : JukenTheme.textSecondary))
                .frame(width: 80, alignment: .leading)
            if isCurrentTemp {
                Text("LIVE")
                    .font(.system(size: 9, weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(JukenTheme.bg.opacity(0.75))
                    .foregroundColor(JukenTheme.green)
                    .overlay(Capsule().stroke(JukenTheme.green.opacity(0.8), lineWidth: 0.8))
                    .clipShape(Capsule())
            } else if showHit {
                Text("\(trailHits)×")
                    .font(.system(size: 9, weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.38))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
            }
            Spacer(minLength: 2)

            EditableValuePill(
                text: valueText,
                isEditable: store.isEditingAllowed,
                fontSize: 13,
                accent: JukenTheme.textPrimary,
                onWhiteTrail: showHit,
                onTap: onTapValue
            )

            if store.isEditingAllowed {
                Button("−", action: onMinus)
                    .buttonStyle(StepPillStyle(color: JukenTheme.cyan))
                Button("+", action: onPlus)
                    .buttonStyle(StepPillStyle(color: JukenTheme.green))
            }
        }
        .padding(.horizontal, showHit || isCurrentTemp ? 8 : 2)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(showHit ? JukenTheme.trailFillColor(intensity: intensity) : (isCurrentTemp ? JukenTheme.green.opacity(0.10) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(isCurrentTemp ? JukenTheme.green.opacity(0.85) : (showHit ? JukenTheme.trailBorderColor(intensity: intensity) : Color.clear), lineWidth: isCurrentTemp ? 1.4 : 0.9)
        )
    }
}

@MainActor
private func scalarStepperCard(
    title: String,
    subtitle: String,
    valueText: String,
    accent: Color,
    onTapValue: @escaping () -> Void,
    onMinus: @escaping () -> Void,
    onPlus: @escaping () -> Void
) -> some View {
    ScalarStepperCardView(
        title: title,
        subtitle: subtitle,
        valueText: valueText,
        accent: accent,
        onTapValue: onTapValue,
        onMinus: onMinus,
        onPlus: onPlus
    )
}

private struct ScalarStepperCardView: View {
    @EnvironmentObject private var store: JukenStore
    let title: String
    let subtitle: String
    let valueText: String
    let accent: Color
    let onTapValue: () -> Void
    let onMinus: () -> Void
    let onPlus: () -> Void

    var body: some View {
        JukenCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title)
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .foregroundColor(accent)
                    Spacer()
                    EditableValuePill(
                        text: valueText,
                        isEditable: store.isEditingAllowed,
                        fontSize: 18,
                        accent: JukenTheme.textPrimary,
                        onTap: onTapValue
                    )
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(JukenTheme.textSecondary)
                if store.isEditingAllowed {
                    HStack(spacing: 8) {
                        Button("− Kurangi", action: onMinus)
                            .buttonStyle(StepPillStyle(color: JukenTheme.cyan))

                        Button(action: onTapValue) {
                            Label("Ketik Manual", systemImage: "keyboard")
                                .font(.system(size: 11, weight: .heavy))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(JukenTheme.amber.opacity(0.18))
                                .foregroundColor(JukenTheme.amber)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(JukenTheme.amber.opacity(0.5), lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }

                        Button("+ Tambah", action: onPlus)
                            .buttonStyle(StepPillStyle(color: JukenTheme.green))
                    }
                }
            }
        }
    }
}
