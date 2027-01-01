import Foundation
import CoreLocation
import CoreMotion

/// Mengumpulkan GPS, sensor gerak, dan data ECU untuk GPS dyno. Semua callback berjalan di main thread.
final class DynoRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct LiveValues: Equatable {
        var speedKmh: Double?
        var hp: Double?
        var pulling = false
        var elapsed = 0.0
    }

    enum GpsState: Equatable {
        /// standby: lokasi sudah didapat, tapi iPhone belum memberi kecepatan (biasanya karena motor diam).
        case denied, reduced, searching, standby, ready
    }

    @Published private(set) var live = LiveValues()
    /// Jejak tarikan yang sedang atau baru saja direkam, untuk grafik langsung. Kosong setelah hasilnya tersimpan.
    @Published private(set) var trace: [DynoCurvePoint] = []
    @Published private(set) var gpsState: GpsState = .searching
    @Published private(set) var armed = false
    @Published private(set) var message: String?
    @Published private(set) var pulls: [DynoPull] = []
    @Published private(set) var lastPullId: UUID?

    private let location = CLLocationManager()
    private let motion = CMMotionManager()
    private var running = false
    private var config = DynoConfig()
    private var setup = ""
    private var cvt = DynoCvt()
    private var lastFix: CLLocation?

    private var imu: [DynoImu] = []
    private var gps: [DynoGps] = []
    private var ecu: [DynoEcu] = []
    private var detector = DynoPullDetector()
    private var pending: [(start: Double, end: Double)] = []

    // Hitungan live; kurva akhir dihitung ulang oleh DynoMath.analyze
    private var liveKalman: DynoKalman?
    private var liveSum = (x: 0.0, y: 0.0)
    private var liveAccel = (x: 0.0, y: 0.0)
    private var lastImuT: Double?
    private var lastPublishT = 0.0

    /// Jeda setelah gas ditutup supaya data GPS yang terlambat ikut masuk.
    private static let settleSec = DynoMath.marginSec + 1.2
    private static let keepSec = DynoPullDetector.maxPullSec + 10

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        location.distanceFilter = kCLDistanceFilterNone
        location.activityType = .automotiveNavigation
        loadPulls()
    }

    // MARK: Kontrol

    func startSensors() {
        guard !running else { return }
        running = true
        if location.authorizationStatus == .notDetermined {
            location.requestWhenInUseAuthorization()
        }
        refreshAuthorization()
        guard motion.isDeviceMotionAvailable else {
            message = "Sensor gerak tidak tersedia di perangkat ini"
            return
        }
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            self.onMotion(data)
        }
    }

    func stopSensors() {
        guard running else { return }
        running = false
        disarm()
        location.stopUpdatingLocation()
        motion.stopDeviceMotionUpdates()
        imu.removeAll()
        gps.removeAll()
        ecu.removeAll()
        lastImuT = nil
        lastFix = nil
        live = LiveValues()
        trace.removeAll()
    }

    func arm(setup: String, config: DynoConfig, cvt: DynoCvt) {
        self.setup = setup
        self.cvt = cvt
        self.config = config
        detector.reset()
        pending.removeAll()
        message = nil
        armed = true
    }

    func disarm() {
        armed = false
        detector.reset()
        pending.removeAll()
        endLive()
    }

    // MARK: Data masuk

    func onEcu(_ sample: LiveTelemetry) {
        guard running else { return }
        let t = ProcessInfo.processInfo.systemUptime
        ecu.append(DynoEcu(t: t, rpm: sample.rpm))
        guard armed else { return }
        let wasOpen = detector.start != nil
        if let done = detector.feed(t: t, tps: sample.tps) { finish(done) }
        if !wasOpen && detector.start != nil { beginLive() }
    }

    private func onMotion(_ data: CMDeviceMotion) {
        guard running else { return }
        let t = data.timestamp
        // Transpos matriks sikap: dari kerangka HP ke kerangka dunia (z tegak)
        let a = data.userAcceleration
        let r = data.attitude.rotationMatrix
        let x = (r.m11 * a.x + r.m21 * a.y + r.m31 * a.z) * DynoMath.gravity
        let y = (r.m12 * a.x + r.m22 * a.y + r.m32 * a.z) * DynoMath.gravity
        imu.append(DynoImu(t: t, x: x, y: y))
        prune(now: t)

        let dt = min(0.1, max(0, t - (lastImuT ?? t)))
        lastImuT = t
        if armed, let done = detector.tick(t: t) { finish(done) }
        updateLive(t: t, dt: dt, x: x, y: y)
        finishPending(now: t)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard running else { return }
        lastFix = locations.last
        let uptime = ProcessInfo.processInfo.systemUptime
        for fix in locations where fix.speed >= 0 && fix.speedAccuracy >= 0 {
            let t = uptime - Date().timeIntervalSince(fix.timestamp)
            let previous = gps.last?.t ?? 0
            guard t > previous, uptime - t < 5 else { continue }
            gps.append(DynoGps(
                t: t, speedMs: fix.speed, sigmaMs: fix.speedAccuracy,
                courseDeg: fix.course >= 0 ? fix.course : nil
            ))
            liveKalman?.update(speed: fix.speed, sigma: max(0.3, fix.speedAccuracy))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Sementara tidak dapat sinyal: pembaruan tetap berjalan, status GPS dihitung dari umur data
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        refreshAuthorization()
    }

    private func refreshAuthorization() {
        guard running else { return }
        switch location.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            location.startUpdatingLocation()
            updateGpsState(now: ProcessInfo.processInfo.systemUptime)
        case .denied, .restricted:
            gpsState = .denied
        default:
            gpsState = .searching
        }
    }

    private func updateGpsState(now: Double) {
        let next: GpsState
        switch location.authorizationStatus {
        case .denied, .restricted:
            next = .denied
        case .authorizedAlways, .authorizedWhenInUse:
            if location.accuracyAuthorization == .reducedAccuracy {
                next = .reduced
            } else if let last = gps.last, now - last.t < 3, last.sigmaMs <= DynoMath.maxGpsSigmaMs {
                next = .ready
            } else if let fix = lastFix, -fix.timestamp.timeIntervalSinceNow < 10,
                      fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 25 {
                next = .standby
            } else {
                next = .searching
            }
        default:
            next = .searching
        }
        if next != gpsState { gpsState = next }
    }

    private func prune(now: Double) {
        // Buang sekaligus tiap beberapa detik, bukan tiap sampel
        guard let first = imu.first, now - first.t > Self.keepSec + 10 else { return }
        let cut = now - Self.keepSec
        imu.removeAll { $0.t < cut }
        gps.removeAll { $0.t < cut }
        ecu.removeAll { $0.t < cut }
    }

    // MARK: Tampilan live

    private func beginLive() {
        let fix = gps.last
        liveKalman = DynoKalman(speed: fix?.speedMs ?? 0, sigma: max(1.0, fix?.sigmaMs ?? 5))
        liveSum = (0, 0)
        liveAccel = (0, 0)
        message = nil
        trace.removeAll()
    }

    private func endLive() {
        liveKalman = nil
        live.pulling = false
        live.hp = nil
        live.elapsed = 0
    }

    private func updateLive(t: Double, dt: Double, x: Double, y: Double) {
        var hp: Double?
        var speed: Double?
        var elapsed = 0.0
        if let start = detector.start, var kf = liveKalman {
            elapsed = t - start
            liveSum.x += x * dt
            liveSum.y += y * dt
            let k = dt / (0.3 + dt)
            liveAccel.x += k * (x - liveAccel.x)
            liveAccel.y += k * (y - liveAccel.y)
            let norm = (liveSum.x * liveSum.x + liveSum.y * liveSum.y).squareRoot()
            if norm > 0.1 {
                let fx = liveSum.x / norm
                let fy = liveSum.y / norm
                kf.predict(accel: x * fx + y * fy, dt: dt)
                liveKalman = kf
                if elapsed > 0.6 {
                    let a = liveAccel.x * fx + liveAccel.y * fy - kf.b
                    hp = max(0, DynoMath.wheelHp(speedMs: max(0, kf.v), accel: a, config: config))
                }
            }
            speed = max(0, kf.v) * 3.6
        } else if let last = gps.last, t - last.t < 3 {
            speed = last.speedMs * 3.6
        }

        guard t - lastPublishT >= 0.1 else { return }
        lastPublishT = t
        updateGpsState(now: t)
        let next = LiveValues(speedKmh: speed, hp: hp, pulling: detector.start != nil, elapsed: elapsed)
        if next != live { live = next }
        // Hanya saat kecepatan naik, supaya garisnya tidak mundur
        if let hp, let speed, speed >= (trace.last?.speedKmh ?? 0) + 0.3 {
            trace.append(DynoCurvePoint(speedKmh: speed, hp: hp, rpm: Double(ecu.last?.rpm ?? 0)))
        }
    }

    // MARK: Selesai tarikan

    private func finish(_ range: (start: Double, end: Double)) {
        endLive()
        // Bukaan gas sesaat bukan tarikan; abaikan tanpa pesan
        guard range.end - range.start >= 1 else {
            trace.removeAll()
            return
        }
        pending.append(range)
    }

    private func finishPending(now: Double) {
        guard let range = pending.first, now - range.end >= Self.settleSec else { return }
        pending.removeFirst()
        let result = DynoMath.analyze(
            imu: imu, gps: gps, ecu: ecu,
            start: range.start, end: range.end,
            setup: setup, config: config, date: Date()
        )
        switch result {
        case .success(var pull):
            pull.cvt = cvt
            guard save(pull) else {
                message = "Tarikan terbaca, tapi gagal disimpan. Cek sisa memori iPhone"
                return
            }
            pulls.insert(pull, at: 0)
            lastPullId = pull.id
            // Tarikan berikutnya bisa saja sudah mulai
            if !live.pulling { trace.removeAll() }
            message = "Tarikan tersimpan: \(JukenFormat.fixed1(pull.peak?.hp ?? 0)) HP"
        case .failure(let reason):
            message = reason.message
        }
    }

    // MARK: Penyimpanan

    private var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Dyno", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func file(_ id: UUID) -> URL {
        folder.appendingPathComponent("\(id.uuidString).json")
    }

    private func save(_ pull: DynoPull) -> Bool {
        do {
            try JSONEncoder().encode(pull).write(to: file(pull.id), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func loadPulls() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        pulls = urls
            .filter { $0.pathExtension == "json" }
            .compactMap { (url: URL) -> DynoPull? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(DynoPull.self, from: data)
            }
            .sorted { $0.date > $1.date }
    }

    func delete(_ pull: DynoPull) {
        try? FileManager.default.removeItem(at: file(pull.id))
        pulls.removeAll { $0.id == pull.id }
        if lastPullId == pull.id { lastPullId = nil }
    }
}
