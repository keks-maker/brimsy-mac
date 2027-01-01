import AppKit
import XCTest

final class ScreenshotWatchTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/tmp/brimsy-shots", isDirectory: true)
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func accepts(_ path: String, created: Double = 5, now: Double = 6) -> Bool {
        ScreenshotWatch.accepts(URL(fileURLWithPath: path), created: start.addingTimeInterval(created), folder: folder,
                                since: start, now: start.addingTimeInterval(now))
    }

    func testOnlyNewPicturesOfTheFolderCount() {
        XCTAssertTrue(accepts("/tmp/brimsy-shots/Bildschirmfoto.png"))
        XCTAssertTrue(accepts("/tmp/brimsy-shots/a.jpg"))
        XCTAssertFalse(accepts("/tmp/brimsy-shots/a.mov"), "Bildschirmaufnahme")
        XCTAssertFalse(accepts("/tmp/elsewhere/a.png"), "anderer Ordner, etwa vom iPhone")
        XCTAssertFalse(accepts("/tmp/brimsy-shots/sub/a.png"))
        XCTAssertFalse(accepts("/tmp/brimsy-shots/a.png", created: -100), "altes Foto hierher bewegt")
        XCTAssertFalse(accepts("/tmp/brimsy-shots/a.png", now: 700), "spät nachgemeldet")
    }

    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-shots-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func report(_ watch: ScreenshotWatch, _ file: URL) {
        watch.take(file)
    }

    /// Wartet, bis die Antwort auf die Frage nach dem Ordner da ist.
    private func settle() {
        let done = expectation(description: "Ordner gefragt")
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.2) { DispatchQueue.main.async { done.fulfill() } }
        wait(for: [done], timeout: 5)
    }

    func testEveryPhotoIsReportedOnceHoweverItsFileIsRewritten() throws {
        let fm = FileManager.default
        let dir = try temp()
        let watch = ScreenshotWatch(folder: { dir })
        var shots: [String] = []
        watch.onShot = { shots.append($0.lastPathComponent) }
        let file = dir.appendingPathComponent("a.png")
        try Data("first".utf8).write(to: file)
        report(watch, file)
        // Sicheres Sichern, wie „Sichern“ in Vorschau: neue Inode.
        let edit = try temp().appendingPathComponent("a.png")
        try Data("edited".utf8).write(to: edit)
        _ = try fm.replaceItemAt(file, withItemAt: edit)
        report(watch, file)
        let copy = dir.appendingPathComponent("a Kopie.png")
        try fm.copyItem(at: file, to: copy)
        report(watch, copy)
        let moved = dir.appendingPathComponent("umbenannt.png")
        try fm.moveItem(at: copy, to: moved)
        report(watch, moved)
        XCTAssertEqual(shots, ["a.png"])
        // Ein wirklich anderes Foto gleich danach.
        Thread.sleep(forTimeInterval: 0.02)
        let other = dir.appendingPathComponent("b.png")
        try Data("second".utf8).write(to: other)
        report(watch, other)
        XCTAssertEqual(shots, ["a.png", "b.png"])
    }

    /// Wie macOS sichert: versteckt schreiben, umbenennen, gekennzeichnet. Ohne
    /// Spotlight (dieser Ordner wird nicht durchsucht) und gleich.
    func testAMarkedFileIsReportedAtOnceAndOnlyThen() throws {
        let dir = try temp()
        var shots: [String] = []
        let watch = ScreenshotWatch(folder: { dir })
        watch.onShot = { shots.append($0.lastPathComponent) }
        defer { watch.stop() }
        watch.start()
        settle()
        let mark = { (file: URL) in
            _ = "true".withCString { setxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", $0, 4, 0, 0) }
        }
        let run = { (s: Double) in RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        // Irgendein Bild ohne Kennzeichen, und das versteckte vor dem Umbenennen.
        try Data("plain".utf8).write(to: dir.appendingPathComponent("plain.png"))
        let hidden = dir.appendingPathComponent(".a.png")
        try Data("shot".utf8).write(to: hidden)
        mark(hidden)
        run(0.3)
        XCTAssertEqual(shots, [])
        try FileManager.default.moveItem(at: hidden, to: dir.appendingPathComponent("a.png"))
        let done = Date()
        while shots.isEmpty, Date().timeIntervalSince(done) < 3 { run(0.01) }
        XCTAssertEqual(shots, ["a.png"])
        XCTAssertLessThan(Date().timeIntervalSince(done), 0.5)
        // Das Kennzeichen erst nach dem Inhalt: dann zählt es.
        let late = dir.appendingPathComponent("b.png")
        try Data("late".utf8).write(to: late)
        run(0.3)
        mark(late)
        run(0.5)
        XCTAssertEqual(shots, ["a.png", "b.png"])
    }

    func testTheHintAboutTheFloatingPreviewFollowsMacOS() {
        XCTAssertTrue(ScreenshotWatch.floatingPreview(nil), "ohne Eintrag ist sie an")
        XCTAssertTrue(ScreenshotWatch.floatingPreview(true))
        XCTAssertFalse(ScreenshotWatch.floatingPreview(false))
    }

    func testTheSameBytesAreTheSamePhoto() {
        let watch = ScreenshotWatch()
        XCTAssertTrue(watch.isNew(Data("one".utf8)))
        XCTAssertFalse(watch.isNew(Data("one".utf8)), "cp: neue Datei, neues Datum, derselbe Inhalt")
        XCTAssertTrue(watch.isNew(Data("two".utf8)))
    }

    func testAccessGrantedLaterIsSeenWhenTheAppComesBack() throws {
        let dir = try temp()
        var allowed = false
        let watch = ScreenshotWatch(folder: { dir }, list: { _ in
            if !allowed { throw CocoaError(.fileReadNoPermission) }
        })
        defer { watch.stop() }
        watch.start()
        settle()
        XCTAssertTrue(watch.denied)
        allowed = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        settle()
        XCTAssertFalse(watch.denied)
        XCTAssertTrue(watch.running)
    }

    func testANewProtectedFolderIsOnlyAskedForOnAClick() throws {
        let first = try temp(), second = try temp()
        var current = first
        var asked: [URL] = []
        let watch = ScreenshotWatch(folder: { current }, list: { asked.append($0) })
        watch.isProtected = { _ in true }
        var known: [String] = []
        watch.onKnown = { known.append($0) }
        defer { watch.stop() }
        watch.start()
        settle()
        XCTAssertEqual(asked, [first], "noch nie gefragt")
        XCTAssertEqual(known, [first.path])
        current = second
        watch.folderMayHaveChanged()
        watch.folderMayHaveChanged()
        settle()
        XCTAssertEqual(asked, [first], "beim Programmwechsel keine Abfrage")
        XCTAssertTrue(watch.waiting)
        XCTAssertFalse(watch.running)
        watch.ask()
        settle()
        XCTAssertEqual(asked, [first, second])
        XCTAssertFalse(watch.waiting)
    }

    func testProtectedFoldersOfMacOS() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for path in ["Desktop", "Documents/Fotos", "Downloads", "Library/Mobile Documents/x"] {
            XCTAssertTrue(ScreenshotWatch.protected(home.appendingPathComponent(path)), path)
        }
        XCTAssertTrue(ScreenshotWatch.protected(URL(fileURLWithPath: "/Volumes/Stick/Fotos")))
        XCTAssertFalse(ScreenshotWatch.protected(home.appendingPathComponent("Pictures/Shots")))
    }

    func testAHugePhotoIsKeptSmaller() throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4200, pixelsHigh: 3500, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        // Rauschen lässt sich nicht packen.
        arc4random_buf(rep.bitmapData!, rep.bytesPerRow * rep.pixelsHigh)
        let png = rep.representation(using: .png, properties: [:])!
        XCTAssertGreaterThan(png.count, 40_000_000)
        let dir = try temp()
        let kept = try XCTUnwrap(ClipboardService.keepShot(png, in: dir))
        XCTAssertEqual(kept.width, 4200)
        XCTAssertEqual(kept.height, 3500)
        let size = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(kept.name).path)[.size] as! Int
        XCTAssertLessThan(size, 40_000_000)
    }

    func testTheSwitchIsOffInANewInstallationAndOldPrefsStayOff() throws {
        XCTAssertFalse(MacPrefs().screenshots)
        let old = try JSONDecoder().decode(MacPrefs.self, from: Data(#"{"clipboard":true}"#.utf8))
        XCTAssertFalse(old.screenshots)
    }
}
