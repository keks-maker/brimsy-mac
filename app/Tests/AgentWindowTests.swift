import XCTest

final class AgentWindowTests: XCTestCase {
    private typealias Target = AgentWindow.Target

    /// Eine Kette von oben nach unten: PID, Name, Kennung der App mit Fenster.
    private func target(_ processes: [(Int32, String, String?)], pane: Bool = false, gone: Set<Int32> = []) -> Target {
        let chain = processes.map { AgentWindow.Link(pid: $0.0, start: UInt64($0.0) * 10) }
        return AgentWindow.target(chain: chain, pane: pane,
                                  started: { gone.contains($0) ? 1 : UInt64($0) * 10 },
                                  name: { pid in processes.first { $0.0 == pid }?.1 ?? "" },
                                  app: { pid in processes.first { $0.0 == pid }?.2 })
    }

    func testTheConversationOpensOnlyWhereItBelongs() {
        let claude = AgentWindow.Way(["link": "claude://claude.ai/epitaxy/local_1"])
        XCTAssertTrue(claude.opensTalk(app: nil) { _ in true })
        XCTAssertFalse(claude.opensTalk(app: nil) { _ in false }, "keine App für die Adresse")
        // Codex nennt auch im Terminal ein Gespräch: dort geht es zum Fenster.
        let codex = AgentWindow.Way(["link": "codex://threads/1", "link_app": "com.openai.codex"])
        XCTAssertTrue(codex.opensTalk(app: "com.openai.codex") { _ in true })
        XCTAssertFalse(codex.opensTalk(app: "com.apple.Terminal") { _ in true })
        XCTAssertFalse(AgentWindow.Way([:]).opensTalk(app: nil) { _ in true })
    }

    func testARequestNamesItsChainAndBlock() {
        let way = AgentWindow.Way(["chain": [["pid": 7, "start": 9]], "rex": ["server": "unix:///s", "block": "block:0a"]])
        XCTAssertEqual(way.chain.map(\.pid), [7])
        XCTAssertTrue(way.pane && way.block == "block:0a")
    }

    func testTheNearestParentWithWindowsWins() {
        let terminal: [(Int32, String, String?)] = [(10, "claude", nil), (11, "zsh", nil), (13, "Terminal", "com.apple.Terminal")]
        XCTAssertEqual(target(terminal), .app(13))
        let code: [(Int32, String, String?)] = [(20, "node", nil), (21, "Code Helper (Plugin)", nil),
                                                (22, "Code", "com.microsoft.VSCode")]
        XCTAssertEqual(target(code), .app(22))
        // Aus Rex gestartet und nur vererbt: die nähere App zählt.
        XCTAssertEqual(target(code, pane: true), .app(22))
    }

    func testAReusedPidIsNotTheProgram() {
        let chain: [(Int32, String, String?)] = [(10, "claude", "fremd.app"), (13, "ghostty", "com.mitchellh.ghostty")]
        XCTAssertEqual(target(chain, gone: [10]), .app(13))
        XCTAssertEqual(target(chain, gone: [10, 13]), Target.none)
    }

    func testRexIsReachedThroughItsBlock() {
        let server: [(Int32, String, String?)] = [(10, "claude", nil), (11, "zsh", nil), (12, "rex", nil)]
        XCTAssertEqual(target(server, pane: true), .rex)
        XCTAssertEqual(target(server + [(13, "Rex", AgentWindow.rex)], pane: true), .rex)
        XCTAssertEqual(target(server + [(13, "Rex", AgentWindow.rex)]), .app(13))
        XCTAssertEqual(target([], pane: true), .rex)
    }

    func testWithoutAWindowedParentThereIsNoTarget() {
        XCTAssertEqual(target([(10, "claude", nil), (11, "zsh", nil), (12, "tmux", nil)], pane: true), Target.none)
        XCTAssertEqual(target([(10, "claude", nil), (11, "screen", nil)], pane: true), Target.none)
        XCTAssertEqual(target([(10, "claude", nil), (11, "sshd-session", nil)]), Target.none)
        XCTAssertEqual(target([(10, "claude", nil), (11, "iTermServer-3.5", nil)]), .iterm)
    }

    func testOnlyTheWholeNameCounts() {
        for title in ["api", "api — zsh", "~/dev/api", "claude (api): fertig"] {
            XCTAssertTrue(AgentWindow.names(title, "api"), title)
        }
        for title in ["api-docs", "my-api", "api.old", "api_v2", "rapid", "apis", "apiä", "Öapi", "api2", ""] {
            XCTAssertFalse(AgentWindow.names(title, "api"), title)
        }
        XCTAssertTrue(AgentWindow.names("api-docs, api", "api"))
        XCTAssertTrue(AgentWindow.names("Bu\u{0308}ro — zsh", "B\u{00FC}ro"))
        XCTAssertFalse(AgentWindow.names("Büro-alt", "Büro"))
    }

    func testOnlyOneCertainWindowIsPicked() {
        let pick = { (titles: [String?]) in
            AgentWindow.pick(Array(titles.indices), folder: "api", title: { titles[$0] }, wanted: { true })
        }
        XCTAssertEqual(pick(["api-docs", "api"]), 1)
        XCTAssertNil(pick(["api", "x/api"]))
        XCTAssertNil(pick(["api", nil]))
        XCTAssertNil(AgentWindow.pick([0], folder: "api", title: { _ in "api" }, wanted: { false }))
    }

    func testAHangingSearchDoesNotHoldUpOrRaiseLate() {
        let release = DispatchSemaphore(value: 0)
        let delivered = expectation(description: "nach der Frist")
        let finished = expectation(description: "Suche zu Ende")
        var late = true
        AgentWindow.inTime(click: AgentWindow.clicks.next(), limit: 0.05, work: { wanted in
            release.wait()
            late = wanted()
            finished.fulfill()
        }) { delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
        release.signal()
        wait(for: [finished], timeout: 2)
        XCTAssertFalse(late)
    }

    func testANewerClickSilencesTheOlderOne() {
        let release = DispatchSemaphore(value: 0)
        let finished = expectation(description: "Suche zu Ende")
        let nothing = expectation(description: "kein Nach-vorn-Holen")
        nothing.isInverted = true
        var wantedAfter = true
        AgentWindow.inTime(click: AgentWindow.clicks.next(), limit: 0.2, work: { wanted in
            release.wait()
            wantedAfter = wanted()
            finished.fulfill()
        }) { nothing.fulfill() }
        _ = AgentWindow.clicks.next()
        release.signal()
        wait(for: [finished], timeout: 2)
        wait(for: [nothing], timeout: 0.4)
        XCTAssertFalse(wantedAfter)
    }
}
