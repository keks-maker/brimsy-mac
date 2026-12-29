import XCTest

final class CallWatchTests: XCTestCase {
    private let microphone = CallWatch.InputDevice(input: true, aggregate: false, inputPart: false)

    private func process(_ bundle: String, _ devices: [CallWatch.InputDevice], running: Bool = true) -> CallWatch.Listener {
        CallWatch.Listener(bundle: bundle, running: running, devices: devices)
    }

    func testAProgramThatUsesAMicrophoneCounts() {
        XCTAssertFalse(CallWatch.microphoneUsed([]))
        XCTAssertFalse(CallWatch.microphoneUsed([process("com.apple.Music", [microphone], running: false)]), "Tonausgabe allein")
        XCTAssertTrue(CallWatch.microphoneUsed([process("us.zoom.xos", [microphone])]))
    }

    func testTappingTheSystemSoundIsNoMicrophone() {
        XCTAssertFalse(CallWatch.microphoneUsed([process("com.example.mixer", [])]), "Abgriff ohne Gerät")
        let tap = CallWatch.InputDevice(input: true, aggregate: true, inputPart: false)
        XCTAssertFalse(CallWatch.microphoneUsed([process("com.example.mixer", [tap])]), "Aggregat nur zum Abgreifen")
        let joined = CallWatch.InputDevice(input: true, aggregate: true, inputPart: true)
        XCTAssertTrue(CallWatch.microphoneUsed([process("us.zoom.xos", [joined])]), "Aggregat mit Mikrofon")
    }

    func testTheSystemsOwnListeningDoesNotCount() {
        XCTAssertFalse(CallWatch.microphoneUsed([process("com.apple.CoreSpeech", [microphone])]), "Hey Siri")
        XCTAssertTrue(CallWatch.microphoneUsed([process("com.apple.CoreSpeech", [microphone]),
                                                process("us.zoom.xos", [microphone])]))
    }

    func testStartingReportsAFirstStateOnceAndStopSilences() {
        let watch = CallWatch()
        var seen: [Bool] = []
        watch.onChange = { _, _, first in seen.append(first) }
        watch.start()
        watch.start()
        XCTAssertEqual(seen, [true])
        watch.stop()
        watch.start()
        XCTAssertEqual(seen, [true, true], "nach dem Einschalten zählt, was lief, wieder nicht")
        watch.stop()
    }
}
