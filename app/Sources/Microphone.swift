import CoreAudio
import Foundation

/// Was Brimsy vom Audiosystem braucht, um das Mikrofon stummzuschalten; in den
/// Tests nachgestellt.
protocol MicrophoneSystem {
    func defaultInput() -> AudioObjectID?
    /// Stumm im Eingabebereich; `nil`, wenn das Element das nicht kennt.
    func mute(_ device: AudioObjectID, _ element: UInt32) -> Bool?
    func setMute(_ device: AudioObjectID, _ element: UInt32, _ on: Bool)
    /// Meldet ein anderes Gerät und das Umschalten, bis die Rückgabe wegfällt.
    func watch(_ device: AudioObjectID?, _ elements: [UInt32], devices: @escaping () -> Void,
               mutes: @escaping () -> Void) -> [Any]
}

/// Das Mikrofon, das macOS als Eingabe benutzt, stumm oder nicht. Nur die
/// Stummschaltung des Geräts: nichts wird aufgenommen und keine Berechtigung
/// verlangt. Ein Gerät ohne sie bleibt, wie es ist, und wird als hörend
/// gemeldet. Beim Start und Beenden wird nichts verstellt.
final class Microphone {
    /// "change": jemand hat umgeschaltet; "device": ein anderes Gerät.
    var onChange: (String) -> Void = { _ in }
    private let system: MicrophoneSystem
    private var tokens: [Any] = []
    private(set) var listening = false

    init(_ system: MicrophoneSystem = CoreAudioMicrophones()) {
        self.system = system
    }

    /// Die Elemente mit Stummschaltung: das ganze Gerät oder seine Kanäle.
    private func elements(_ device: AudioObjectID) -> [UInt32] {
        if system.mute(device, 0) != nil { return [0] }
        return (1...32).filter { system.mute(device, $0) != nil }
    }

    /// Je Gerät, ob es stumm ist; leer ohne Mikrofon.
    func muted() -> [Bool] {
        guard let device = system.defaultInput() else { return [] }
        let values = elements(device).compactMap { system.mute(device, $0) }
        return [!values.isEmpty && values.allSatisfy { $0 }]
    }

    func set(muted: Bool) {
        guard let device = system.defaultInput() else { return }
        elements(device).forEach { system.setMute(device, $0, muted) }
    }

    func listen(_ on: Bool) {
        guard on != listening else { return }
        listening = on
        tokens = []
        if on { bind() }
    }

    private func bind() {
        let device = system.defaultInput()
        tokens = system.watch(device, device.map(elements) ?? [], devices: { [weak self] in
            // Auch dasselbe Gerät neu: nach dem Abziehen meldet das alte nichts.
            guard let self, listening else { return }
            bind()
            onChange("device")
        }, mutes: { [weak self] in
            guard let self, listening else { return }
            onChange("change")
        })
    }
}

/// CoreAudio, nur über Ereignisse.
struct CoreAudioMicrophones: MicrophoneSystem {
    private func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                         _ element: UInt32 = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    func defaultInput() -> AudioObjectID? {
        var a = address(kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let ok = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr
        return ok && id != kAudioObjectUnknown ? id : nil
    }

    func mute(_ device: AudioObjectID, _ element: UInt32) -> Bool? {
        var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, element)
        var on: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(device, &a),
              AudioObjectGetPropertyData(device, &a, 0, nil, &size, &on) == noErr else { return nil }
        return on != 0
    }

    func setMute(_ device: AudioObjectID, _ element: UInt32, _ on: Bool) {
        var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, element)
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &a, &settable) == noErr, settable.boolValue else { return }
        var value: UInt32 = on ? 1 : 0
        if AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) != noErr {
            NSLog("brimsy: microphone: macOS did not mute it")
        }
    }

    func watch(_ device: AudioObjectID?, _ elements: [UInt32], devices: @escaping () -> Void,
               mutes: @escaping () -> Void) -> [Any] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var tokens = [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices].compactMap {
            AudioListener(system, address($0, kAudioObjectPropertyScopeGlobal), devices)
        }
        if let device {
            tokens += elements.compactMap {
                AudioListener(device, address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, $0), mutes)
            }
        }
        return tokens
    }
}
