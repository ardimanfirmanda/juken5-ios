import SwiftUI

struct LiveMeterView: View {
    @EnvironmentObject private var store: JukenStore

    private let metricCols = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                tachometerCard
                afrAndTpsCard
                telemetryGrid
                recordingBar
                if store.connectionMode == .simulator {
                    simControlCard
                }
            }
            .padding(14)
        }
        .background(JukenTheme.bg.ignoresSafeArea())
        .navigationTitle("LIVE METER")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var tachometerCard: some View {
        let rpm = store.live.rpm
        let limiter = store.currentMap.limiterRpm
        let nearLimit = rpm >= limiter - 250

        return JukenCard(padding: 14) {
            VStack(spacing: 8) {
                HStack {
                    StatusPill(label: nearLimit ? "SHIFT / LIMIT!" : "ENGINE RPM", color: nearLimit ? JukenTheme.red : JukenTheme.amber)
                    Spacer()
                    Text("SEL \(JukenAxes.tps[store.live.activeTpsRow])% @ \(JukenAxes.rpm[store.live.activeRpmCol])")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.green)
                }

                ZStack {
                    RadialTachCanvas(rpm: Double(rpm), limiter: Double(limiter))
                        .frame(height: 210)

                    VStack(spacing: 2) {
                        Text("\(rpm)")
                            .font(.system(size: 46, weight: .black, design: .monospaced))
                            .foregroundColor(nearLimit ? JukenTheme.red : JukenTheme.textPrimary)
                        Text("RPM · LIM \(limiter)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                    }
                    .offset(y: 22)
                }
            }
        }
    }

    private var afrAndTpsCard: some View {
        let afr = store.live.afr
        let afrNorm = max(0.0, min(1.0, (afr - 10.0) / 8.0))

        return JukenCard(padding: 12) {
            VStack(spacing: 12) {
                // AFR Spectrum
                VStack(spacing: 6) {
                    HStack {
                        Text("AIR FUEL RATIO (AFR)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                        Spacer()
                        Text(JukenTheme.afrZoneLabel(afr))
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(JukenTheme.afrColor(afr).opacity(0.18))
                            .foregroundColor(JukenTheme.afrColor(afr))
                            .clipShape(Capsule())
                        Text(String(format: "%.1f", afr))
                            .font(.system(size: 22, weight: .black, design: .monospaced))
                            .foregroundColor(JukenTheme.afrColor(afr))
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            LinearGradient(
                                colors: [JukenTheme.cyan, JukenTheme.green, JukenTheme.amber, JukenTheme.red],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(height: 12)
                            .clipShape(Capsule())

                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.white)
                                .frame(width: 5, height: 20)
                                .offset(x: max(0, min(geo.size.width - 5, geo.size.width * afrNorm - 2.5)))
                        }
                    }
                    .frame(height: 20)

                    HStack {
                        Text("10.0 RICH").font(.system(size: 9, design: .monospaced))
                        Spacer()
                        Text("12.8 POWER").font(.system(size: 9, design: .monospaced))
                        Spacer()
                        Text("14.7 STOICH").font(.system(size: 9, design: .monospaced))
                        Spacer()
                        Text("18.0 LEAN").font(.system(size: 9, design: .monospaced))
                    }
                    .foregroundColor(JukenTheme.textMuted)
                }

                Divider().background(JukenTheme.border)

                // TPS Bar
                VStack(spacing: 5) {
                    HStack {
                        Text("THROTTLE POSITION (TPS)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(JukenTheme.textSecondary)
                        Spacer()
                        Text("\(store.live.tps)%")
                            .font(.system(size: 20, weight: .black, design: .monospaced))
                            .foregroundColor(JukenTheme.cyan)
                    }
                    ProgressView(value: Double(store.live.tps), total: 100.0)
                        .tint(JukenTheme.cyan)
                }
            }
        }
    }

    private var telemetryGrid: some View {
        LazyVGrid(columns: metricCols, spacing: 10) {
            metricBox("IGN TIMING", String(format: "%.1f°", store.live.ignTiming), "BTDC", JukenTheme.purple)
            metricBox("INJECTOR", String(format: "%.2f", store.live.injPulseMs), "ms / siklus", JukenTheme.green)
            metricBox("INJ DUTY", String(format: "%.0f%%", store.live.dutyCyclePct), store.live.dutyCyclePct > 85 ? "TINGGI!" : "Aman", store.live.dutyCyclePct > 85 ? JukenTheme.red : JukenTheme.amber)
            metricBox("ENGINE EOT", String(format: "%.1f°C", store.live.eot), store.live.eot >= 98 ? "OVERHEAT!" : "Suhu Mesin", store.live.eot >= 98 ? JukenTheme.red : JukenTheme.green)
            metricBox("INTAKE IAT", String(format: "%.1f°C", store.live.iat), "Udara Masuk", JukenTheme.cyan)
            metricBox("AKI VBAT", String(format: "%.1f V", store.live.vBat), store.live.vBat < 12.0 ? "LOW VOLT" : "\(store.live.packetHz) Hz", store.live.vBat < 12.0 ? JukenTheme.red : JukenTheme.textPrimary)
        }
    }

    private func metricBox(_ title: String, _ val: String, _ sub: String, _ color: Color) -> some View {
        JukenCard(padding: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(JukenTheme.textMuted)
                Text(val)
                    .font(.system(size: 18, weight: .black, design: .monospaced))
                    .foregroundColor(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(sub)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(JukenTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var recordingBar: some View {
        JukenCard(padding: 12) {
            HStack(spacing: 10) {
                Button {
                    store.toggleRecording()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(store.isRecording ? Color.white : JukenTheme.red)
                            .frame(width: 9, height: 9)
                        Text(store.isRecording ? "STOP & SIMPAN (\(store.recSampleCount))" : "REKAM DATA LOG")
                            .font(.system(size: 12, weight: .heavy))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(store.isRecording ? JukenTheme.red : JukenTheme.surfaceElevated)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                }

                Button {
                    store.addLogMarker()
                } label: {
                    Label("TANDA", systemImage: "flag.fill")
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(JukenTheme.surfaceElevated)
                        .foregroundColor(store.isRecording ? JukenTheme.amber : JukenTheme.textMuted)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .disabled(!store.isRecording)
            }
        }
    }

    private var simControlCard: some View {
        JukenCard(padding: 12) {
            VStack(spacing: 8) {
                HStack {
                    Text("SIMULATOR GAS MOTOR")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(JukenTheme.amber)
                    Spacer()
                    Toggle("Mesin Hidup", isOn: $store.simEngineOn)
                        .labelsHidden()
                        .tint(JukenTheme.green)
                }
                Slider(value: $store.simThrottlePct, in: 0...100, step: 1)
                    .tint(JukenTheme.amber)
                HStack {
                    Button(store.simDynoActive ? "Hentikan Dyno" : "Mulai Dyno Pull") {
                        store.triggerSimDynoSweep()
                    }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JukenTheme.amber)
                    Spacer()
                    Button("Blip 95%") {
                        store.blipSimThrottle()
                    }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JukenTheme.cyan)
                }
            }
        }
    }
}

struct RadialTachCanvas: View {
    let rpm: Double
    let limiter: Double

    var body: some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2.0, y: size.height * 0.60)
            let radius = min(size.width * 0.42, size.height * 0.54)
            let startDeg = 145.0
            let sweepDeg = 250.0
            let maxRpm = 16000.0

            // Track dasar
            var bgPath = Path()
            bgPath.addArc(
                center: center, radius: radius,
                startAngle: .degrees(startDeg),
                endAngle: .degrees(startDeg + sweepDeg),
                clockwise: false
            )
            ctx.stroke(bgPath, with: .color(JukenTheme.surfaceElevated), style: StrokeStyle(lineWidth: 16, lineCap: .round))

            // Zona Redline
            let limFrac = max(0.0, min(1.0, limiter / maxRpm))
            var redPath = Path()
            redPath.addArc(
                center: center, radius: radius,
                startAngle: .degrees(startDeg + sweepDeg * limFrac),
                endAngle: .degrees(startDeg + sweepDeg),
                clockwise: false
            )
            ctx.stroke(redPath, with: .color(JukenTheme.red.opacity(0.35)), style: StrokeStyle(lineWidth: 16, lineCap: .butt))

            // Busur RPM aktif
            let rpmFrac = max(0.0, min(1.0, rpm / maxRpm))
            if rpmFrac > 0.002 {
                var valPath = Path()
                valPath.addArc(
                    center: center, radius: radius,
                    startAngle: .degrees(startDeg),
                    endAngle: .degrees(startDeg + sweepDeg * rpmFrac),
                    clockwise: false
                )
                let arcColor = rpm >= limiter - 250 ? JukenTheme.red : JukenTheme.amber
                ctx.stroke(valPath, with: .color(arcColor), style: StrokeStyle(lineWidth: 16, lineCap: .round))
            }

            // Garis tick setiap 2000 RPM
            for step in 0...8 {
                let f = Double(step) / 8.0
                let rad = (startDeg + sweepDeg * f) * .pi / 180.0
                let p1 = CGPoint(x: center.x + CGFloat(cos(rad)) * (radius - 13), y: center.y + CGFloat(sin(rad)) * (radius - 13))
                let p2 = CGPoint(x: center.x + CGFloat(cos(rad)) * (radius - 22), y: center.y + CGFloat(sin(rad)) * (radius - 22))
                var tick = Path()
                tick.move(to: p1)
                tick.addLine(to: p2)
                ctx.stroke(tick, with: .color(JukenTheme.textMuted), lineWidth: 2)
            }
        }
    }
}
