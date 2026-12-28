import Foundation
import IOKit

/// Sagt, wenn ein Gerät kommt oder geht: Ereignisse der IORegistry für
/// Eingabegeräte. Nichts davon braucht eine Berechtigung; es wird keine Eingabe gelesen.
final class GearService {
    var onNotice: ([String: Any]) -> Void = { _ in }

    private let devices: DeviceService
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var book = GearBook()
    /// Unter welcher `id` ein Gerät gemeldet wurde, für seinen Abschied.
    private var told: [String: String] = [:]
    /// Verbunden, aber noch nicht gemeldet.
    private var pending: [String: Pending] = [:]
    private var scheduled: DispatchWorkItem?

    private struct Pending {
        var device: DeviceParser.HID
        var present: Bool
        var since = Date()
        var attempt = 0
        var due: Date { since + (present ? 0 : GearService.waits[attempt]) }
    }

    /// Ab dem Verbinden: macOS kennt den Akkustand oft erst etwas später.
    private static let waits: [Double] = [0.5, 2, 5]
    private static let audioWaits: [Double] = [0, 1, 2.5]

    init(devices: DeviceService) {
        self.devices = devices
    }

    func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()
        var came: io_iterator_t = 0
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("IOHIDDevice"), { me, it in
            Unmanaged<GearService>.fromOpaque(me!).takeUnretainedValue().arrived(it, present: false)
        }, me, &came)
        var left: io_iterator_t = 0
        IOServiceAddMatchingNotification(port, kIOTerminatedNotification, IOServiceMatching("IOHIDDevice"), { me, it in
            Unmanaged<GearService>.fromOpaque(me!).takeUnretainedValue().departed(it)
        }, me, &left)
        iterators = [came, left]
        // Erst das Abholen schaltet die Meldungen scharf; was schon da ist, schweigt.
        arrived(came, present: true)
        departed(left)
    }

    func stop() {
        guard let port else { return }
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        IONotificationPortDestroy(port)
        self.port = nil
        book.clear()
        told = [:]
        pending = [:]
        scheduled?.cancel()
    }

    private static func read(_ service: io_service_t) -> DeviceParser.HID {
        let get = { DeviceService.property(service, $0) }
        let pairs = get("DeviceUsagePairs") as? [[String: Any]] ?? []
        return DeviceParser.HID(
            name: get("Product") as? String ?? "", address: get("DeviceAddress") as? String,
            uniqueID: get("PhysicalDeviceUniqueID") as? String,
            vendor: get("VendorID") as? Int, product: get("ProductID") as? Int,
            transport: get("Transport") as? String ?? "", builtIn: get("Built-In") as? Bool ?? false,
            usages: pairs.compactMap { p in
                guard let page = p["DeviceUsagePage"] as? Int, let usage = p["DeviceUsage"] as? Int else { return nil }
                return [page, usage]
            })
    }

    private static func entry(_ service: io_service_t) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(service, &id)
        return id
    }

    private func arrived(_ it: io_iterator_t, present: Bool) {
        while case let service = IOIteratorNext(it), service != 0 {
            defer { IOObjectRelease(service) }
            let device = Self.read(service)
            if device.announces, book.add(Self.entry(service), key: device.key) {
                pending[device.key] = Pending(device: device, present: present)
            }
        }
        schedule()
    }

    private func departed(_ it: io_iterator_t) {
        while case let service = IOIteratorNext(it), service != 0 {
            defer { IOObjectRelease(service) }
            guard let key = book.remove(Self.entry(service)) else { continue }
            pending[key] = nil
            if let id = told.removeValue(forKey: key) {
                onNotice(["cmd": "gear", "id": id, "connected": false])
            }
        }
    }

    /// Ein Lauf für alle, die anstehen: zum frühesten Zeitpunkt.
    private func schedule() {
        scheduled?.cancel()
        guard let due = pending.values.map(\.due).min() else { return }
        let work = DispatchWorkItem { [weak self] in self?.announce() }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, due.timeIntervalSinceNow), execute: work)
    }

    /// Erst die billigen Quellen; `system_profiler` nur für ein Gerät, das noch
    /// nie bekannt war (beim ersten und beim letzten Versuch).
    private func announce() {
        let due = pending.filter { $0.value.due <= Date() + 0.1 }.keys
        guard !due.isEmpty else { return schedule() }
        let keys = Array(due)
        devices.glance { [weak self] round in
            guard let self, port != nil else { return }
            let unknown = keys.contains { key in
                guard let p = self.pending[key], !round.memory.knows(p.device.address) else { return false }
                return p.attempt == 0 || p.attempt == Self.waits.count - 1
            }
            if unknown {
                devices.lookup { [weak self] in self?.settle(keys, $0) }
            } else {
                settle(keys, round)
            }
        }
    }

    private func settle(_ keys: [String], _ round: DeviceService.Round) {
        guard port != nil else { return }
        for key in keys {
            guard var p = pending[key] else { continue }
            let notice = DeviceParser.notice(p.device, readings: round.readings, known: round.known)
            if !p.present, notice?["battery"] == nil, p.attempt + 1 < Self.waits.count {
                p.attempt += 1
                pending[key] = p
                continue
            }
            pending[key] = nil
            guard let notice, let id = notice["id"] as? String else { continue }
            told[key] = id
            onNotice(notice.merging(["present": p.present, "age": Date().timeIntervalSince(p.since)]) { a, _ in a })
        }
        schedule()
    }

    /// Kopfhörer kommen über CoreAudio; hier kommen nur Kennung und Akku dazu.
    func headphones(_ name: String, wireless: Bool, attempt: Int = 0) {
        let plain: [String: Any] = ["cmd": "headphones", "name": name]
        guard wireless else { return onNotice(plain) }
        let delay = Self.audioWaits[attempt] - (attempt > 0 ? Self.audioWaits[attempt - 1] : 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.devices.lookup { round in
                guard let self else { return }
                // Der Lauf ist bezahlt: die Geräteseite bekommt ihn auch.
                self.devices.onReadings(round.readings)
                let found = round.readings.first { $0["name"] as? String == name }
                if found == nil, attempt + 1 < Self.audioWaits.count {
                    self.headphones(name, wireless: wireless, attempt: attempt + 1)
                } else {
                    var notice = plain
                    notice["id"] = found?["id"]
                    notice["battery"] = found?["percent"]
                    self.onNotice(notice)
                }
            }
        }
    }
}
