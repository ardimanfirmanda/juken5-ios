import Foundation
import CoreBluetooth

struct DiscoveredBLEDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var hasNusService: Bool
}

final class BLETransport: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let nusServiceUUID = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    static let nusRxCharUUID  = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    static let nusTxCharUUID  = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")

    var onStateChange: ((CBManagerState) -> Void)?
    var onDevicesUpdated: (([DiscoveredBLEDevice]) -> Void)?
    var onConnected: ((String) -> Void)?
    var onDisconnected: ((String?) -> Void)?
    var onReceiveData: ((Data) -> Void)?

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var devices: [UUID: DiscoveredBLEDevice] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var rxChar: CBCharacteristic?
    private var autoConnectPreferred = false
    private var scanAllMode = false
    private var lastDeviceID: UUID?

    private func ensureCentral() -> CBCentralManager {
        if let c = central { return c }
        let c = CBCentralManager(delegate: self, queue: .main)
        central = c
        return c
    }

    var isConnected: Bool {
        connectedPeripheral?.state == .connected && rxChar != nil
    }

    /// true bila sedang menyambung atau sudah tersambung ke satu perangkat.
    var hasTarget: Bool { connectedPeripheral != nil }

    /// Sambung ulang ke perangkat terakhir. iOS menunggu sampai perangkat itu kembali dalam jangkauan.
    func reconnectLast() -> Bool {
        guard let id = lastDeviceID, let c = central, c.state == .poweredOn,
              let p = c.retrievePeripherals(withIdentifiers: [id]).first else { return false }
        peripherals[id] = p
        connect(deviceID: id)
        return true
    }

    func startScan(autoConnectJuken: Bool) {
        autoConnectPreferred = autoConnectJuken
        scanAllMode = false
        let c = ensureCentral()
        if c.state == .poweredOn {
            devices.removeAll()
            onDevicesUpdated?([])
            // AllowDuplicatesKey=true penting agar paket ADV_IND (UUID NUS) & SCAN_RSP (Nama Juken5-iOS)
            // keduanya diterima oleh CoreBluetooth tanpa terlewat.
            c.scanForPeripherals(
                withServices: [Self.nusServiceUUID],
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
            )
        }
    }

    func scanAllNearby() {
        autoConnectPreferred = false
        scanAllMode = true
        let c = ensureCentral()
        if c.state == .poweredOn {
            devices.removeAll()
            onDevicesUpdated?([])
            c.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
            )
        }
    }

    func stopScan() {
        central?.stopScan()
    }

    func connect(deviceID: UUID) {
        guard let p = peripherals[deviceID] else { return }
        stopScan()
        autoConnectPreferred = false
        connectedPeripheral = p
        p.delegate = self
        ensureCentral().connect(p, options: nil)
    }

    func disconnect() {
        stopScan()
        autoConnectPreferred = false
        if let p = connectedPeripheral {
            central?.cancelPeripheralConnection(p)
        }
        connectedPeripheral = nil
        rxChar = nil
    }

    func send(_ data: Data) {
        guard let p = connectedPeripheral, p.state == .connected, let rx = rxChar, !data.isEmpty else { return }
        let writeType: CBCharacteristicWriteType = rx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let maxChunk = max(20, p.maximumWriteValueLength(for: writeType))
        var offset = 0
        while offset < data.count {
            let end = min(data.count, offset + maxChunk)
            let sub = data.subdata(in: offset..<end)
            p.writeValue(sub, for: rx, type: writeType)
            offset = end
        }
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        // Bluetooth dimatikan: iOS memutus semua perangkat tanpa memanggil didDisconnectPeripheral
        if central.state != .poweredOn && connectedPeripheral != nil {
            connectedPeripheral = nil
            rxChar = nil
            onDisconnected?("Bluetooth iPhone tidak aktif")
        }
        onStateChange?(central.state)
        if central.state == .poweredOn && autoConnectPreferred && connectedPeripheral == nil {
            central.scanForPeripherals(
                withServices: [Self.nusServiceUUID],
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
            )
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let rssiVal = RSSI.intValue
        guard rssiVal < 0 && rssiVal > -105 else { return }

        let advUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let hasNus = !scanAllMode || advUUIDs.contains(Self.nusServiceUUID)

        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let periphName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let prevName = devices[peripheral.identifier]?.name
        let candidateName = [advName, periphName].compactMap { $0 }.first { !$0.isEmpty }

        guard candidateName != nil || hasNus || !advUUIDs.isEmpty else { return }

        let displayName: String
        if let cName = candidateName {
            displayName = cName
        } else if let pName = prevName, !pName.hasPrefix("ESP32 NUS (") {
            displayName = pName
        } else {
            displayName = "ESP32 NUS (\(peripheral.identifier.uuidString.prefix(6)))"
        }

        let mergedNus = hasNus || (devices[peripheral.identifier]?.hasNusService ?? false)
        peripherals[peripheral.identifier] = peripheral
        let updated = DiscoveredBLEDevice(
            id: peripheral.identifier,
            name: displayName,
            rssi: rssiVal,
            hasNusService: mergedNus
        )
        let changed = devices[peripheral.identifier]?.name != updated.name || devices[peripheral.identifier] == nil
        devices[peripheral.identifier] = updated

        if changed {
            let sorted = devices.values.sorted { a, b in
                let aJuken = a.name.localizedCaseInsensitiveContains("juken")
                let bJuken = b.name.localizedCaseInsensitiveContains("juken")
                if aJuken != bJuken { return aJuken }
                if a.hasNusService != b.hasNusService { return a.hasNusService }
                return a.rssi > b.rssi
            }
            onDevicesUpdated?(sorted)
        }

        // Auto-konek langsung jika nama mengandung Juken ATAU layanan NUS cocok saat filter khusus NUS aktif
        if autoConnectPreferred && connectedPeripheral == nil {
            if displayName.localizedCaseInsensitiveContains("juken") || (!scanAllMode && mergedNus && rssiVal >= -85) {
                connect(deviceID: peripheral.identifier)
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices([Self.nusServiceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        // Pemutusan yang disengaja sudah mengosongkan target, jadi tidak dilaporkan sebagai putus mendadak
        guard connectedPeripheral?.identifier == peripheral.identifier else { return }
        connectedPeripheral = nil
        rxChar = nil
        onDisconnected?(error?.localizedDescription ?? "Gagal menyambung ke Bluetooth BLE")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // Pemutusan yang disengaja sudah mengosongkan target, jadi tidak dilaporkan sebagai putus mendadak
        guard connectedPeripheral?.identifier == peripheral.identifier else { return }
        connectedPeripheral = nil
        rxChar = nil
        onDisconnected?(error?.localizedDescription)
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else {
            onDisconnected?(error?.localizedDescription ?? "Layanan BLE NUS tidak ditemukan")
            return
        }
        var found = false
        for svc in services where svc.uuid == Self.nusServiceUUID {
            found = true
            peripheral.discoverCharacteristics([Self.nusRxCharUUID, Self.nusTxCharUUID], for: svc)
        }
        if !found {
            onDisconnected?("Perangkat BLE bukan ESP32 Juken5-iOS")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let chars = service.characteristics else { return }
        for ch in chars {
            if ch.uuid == Self.nusRxCharUUID {
                rxChar = ch
            } else if ch.uuid == Self.nusTxCharUUID {
                peripheral.setNotifyValue(true, for: ch)
            }
        }
        if rxChar != nil {
            lastDeviceID = peripheral.identifier
            let knownName = devices[peripheral.identifier]?.name ?? peripheral.name ?? "Juken5-iOS"
            onConnected?(knownName)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, characteristic.uuid == Self.nusTxCharUUID, let val = characteristic.value, !val.isEmpty else { return }
        onReceiveData?(val)
    }
}
