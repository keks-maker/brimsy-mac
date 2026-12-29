import XCTest

final class UpdaterTests: XCTestCase {
    func testTheReleasePageIsOurs() {
        XCTAssertEqual(Updater.page("0.2.1").absoluteString, "https://github.com/keks-maker/brimsy-mac/releases/tag/v0.2.1")
        for odd in [nil, "", "0.2.1/../..", "1.0 beta", "1..2", "v1.0"] {
            XCTAssertEqual(Updater.page(odd).absoluteString, "https://github.com/keks-maker/brimsy-mac/releases", odd ?? "nil")
        }
    }

    func testAPlaceThatDoesNotStayIsNamed() {
        let home = URL(fileURLWithPath: "/Users/x")
        for path in ["/private/var/folders/a/AppTranslocation/B/d/Brimsy.app", "/Users/x/Downloads/Brimsy.app",
                     "/Users/x/Desktop/neu/Brimsy.app"] {
            XCTAssertTrue(InstallHint.unsteady(URL(fileURLWithPath: path), home: home), path)
        }
        for path in ["/Applications/Brimsy.app", "/Users/x/Applications/Brimsy.app", "/Users/x/Downloads2/Brimsy.app"] {
            XCTAssertFalse(InstallHint.unsteady(URL(fileURLWithPath: path), home: home), path)
        }
    }

    /// Ohne Schreibrecht fragte Sparkle nach dem Admin-Passwort: dann nicht.
    func testOnlyAWritableCopyReplacesItself() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("brimsy-replace-\(UUID().uuidString)")
        let app = folder.appendingPathComponent("Brimsy.app")
        try files.createDirectory(at: app, withIntermediateDirectories: true)
        defer {
            try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? files.removeItem(at: folder)
        }
        XCTAssertTrue(Updater.replaceable(app))
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        XCTAssertFalse(Updater.replaceable(app))
        XCTAssertFalse(Updater.replaceable(URL(fileURLWithPath: "/System/Applications/TextEdit.app")))
    }

    /// Ein Programm mit anderer Signatur ist nie ein Ersatz für uns.
    func testAnotherSignatureIsNotOurs() {
        XCTAssertFalse(Updater.hasOurSignature(URL(fileURLWithPath: "/System/Applications/TextEdit.app")))
        XCTAssertFalse(Updater.hasOurSignature(URL(fileURLWithPath: "/gibt/es/nicht.app")))
    }
}
