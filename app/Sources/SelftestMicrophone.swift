import AppKit
import CoreAudio

/// Ein Audiosystem zum Nachstellen: Geräte mit und ohne Stummschaltung. Am
/// echten wird nichts verstellt.
final class FakeMicrophones: MicrophoneSystem {
    var device: AudioObjectID? = 1
    /// Je Gerät die Elemente mit Stummschaltung und ihr Stand.
    var mutes: [AudioObjectID: [UInt32: Bool]] = [1: [0: false]]
    private var changedDevice: () -> Void = {}
    private var changedMute: () -> Void = {}
    private(set) var watched: AudioObjectID?

    func defaultInput() -> AudioObjectID? { device }
    func mute(_ device: AudioObjectID, _ element: UInt32) -> Bool? { mutes[device]?[element] }
    func setMute(_ device: AudioObjectID, _ element: UInt32, _ on: Bool) { mutes[device]?[element] = on }
    func watch(_ device: AudioObjectID?, _ elements: [UInt32], devices: @escaping () -> Void,
               mutes: @escaping () -> Void) -> [Any] {
        watched = device
        changedDevice = devices
        changedMute = mutes
        return []
    }

    /// Jemand anders schaltet um: eine Taste oder ein Programm.
    func someoneMutes(_ on: Bool) {
        if let device { mutes[device]?.keys.forEach { mutes[device]?[$0] = on } }
        changedMute()
    }

    func use(_ id: AudioObjectID?) {
        device = id
        changedDevice()
    }
}

extension Selftest {
    /// Punkt, Druck, Umschalten von außen und ein anderes Gerät, mit
    /// nachgestelltem Audiosystem.
    static func microphone() {
        let s = Stage()
        let fake = FakeMicrophones()
        let services = s.bar.services
        services.microphone = Microphone(fake)
        services.microphone.listen(true)
        s.engine.command(["cmd": "mic", "cause": "read", "muted": services.microphone.muted()])
        s.settle()
        services.calls.onChange(false, false, true)
        s.run(1)
        let rest = s.snap("Ruhe")
        services.calls.onChange(false, true, false)
        s.run(9)
        let live = s.snap("Punkt")
        check("in Benutzung", "Punkt", "\(s.orange) Pixel", live != rest && s.orange > 0)
        s.expectRest("Punkt")
        s.forget()
        s.engine.command(["cmd": "action", "name": "mic"])
        // Frage, Setzen und Antwort gehen je über ein Bild.
        s.run(0.05)
        s.run(0.05)
        s.run(0.8)
        s.snap("Druck: stumm")
        check("Kürzel", "stumm, Meldung",
              "stumm \(fake.mutes[1]?[0] == true), \(list(s.saw("hud")))", fake.mutes[1]?[0] == true && !s.saw("hud").isEmpty)
        s.run(8)
        let muted = s.snap("durchgestrichen")
        check("nach der Meldung", "durchgestrichenes Mikrofon", muted == live || muted == rest ? "nein" : "ja",
              muted != live && muted != rest)
        s.expectRest("stumm")
        s.forget()
        fake.someoneMutes(false)
        s.run(0.8)
        check("von außen eingeschaltet", "Meldung", list(s.saw("hud")), !s.saw("hud").isEmpty)
        s.run(8)
        s.expectRest("wieder an", like: live)
        s.forget()
        fake.mutes[2] = [1: true, 2: true]
        fake.use(2)
        s.run(1)
        check("anderes Gerät, stumm", "keine Meldung, durchgestrichen", "\(list(s.saw("hud"))), Bild \(s.bytes == muted ? "wie stumm" : "anders")",
              s.saw("hud").isEmpty && s.bytes == muted && fake.watched == 2)
        fake.mutes[3] = [:]
        fake.use(3)
        s.forget()
        s.engine.command(["cmd": "action", "name": "mic"])
        s.run(0.8)
        check("Gerät ohne Stummschaltung", "Meldung, Punkt bleibt orange", list(s.saw("hud")), !s.saw("hud").isEmpty)
        s.run(8)
        s.expectRest("nicht stummschaltbar", like: live)
        services.calls.onChange(false, false, false)
        s.run(2)
        check("nicht mehr in Benutzung", "kein Punkt", "\(s.orange) Pixel", s.orange == 0)
        s.expectRest("nicht mehr in Benutzung")
    }
}
