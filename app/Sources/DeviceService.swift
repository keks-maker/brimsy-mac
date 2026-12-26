import Foundation
import IOKit

/// Akkustände auf Anfrage: IORegistry (Magic Mouse, Tastatur, Trackpad) und
/// `system_profiler` (Kopfhörer und was sonst über Bluetooth meldet).
final class DeviceService {
    var onReadings: ([[String: Any]]) -> Void = { _ in }
    private let queue = DispatchQueue(label: "de.keks.brimsy.devices", qos: .utility)
    private var busy = false

    func refresh() {
        guard !busy else { return }
        busy = true
        queue.async { [weak self] in
            let found = DeviceParser.merge(Self.profiler(), Self.registry())
            DispatchQueue.main.async {
                self?.busy = false
                self?.onReadings(found)
            }
        }
    }

    private static func profiler() -> [[String: Any]] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return DeviceParser.bluetooth(data)
    }

    private static func registry() -> [[String: Any]] {
        var out: [[String: Any]] = []
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) == KERN_SUCCESS
        else { return out }
        defer { IOObjectRelease(it) }
        while case let service = IOIteratorNext(it), service != 0 {
            defer { IOObjectRelease(service) }
            let prop = { (k: String) in IORegistryEntryCreateCFProperty(service, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            guard let percent = prop("BatteryPercent") as? Int, let name = prop("Product") as? String else { continue }
            out.append(["id": prop("DeviceAddress") as? String ?? name, "name": name, "kind": DeviceParser.kind(name), "percent": percent])
        }
        return out
    }
}
