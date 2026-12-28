import XCTest

final class DownloadsTests: XCTestCase {
    func testTestsNeverUseTheRealFolder() {
        XCTAssertNil(DownloadsWatch.standardFolder(["BRIMSY_HOME": "/x"]))
        XCTAssertEqual(DownloadsWatch.standardFolder(["BRIMSY_HOME": "/x", "BRIMSY_DOWNLOADS": "/y"])?.path, "/y")
    }

    func testReportsChangesOnlyWhileOn() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-dl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let watch = DownloadsWatch(folder: dir)
        let started = expectation(description: "start")
        var changes = 0
        var changed: XCTestExpectation?
        watch.onStart = { XCTAssertEqual($0, dir.path); started.fulfill() }
        watch.onChange = { changes += 1; changed?.fulfill(); changed = nil }
        watch.start()
        wait(for: [started], timeout: 5)
        changed = expectation(description: "change")
        try Data("x".utf8).write(to: dir.appendingPathComponent("a.pdf"))
        waitForExpectations(timeout: 5)
        watch.stop()
        let before = changes
        try Data("x".utf8).write(to: dir.appendingPathComponent("b.pdf"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(changes, before)
        XCTAssertFalse(watch.denied)
    }

    private func temp() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("brimsy-dl-\(UUID().uuidString)")
    }

    private func pump(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testAMissingFolderIsNotDeniedAndIsWatchedOnceItComes() throws {
        let base = temp()
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let dir = base.appendingPathComponent("tief/Downloads")
        let watch = DownloadsWatch(folder: dir)
        var starts = 0
        watch.onStart = { _ in starts += 1 }
        watch.start()
        pump { watch.missing }
        XCTAssertTrue(watch.missing)
        XCTAssertFalse(watch.denied)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        pump { starts == 1 }
        XCTAssertEqual(starts, 1)
        XCTAssertFalse(watch.missing)
        watch.stop()
    }

    func testAFolderThatIsMovedOrDeletedIsWatchedAgain() throws {
        let base = temp()
        let dir = base.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let watch = DownloadsWatch(folder: dir)
        var starts = 0, stops = 0, changes = 0
        watch.onStart = { _ in starts += 1 }
        watch.onStop = { stops += 1 }
        watch.onChange = { changes += 1 }
        watch.start()
        pump { starts == 1 }
        for round in 1...2 {
            if round == 1 {
                try FileManager.default.moveItem(at: dir, to: base.appendingPathComponent("alt"))
            } else {
                try FileManager.default.removeItem(at: dir)
            }
            pump { watch.missing }
            XCTAssertEqual(stops, round)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            pump { starts == round + 1 }
            XCTAssertEqual(starts, round + 1)
            let before = changes
            try Data("x".utf8).write(to: dir.appendingPathComponent("neu-\(round)"))
            pump { changes > before }
            XCTAssertGreaterThan(changes, before)
        }
        watch.stop()
    }

    func testAMissingFolderIsAskedAsMissing() {
        let done = expectation(description: "ask")
        DownloadsWatch.ask(URL(fileURLWithPath: "/nonexistent-brimsy")) { XCTAssertEqual($0, .missing); done.fulfill() }
        waitForExpectations(timeout: 5)
    }
}
