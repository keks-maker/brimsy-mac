import AppKit
import XCTest

/// Im Testlauf darf keine zweite Notch am Bildschirm stehen: sie läge über der
/// installierten und deckte deren Meldungen zu.
final class WindowTests: XCTestCase {
    func testTestsPutNoNotchOnScreen() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-window-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("BRIMSY_HOME", home.path, 1)
        setenv("CLAUDE_CONFIG_DIR", home.appendingPathComponent("claude").path, 1)
        setenv("CODEX_HOME", home.appendingPathComponent("codex").path, 1)
        defer { try? FileManager.default.removeItem(at: home) }
        let bar = BarController(engine: Shots.engine(now: CACurrentMediaTime()))
        bar.changed()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(NSApplication.shared.windows.allSatisfy { !($0 is BarPanel) || !$0.isVisible })
    }
}
