import CoreAudio
import XCTest

final class MicrophoneTests: XCTestCase {
    private let fake = FakeMicrophones()
    private lazy var microphone = Microphone(fake)

    func testWithoutAMicrophoneThereIsNothingToMute() {
        fake.device = nil
        XCTAssertEqual(microphone.muted(), [])
        microphone.set(muted: true)
        XCTAssertEqual(fake.mutes[1]?[0], false)
    }

    func testTheDeviceInUseIsMutedAndNoOther() {
        fake.mutes[2] = [0: false]
        microphone.set(muted: true)
        XCTAssertEqual(microphone.muted(), [true])
        XCTAssertEqual(fake.mutes[2]?[0], false)
        microphone.set(muted: false)
        XCTAssertEqual(microphone.muted(), [false])
    }

    func testADeviceThatMutesOnlyItsChannelsMutesAllOfThem() {
        fake.mutes[1] = [1: false, 2: true]
        XCTAssertEqual(microphone.muted(), [false], "ein Kanal hört noch")
        microphone.set(muted: true)
        XCTAssertEqual(fake.mutes[1], [1: true, 2: true])
        XCTAssertEqual(microphone.muted(), [true])
    }

    func testADeviceWithoutMuteStaysAndCountsAsHearing() {
        fake.mutes[1] = [:]
        microphone.set(muted: true)
        XCTAssertEqual(microphone.muted(), [false])
    }

    func testListeningFollowsTheDeviceAndStopsWithoutTouchingIt() {
        var causes: [String] = []
        microphone.onChange = { causes.append($0) }
        fake.mutes[2] = [0: true]
        microphone.listen(true)
        XCTAssertEqual(fake.watched, 1)
        fake.someoneMutes(true)
        fake.use(2)
        XCTAssertEqual(fake.watched, 2)
        XCTAssertEqual(causes, ["change", "device"])
        microphone.listen(false)
        fake.someoneMutes(false)
        fake.use(1)
        XCTAssertEqual(causes.count, 2, "nicht mehr gefragt")
        XCTAssertEqual(fake.mutes[1]?[0], true)
        XCTAssertEqual(fake.mutes[2]?[0], false)
    }

    /// Nur lesen: am echten Audiosystem wird nichts verstellt.
    func testReadingTheRealSystemAsksForNothing() {
        XCTAssertLessThanOrEqual(Microphone().muted().count, 1)
    }
}
