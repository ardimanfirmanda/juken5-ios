import Foundation
import CoreBluetooth

struct DiscoveredBLEDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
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

    private func ensureCentral() -> CBCentralManager {
        if let c = central { return c }
        let c = CBCentralManager(delegate: self, queue: .main)
        central = c
        return c
    }

    var isConnected: Bool {
        connectedPeripheral?.state == .connected && rxChar != nil
    }

    func startScan(autoConnectJuken: Bool) {
        autoConnectPreferred = autoConnectJuken
        let c = ensureCentral()
        if c.state == .poweredOn {
            devices.removeAll()
            onDevicesUpdated?([])
            c.scanForPeripherals(withServices: [Self.nusServiceUUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
    }

    func scanAllNearby() {
        autoConnectPreferred = false
        let c = ensureCentral()
        if c.state == .poweredOn {
            devices.removeAll()
            onDevicesUpdated?([])
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
    }

    func stopScan() {
        central?.stopScan()
    }

    func connect(deviceID: UUID) {
        guard let p = peripherals[deviceID] else { return }
        stopScan()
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
        onStateChange?(central.state)
        if central.state == .poweredOn && autoConnectPreferred && connectedPeripheral == nil {
            central.scanForPeripherals(withServices: [Self.nusServiceUUID], options: nil)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let rawName = advName ?? peripheral.name ?? ""
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || advertisementData[CBAdvertisementDataServiceUUIDsKey] != nil else { return }

        let displayName = trimmed.isEmpty ? "BLE NUS (\(peripheral.identifier.uuidString.prefix(6)))" : trimmed
        peripherals[peripheral.identifier] = peripheral
        devices[peripheral.identifier] = DiscoveredBLEDevice(
            id: peripheral.identifier,
            name: displayName,
            rssi: RSSI.intValue
        )
        let sorted = devices.values.sorted { a, b in
            let aJuken = a.name.localizedCaseInsensitiveContains("juken")
            let bJuken = b.name.localizedCaseInsensitiveContains("juken")
            if aJuken != bJuken { return aJuken }
            return a.rssi > b.rssi
        }
        onDevicesUpdated?(sorted)

        if autoConnectPreferred && connectedPeripheral == nil && displayName.localizedCaseInsensitiveContains("juken") {
            autoConnectPreferred = false
            connect(deviceID: peripheral.identifier)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices([Self.nusServiceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if connectedPeripheral?.identifier == peripheral.identifier {
            connectedPeripheral = nil
            rxChar = nil
        }
        onDisconnected?(error?.localizedDescription ?? "Gagal menyambung ke BLE")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if connectedPeripheral?.identifier == peripheral.identifier {
            connectedPeripheral = nil
            rxChar = nil
        }
        onDisconnected?(error?.localizedDescription)
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else {
            onDisconnected?(error?.localizedDescription ?? "Layanan NUS tidak ditemukan")
            return
        }
        for svc in services where svc.uuid == Self.nusServiceUUID {
            peripheral.discoverCharacteristics([Self.nusRxCharUUID, Self.nusTxCharUUID], for: svc)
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
            onConnected?(peripheral.name ?? "Juken5-iOS")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, characteristic.uuid == Self.nusTxCharUUID, let val = characteristic.value, !val.isEmpty else { return }
        onReceiveData?(val)
    }
}
