import CoreAudio
import CoreMediaIO
import Foundation

/// Benutzt gerade ein Programm die Kamera oder das Mikrofon? Ereignisgesteuert
/// über die Listener von CoreMediaIO und CoreAudio: es wird nichts abgefragt,
/// nichts aufgenommen und keine Berechtigung verlangt. Beim Mikrofon zählen nur
/// Prozesse, die wirklich ein Eingabegerät benutzen: Tonausgabe allein und das
/// Abgreifen des Systemtons nie.
final class CallWatch {
    /// Kamera, Mikrofon, und ob es der erste Stand seit dem Einschalten ist.
    var onChange: (Bool, Bool, Bool) -> Void = { _, _, _ in }

    private var audio: [AudioListener] = []
    private var cameras: [CameraListener] = []
    private(set) var running = false
    private var last: (Bool, Bool)?

    /// macOS hält das Mikrofon für „Hey Siri“ und die Diktiererkennung selbst
    /// offen; das ist kein Anruf und steht auch nicht in der Menüleiste.
    static let system: Set<String> = ["com.apple.CoreSpeech", "com.apple.corespeechd", "com.apple.Siri"]

    /// Ein Gerät, das ein Prozess zur Eingabe benutzt.
    struct InputDevice {
        /// Hat es Eingabe-Streams?
        var input: Bool
        /// Ein zusammengesetztes Gerät (Aggregat)?
        var aggregate: Bool
        /// Steckt in dem Aggregat ein Gerät mit Eingabe? Sonst greift es nur ab.
        var inputPart: Bool

        var records: Bool { input && (!aggregate || inputPart) }
    }

    /// Ein Prozess mit dem, was CoreAudio über seine Eingabe sagt.
    struct Listener {
        var bundle: String
        /// `kAudioProcessPropertyIsRunningInput`; auch 1, wenn nur der
        /// Systemton abgegriffen wird.
        var running: Bool
        var devices: [InputDevice] = []
    }

    /// Ob unter den Prozessen ein Programm ist, das ein Mikrofon benutzt.
    static func microphoneUsed(_ processes: [Listener]) -> Bool {
        processes.contains { $0.running && !system.contains($0.bundle) && $0.devices.contains(where: \.records) }
    }

    func start() {
        guard !running else { return }
        running = true
        last = nil
        attach()
        report()
    }

    func stop() {
        running = false
        audio = []
        cameras = []
    }

    /// Alle Listener neu setzen: Prozesse und Geräte kommen und gehen.
    private func attach() {
        audio = []
        cameras = []
        let system = AudioObjectID(kAudioObjectSystemObject)
        let rebuild: () -> Void = { [weak self] in
            guard let self, running else { return }
            attach()
            report()
        }
        let changed: () -> Void = { [weak self] in self?.report() }
        func listen(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress, _ f: @escaping () -> Void) {
            if let l = AudioListener(id, address, f) { audio.append(l) }
        }
        listen(system, Self.address(kAudioHardwarePropertyProcessObjectList), rebuild)
        listen(system, Self.address(kAudioHardwarePropertyDevices), rebuild)
        for p in Self.objects(kAudioHardwarePropertyProcessObjectList) {
            listen(p, Self.address(kAudioProcessPropertyIsRunningInput), changed)
            listen(p, Self.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput), changed)
        }
        // Zusätzlicher Anstoß: nicht jeder Prozess meldet seine Änderung.
        for d in Self.objects(kAudioHardwarePropertyDevices) where Self.hasInput(d) {
            listen(d, Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere), changed)
        }
        if let l = CameraListener(CMIOObjectID(kCMIOObjectSystemObject), Self.cameraAddress(kCMIOHardwarePropertyDevices), rebuild) {
            cameras.append(l)
        }
        for d in Self.cameraDevices() {
            if let l = CameraListener(d, Self.cameraAddress(kCMIODevicePropertyDeviceIsRunningSomewhere), changed) {
                cameras.append(l)
            }
        }
    }

    private func report() {
        guard running else { return }
        let now = (Self.cameraUsed(), Self.microphoneUsed(Self.processes()))
        if let last, last == now { return }
        let first = last == nil
        last = now
        onChange(now.0, now.1, first)
    }

    // MARK: CoreAudio

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func objects(_ selector: AudioObjectPropertySelector,
                                of object: AudioObjectID = AudioObjectID(kAudioObjectSystemObject),
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func hasInput(_ device: AudioObjectID) -> Bool {
        var a = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr && size > 0
    }

    private static func inputDevice(_ id: AudioObjectID) -> InputDevice {
        var a = address(kAudioDevicePropertyTransportType)
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(id, &a, 0, nil, &size, &transport)
        let aggregate = transport == kAudioDeviceTransportTypeAggregate
            || transport == kAudioDeviceTransportTypeAutoAggregate
        return InputDevice(input: hasInput(id), aggregate: aggregate,
                           inputPart: aggregate && objects(kAudioAggregateDevicePropertyActiveSubDeviceList, of: id)
                               .contains(where: hasInput))
    }

    private static func processes() -> [Listener] {
        objects(kAudioHardwarePropertyProcessObjectList).map { id in
            var a = address(kAudioProcessPropertyIsRunningInput)
            var on: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &on) == noErr, on != 0 else {
                return Listener(bundle: "", running: false)
            }
            var b = address(kAudioProcessPropertyBundleID)
            var name: Unmanaged<CFString>?
            var length = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let found = AudioObjectGetPropertyData(id, &b, 0, nil, &length, &name) == noErr
            return Listener(bundle: found ? name?.takeRetainedValue() as String? ?? "" : "", running: true,
                            devices: objects(kAudioProcessPropertyDevices, of: id, kAudioObjectPropertyScopeInput)
                                .map(inputDevice))
        }
    }

    // MARK: CoreMediaIO

    private static func cameraAddress(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func cameraDevices() -> [CMIOObjectID] {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var a = cameraAddress(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &a, 0, nil, size, &used, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    private static func cameraUsed() -> Bool {
        cameraDevices().contains { id in
            var a = cameraAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
            var on: UInt32 = 0
            var used: UInt32 = 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            return CMIOObjectGetPropertyData(id, &a, 0, nil, size, &used, &on) == noErr && on != 0
        }
    }
}

/// Wie `AudioListener`, für CoreMediaIO.
private final class CameraListener {
    private let object: CMIOObjectID
    private var address: CMIOObjectPropertyAddress
    private let changed: () -> Void
    private static let proc: CMIOObjectPropertyListenerProc = { _, _, _, data in
        let me = Unmanaged<CameraListener>.fromOpaque(data!).takeUnretainedValue()
        DispatchQueue.main.async { [weak me] in me?.changed() }
        return noErr
    }
    private var context: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    init?(_ object: CMIOObjectID, _ address: CMIOObjectPropertyAddress, _ changed: @escaping () -> Void) {
        self.object = object
        self.address = address
        self.changed = changed
        guard CMIOObjectAddPropertyListener(object, &self.address, Self.proc, context) == noErr else { return nil }
    }

    deinit { CMIOObjectRemovePropertyListener(object, &address, Self.proc, context) }
}
