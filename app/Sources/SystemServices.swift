import AppKit
import AudioToolbox
import CoreAudio
import IOKit.ps
import Network

/// Ein Listener von CoreAudio, der sich wieder entfernen lässt: die Variante
/// mit Funktionszeiger erkennt ihn sicher wieder, ein Swift-Block nicht.
final class AudioListener {
    let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let changed: () -> Void
    private static let proc: AudioObjectPropertyListenerProc = { _, _, _, data in
        let me = Unmanaged<AudioListener>.fromOpaque(data!).takeUnretainedValue()
        DispatchQueue.main.async { [weak me] in me?.changed() }
        return noErr
    }
    private var context: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    init?(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ changed: @escaping () -> Void) {
        self.object = object
        self.address = address
        self.changed = changed
        guard AudioObjectAddPropertyListener(object, &self.address, Self.proc, context) == noErr else { return nil }
    }

    deinit { AudioObjectRemovePropertyListener(object, &address, Self.proc, context) }
}

/// Lautstärke, Stummschaltung und das Ausgabegerät (Kopfhörer), über die
/// Ereignisse von CoreAudio.
final class AudioService {
    var onVolume: (Float, Bool) -> Void = { _, _ in }
    /// Name, und ob es ein Funkgerät ist (dann gibt es vielleicht einen Akku).
    var onHeadphones: (String, Bool) -> Void = { _, _ in }

    private var device = AudioObjectID(kAudioObjectUnknown)
    private var listeners: [AudioListener] = []
    private var running = false

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func listen(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ f: @escaping () -> Void) {
        if let l = AudioListener(id, addr, f) { listeners.append(l) }
    }

    private func get<T>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = addr, value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    private var volumeAddress: AudioObjectPropertyAddress {
        Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    }
    private var muteAddress: AudioObjectPropertyAddress { Self.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput) }

    func start() {
        guard !running else { return }
        running = true
        let system = AudioObjectID(kAudioObjectSystemObject)
        listen(system, Self.address(kAudioHardwarePropertyDefaultOutputDevice)) { [weak self] in self?.attach(changed: true) }
        attach(changed: false)
    }

    func stop() {
        running = false
        remove { _ in true }
    }

    /// Entfernt wird beim Loslassen.
    private func remove(_ which: (AudioObjectID) -> Bool) {
        listeners.removeAll { which($0.object) }
    }

    private func attach(changed: Bool) {
        let system = AudioObjectID(kAudioObjectSystemObject)
        // Die Listener des alten Geräts entfernen, der für das Standardgerät bleibt.
        remove { $0 != system }
        device = get(system, Self.address(kAudioHardwarePropertyDefaultOutputDevice), AudioObjectID(0)) ?? 0
        guard device != 0 else { return }
        listen(device, volumeAddress) { [weak self] in self?.report() }
        listen(device, muteAddress) { [weak self] in self?.report() }
        report()
        if changed, isHeadphones { onHeadphones(name, isWireless) }
    }

    private var name: String {
        var a = Self.address(kAudioObjectPropertyName)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr else { return "" }
        return value?.takeRetainedValue() as String? ?? ""
    }

    private var isWireless: Bool {
        let transport: UInt32 = get(device, Self.address(kAudioDevicePropertyTransportType), 0) ?? 0
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private var isHeadphones: Bool {
        if isWireless { return true }
        // Die Klinkenbuchse meldet die Datenquelle 'hdpn'.
        let source: UInt32 = get(device, Self.address(kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput), 0) ?? 0
        return source == 0x6864_706E
    }

    private func report() {
        guard let v: Float32 = get(device, volumeAddress, 0) else { return }
        let muted: UInt32 = get(device, muteAddress, 0) ?? 0
        onVolume(v, muted != 0)
    }

    private func set<T>(_ addr: AudioObjectPropertyAddress, _ value: T) {
        var a = addr, v = value
        _ = withUnsafePointer(to: &v) { AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<T>.size), $0) }
    }

    func setVolume(_ level: Float) { set(volumeAddress, Float32(level)) }
    func setMuted(_ on: Bool) { set(muteAddress, UInt32(on ? 1 : 0)) }
}

/// Netzteil und Akku über IOKit.
final class PowerService {
    var onPower: ([String: Any]) -> Void = { _ in }
    private var source: CFRunLoopSource?

    func start() {
        guard source == nil else { return }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ ctx in
            Unmanaged<PowerService>.fromOpaque(ctx!).takeUnretainedValue().report()
        }, ctx)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
        report()
    }

    private func report() {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let list = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        var out: [String: Any] = ["has_battery": false, "ac_online": true,
                                  "saver": ProcessInfo.processInfo.isLowPowerModeEnabled]
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            out["has_battery"] = true
            out["percent"] = d[kIOPSCurrentCapacityKey] as? Int
            out["charging"] = d[kIOPSIsChargingKey] as? Bool ?? false
            out["ac_online"] = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        }
        onPower(out)
    }
}

/// Internet da oder weg.
final class NetworkService {
    var onChange: (Bool, Bool) -> Void = { _, _ in }
    private var monitor: NWPathMonitor?

    func start() {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] p in
            self?.onChange(p.status == .satisfied, p.usesInterfaceType(.wifi))
        }
        m.start(queue: .main)
        monitor = m
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }
}

/// Helligkeit über das private DisplayServices-Framework; nur Bildschirme, die
/// macOS selbst regelt (eingebaut oder von Apple).
final class BrightnessService {
    var onBrightness: (Int) -> Void = { _ in }
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Register = @convention(c) (CGDirectDisplayID, CGDirectDisplayID, CFNotificationCallback) -> Int32
    private typealias Unregister = @convention(c) (CGDirectDisplayID, CGDirectDisplayID) -> Int32
    private static weak var current: BrightnessService?
    private var display: CGDirectDisplayID?
    private let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    private func symbol<T>(_ name: String, _: T.Type) -> T? {
        guard let handle, let s = dlsym(handle, name) else { return nil }
        return unsafeBitCast(s, to: T.self)
    }

    private func read(_ d: CGDirectDisplayID) -> Float? {
        var v: Float = 0
        guard let get = symbol("DisplayServicesGetBrightness", Get.self), get(d, &v) == 0 else { return nil }
        return v
    }

    func start() {
        guard display == nil else { return }
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var n: UInt32 = 0
        CGGetActiveDisplayList(8, &ids, &n)
        guard let d = ids.prefix(Int(n)).first(where: { read($0) != nil }),
              let register = symbol("DisplayServicesRegisterForBrightnessChangeNotifications", Register.self) else { return }
        Self.current = self
        display = d
        _ = register(d, d) { _, _, _, _, _ in
            DispatchQueue.main.async { BrightnessService.current?.report() }
        }
        report()
    }

    func stop() {
        if let d = display, let unregister = symbol("DisplayServicesUnregisterForBrightnessChangeNotifications", Unregister.self) {
            _ = unregister(d, d)
        }
        display = nil
    }

    private func report() {
        if let d = display, let v = read(d) { onBrightness(Int((v * 100).rounded())) }
    }
}

/// Die Feststelltaste. Ohne Bedienungshilfen meldet macOS die Tasten anderer
/// Programme nicht.
final class CapsLockService {
    var onCaps: (Bool) -> Void = { _ in }
    private var monitors: [Any] = []

    func start() {
        guard monitors.isEmpty else { return }
        let handle = { [weak self] (e: NSEvent) in
            guard e.keyCode == 57 else { return }
            self?.onCaps(e.modifierFlags.contains(.capsLock))
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handle) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { handle($0); return $0 }) { monitors.append(m) }
        onCaps(NSEvent.modifierFlags.contains(.capsLock))
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}
