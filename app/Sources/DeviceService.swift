import Foundation
import IOKit
import IOKit.ps

/// Geräte und Akkustände auf Anfrage: `system_profiler` (was über Bluetooth
/// verbunden ist), IORegistry (Magic Mouse, Tastatur, Trackpad) und die
/// Zubehör-Stromquellen (auch Bluetooth LE).
final class DeviceService {
    var onReadings: ([[String: Any]]) -> Void = { _ in }
    private let queue = DispatchQueue(label: "de.keks.brimsy.devices", qos: .utility)
    /// Nur auf `queue`.
    private var memory = DeviceMemory()
    /// Wer auf den nächsten Lauf wartet: alle gemeinsam bekommen einen.
    private var waiting: [(Round) -> Void] = []
    private var running = false
    private var refreshing = false
    /// Der eine Nachlauf, wenn `system_profiler` nachhinkt.
    private var followUp: DispatchWorkItem?
    /// Nur die Geräteseite nimmt, was der Nachlauf bringt (auch die
    /// Akkuwarnung gibt es nur mit ihr). Verbindungsmeldungen fragen selbst nach.
    var follows = false {
        didSet { if !follows { followUp?.cancel() } }
    }
    private static let followUpAfter: TimeInterval = 5

    struct Round {
        var readings: [[String: Any]]
        var known: [DeviceParser.Known]
        var memory: DeviceMemory
        /// `system_profiler` sollte noch einmal gefragt werden.
        var outdated = false
        /// Er hinkt nach: in ein paar Sekunden noch einmal.
        var again = false
    }

    /// Nach einer Meldung über Zubehör: die billigen Quellen. `system_profiler`
    /// nur, wenn er noch nie lief oder sich an Kopfhörern Anwesenheit oder Laden
    /// geändert hat (ins Case gelegt, herausgenommen).
    func update() {
        round(profiler: false, carry: true) { [weak self] round in
            if round.outdated { self?.refresh() } else { self?.onReadings(round.readings) }
        }
    }

    /// Die Runde der Geräteseite.
    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        lookup { [weak self] round in
            self?.refreshing = false
            self?.onReadings(round.readings)
        }
    }

    /// Alle Quellen, mit `system_profiler`; die Antwort kommt auf dem Hauptthread.
    /// Wer während eines Laufs fragt, bekommt den nächsten.
    func lookup(_ done: @escaping (Round) -> Void) {
        waiting.append(done)
        guard !running else { return }
        running = true
        // Erst im nächsten Durchgang: was zugleich ansteht, teilt sich den Lauf.
        DispatchQueue.main.async { [weak self] in self?.run() }
    }

    private func run() {
        let callers = waiting
        waiting = []
        // Ein neuer Wunsch der Seite (etwa nach einem Trennen) gilt ab jetzt.
        refreshing = false
        round(profiler: true) { [weak self] round in
            callers.forEach { $0(round) }
            guard let self else { return }
            if waiting.isEmpty { running = false } else { run() }
        }
    }

    /// Nur die billigen Quellen, ohne eigenen Prozess.
    func glance(_ done: @escaping (Round) -> Void) {
        round(profiler: false, done)
    }

    private func round(profiler: Bool, carry: Bool = false, _ done: @escaping (Round) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let fresh = profiler ? Self.profiler() : nil
            let accessories = Self.accessories()
            let found = memory.round(fresh: fresh, asked: profiler, carry: carry, registry: Self.registry(),
                                     accessories: accessories, addresses: Self.addresses())
            let round = Round(readings: found.readings, known: found.known, memory: memory,
                              outdated: memory.outdated(accessories), again: memory.again)
            DispatchQueue.main.async { [weak self] in
                if round.again, self?.follows == true { self?.followLater() }
                done(round)
            }
        }
    }

    private func followLater() {
        followUp?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        followUp = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.followUpAfter, execute: work)
    }

    static func profiler() -> [DeviceParser.Known]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return DeviceParser.parse(data)
    }

    private static func services(_ kind: String, _ each: (io_service_t) -> Void) {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kind), &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        while case let service = IOIteratorNext(it), service != 0 {
            each(service)
            IOObjectRelease(service)
        }
    }

    static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func registry() -> [DeviceParser.Registry] {
        var out: [DeviceParser.Registry] = []
        services("AppleDeviceManagementHIDEventService") { s in
            guard let percent = property(s, "BatteryPercent") as? Int, let name = property(s, "Product") as? String else { return }
            out.append(.init(name: name, address: property(s, "DeviceAddress") as? String, percent: percent))
        }
        return out
    }

    /// Bluetooth LE kennt eine Stromquelle nur unter der Kennung des HID-Geräts.
    static func addresses() -> [String: String] {
        var out: [String: String] = [:]
        services("IOHIDDevice") { s in
            if let id = property(s, "PhysicalDeviceUniqueID") as? String, let address = property(s, "DeviceAddress") as? String {
                out[id] = address
            }
        }
        return out
    }

    /// Nicht öffentlich deklariert: fehlt die Funktion, bleiben die anderen Quellen.
    static func accessories() -> [DeviceParser.Accessory] {
        typealias Copy = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
        let accessorySources: Int32 = 4
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPSCopyPowerSourcesByType"),
              let info = unsafeBitCast(symbol, to: Copy.self)(accessorySources)?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as [CFTypeRef]? else { return [] }
        return list.compactMap {
            (IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]).flatMap(DeviceParser.Accessory.init)
        }
    }
}
