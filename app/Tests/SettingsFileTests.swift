import XCTest

final class SettingsFileTests: XCTestCase {
    private var home: URL!
    private var before: [(String, String?)] = []
    private var offline = false

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-file-\(getpid())")
        try? FileManager.default.removeItem(at: home)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("data"), withIntermediateDirectories: true)
        before = ["BRIMSY_HOME", "CLAUDE_CONFIG_DIR", "CODEX_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
        setenv("BRIMSY_HOME", home.appendingPathComponent("data").path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.path, 1)
        setenv("CODEX_HOME", home.path, 1)
        offline = MacServices.offline
        MacServices.offline = true
    }

    override func tearDown() {
        MacServices.offline = offline
        for (name, value) in before { if let value { setenv(name, value, 1) } else { unsetenv(name) } }
        try? FileManager.default.removeItem(at: home)
    }

    func testSavingAndLoadingThroughTheButtonsOfTheWindow() throws {
        _ = NSApplication.shared
        let engine = Engine(exe: Engine.exePath, lang: "de-DE", twelveHours: false, now: 100)
        let model = SettingsModel(bar: BarController(engine: engine))
        let scale = { (engine.state()["settings"] as? [String: Any])?["scale"] as? Double ?? 0 }
        let file = home.appendingPathComponent("copy.json")
        engine.command(["cmd": "set", "settings": ["scale": 1.25, "mascot_name": "Geheim"]])
        XCTAssertEqual(model.saveSettings(to: file), "saved")
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("Geheim"))
        engine.command(["cmd": "set", "settings": ["scale": 1.0]])
        XCTAssertEqual(model.loadSettings(from: file), "loaded")
        XCTAssertEqual(scale(), 1.25)

        XCTAssertEqual(model.saveSettings(to: home.appendingPathComponent("data/settings.json")), "not_saved")
        XCTAssertEqual(model.saveSettings(to: home.appendingPathComponent("DATA/new.json")), "not_saved")
        XCTAssertEqual(model.saveSettings(to: home.appendingPathComponent("missing/new.json")), "not_saved")
        XCTAssertEqual(model.loadSettings(from: home), "not_read", "ein Ordner")
        XCTAssertEqual(model.loadSettings(from: home.appendingPathComponent("nothing.json")), "not_read")
        try Data(count: 3 * SettingsModel.fileLimit).write(to: file)
        XCTAssertEqual(model.loadSettings(from: file), "too_large")
        try Data([0xFF, 0xFE, 0x7B, 0]).write(to: file)
        XCTAssertEqual(model.loadSettings(from: file), "not_ours")
        try Data().write(to: file)
        XCTAssertEqual(model.loadSettings(from: file), "not_ours")
        XCTAssertEqual(scale(), 1.25)
    }
}
