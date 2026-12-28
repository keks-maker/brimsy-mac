import CoreBluetooth
import Foundation

/// Die Funkstrecke über CoreBluetooth. Erst das Anlegen fragt nach der
/// Berechtigung; gescannt und gekoppelt wird nie.
final class LogiBluetooth: NSObject, LogiRadio, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let service = CBUUID(string: "00010000-0000-1000-8000-011F2000046D")
    private static let characteristic = CBUUID(string: "00010001-0000-1000-8000-011F2000046D")

    var onPower: (Bool) -> Void = { _ in }
    var onReady: (UUID) -> Void = { _ in }
    var onData: (UUID, Data) -> Void = { _, _ in }
    var onGone: (UUID) -> Void = { _ in }

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var channels: [UUID: CBCharacteristic] = [:]
    private var handover = LogiHandover()

    /// Abgelehnt, ohne selbst zu fragen.
    static var denied: Bool {
        CBCentralManager.authorization == .denied || CBCentralManager.authorization == .restricted
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func connected() -> [(id: UUID, name: String)] {
        guard central.state == .poweredOn else { return [] }
        return central.retrieveConnectedPeripherals(withServices: [Self.service]).map {
            peripherals[$0.identifier] = $0
            return ($0.identifier, $0.name ?? "")
        }
    }

    func open(_ id: UUID) {
        guard let p = peripherals[id] else { return }
        p.delegate = self
        if handover.open(id) { central.connect(p) }
    }

    func send(_ data: Data, to id: UUID) {
        guard let p = peripherals[id], let c = channels[id], p.state == .connected else { return }
        p.writeValue(data, for: c, type: c.properties.contains(.write) ? .withResponse : .withoutResponse)
    }

    func close(_ id: UUID) {
        channels[id] = nil
        guard let p = peripherals.removeValue(forKey: id) else { return }
        p.delegate = nil
        handover.close(id, connected: central.state == .poweredOn && p.state == .connected)
        if central.state == .poweredOn { central.cancelPeripheralConnection(p) }
    }

    private func gone(_ p: CBPeripheral) {
        close(p.identifier)
        onGone(p.identifier)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            peripherals = [:]
            channels = [:]
            handover = LogiHandover()
        }
        onPower(central.state == .poweredOn)
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        ended(p)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        ended(p)
    }

    private func ended(_ p: CBPeripheral) {
        let end = handover.disconnected(p.identifier)
        if end.reconnect, let next = peripherals[p.identifier] {
            next.delegate = self
            central.connect(next)
        } else if end.lost, peripherals[p.identifier] != nil {
            gone(p)
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] where s.uuid == Self.service { p.discoverCharacteristics([Self.characteristic], for: s) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let c = service.characteristics?.first(where: { $0.uuid == Self.characteristic }) else { return }
        channels[p.identifier] = c
        p.setNotifyValue(true, for: c)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        if error == nil, c.isNotifying { onReady(p.identifier) }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard error == nil, c.uuid == Self.characteristic, let data = c.value else { return }
        onData(p.identifier, data)
    }
}
