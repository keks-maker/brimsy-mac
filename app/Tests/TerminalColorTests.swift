import AppKit
import XCTest
import SwiftTerm

final class TerminalColorTests: XCTestCase {
    private let cream = RexTheme(foreground: 0x4D3F33, background: 0xFBF3DD, cursor: 0xD1603D,
                                 palette: [1: 0xC8432F, 244: 0x9C907F], dark: false)

    func testTheMessageOfRexIsRead() {
        let t = RexTheme(message: ["type": "theme", "foreground": "#4d3f33", "background": "fbf3dd", "scheme": "light",
                                   "palette": ["1=#c8432f", "244=9c907f", "999=#000000", "x"] as [String]])
        XCTAssertEqual(t, RexTheme(foreground: 0x4D3F33, background: 0xFBF3DD, palette: [1: 0xC8432F, 244: 0x9C907F], dark: false))
        XCTAssertEqual(RexTheme(message: ["type": "theme"]), RexTheme())
    }

    func testRexColorsWin() {
        let c = TerminalColors.choose(theme: cream)
        XCTAssertEqual([c.background, c.foreground, c.cursor, c.ansi[1], c.ansi[2]],
                       [0xFBF3DD, 0x4D3F33, 0xD1603D, 0xC8432F, TerminalColors.builtIn[2]], "fehlende wie in Rex")
        XCTAssertFalse(c.dark)
        XCTAssertGreaterThanOrEqual(TerminalColors.contrast(c.foreground, c.selection), 4.5)
    }

    func testGroundAndTextFollowWhatTheBlockTellsItsPrograms() {
        XCTAssertEqual(TerminalColors.choose(theme: nil), .standardDark)
        XCTAssertEqual(TerminalColors.choose(theme: RexTheme()), .standardDark)
        XCTAssertEqual(TerminalColors.choose(theme: RexTheme(dark: false)), .standardLight)
        let light = TerminalColors.choose(theme: RexTheme(background: 0xFFFFEE))
        XCTAssertEqual([light.background, light.foreground], [0xFFFFEE, TerminalColors.standardLight.foreground])
        let night = TerminalColors.choose(theme: RexTheme(background: 0x808080))
        XCTAssertEqual([night.background, night.foreground], [0x808080, TerminalColors.standardDark.foreground])
        XCTAssertFalse(TerminalColors.isDark(0x838383))
    }

    func testTheStandardColorsAreReadable() {
        for c in [TerminalColors.standardDark, .standardLight] {
            XCTAssertGreaterThanOrEqual(TerminalColors.contrast(c.foreground, c.background), 7)
            XCTAssertGreaterThanOrEqual(TerminalColors.contrast(c.cursor, c.background), 7)
            XCTAssertGreaterThanOrEqual(TerminalColors.contrast(c.foreground, c.selection), 3.5)
        }
    }

    func testColorsFrom16AreThoseOfRex() {
        final class Answers: TerminalViewDelegate {
            var got = ""
            func send(source: TerminalView, data: ArraySlice<UInt8>) { got += String(decoding: data, as: UTF8.self) }
            func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
            func setTerminalTitle(source: TerminalView, title: String) {}
            func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
            func scrolled(source: TerminalView, position: Double) {}
            func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
            func clipboardCopy(source: TerminalView, content: Data) {}
            func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
            func bell(source: TerminalView) {}
            func clipboardRead(source: TerminalView) -> Data? { nil }
        }
        for theme in [nil, cream] {
            let pane = TerminalPane()
            let answers = Answers()
            pane.term.terminalDelegate = answers
            pane.fit(cols: 20, rows: 4)
            pane.theme = theme
            let ask = { (i: Int) -> String in
                answers.got = ""
                pane.term.feed(text: "\u{1b}]4;\(i);?\u{07}")
                return answers.got
            }
            pane.show(Data())
            XCTAssertTrue(ask(194).contains("rgb:d7d7/ffff/d7d7"), ask(194))
            XCTAssertTrue(ask(244).contains("rgb:8080/8080/8080"), ask(244))
            pane.show(Data("\u{1b}]4;244;rgb:9c/90/7f\u{1b}\\".utf8))
            XCTAssertTrue(ask(244).contains("rgb:9c9c/9090/7f7f"), ask(244))
        }
    }

    private func background(_ pane: TerminalPane) -> [UInt32] {
        [TerminalPane.rgb(pane.term.nativeBackgroundColor), TerminalPane.rgb(NSColor(cgColor: pane.layer!.backgroundColor!)!)]
    }

    func testAChangeOfTheMacIsReportedAndKeepsTheColorsOfTheBlock() {
        let pane = TerminalPane()
        var switched: [Bool] = []
        pane.appearance = NSAppearance(named: .darkAqua)
        pane.appearanceSwitched = { switched.append($0) }
        pane.appearance = NSAppearance(named: .aqua)
        XCTAssertEqual(switched.last, false)
        XCTAssertEqual(background(pane), [0x000000, 0x000000], "ohne Thema hören die Programme weiter dunkel")
    }

    func testNewColorsKeepScrollAndSelection() {
        let pane = TerminalPane()
        pane.fit(cols: 20, rows: 4)
        pane.show(Data((1...30).map { "zeile \($0)" }.joined(separator: "\r\n").utf8))
        pane.term.scroll(toPosition: 0)
        pane.term.selectAll()
        let text = pane.term.getSelection()
        pane.theme = cream
        XCTAssertEqual(background(pane), [0xFBF3DD, 0xFBF3DD])
        XCTAssertEqual(pane.term.scrollPosition, 0)
        XCTAssertEqual(pane.term.getSelection(), text)
    }

    func testRexColorsArriveAndColorsOfTheProgramStay() {
        let pane = TerminalPane()
        pane.appearance = NSAppearance(named: .darkAqua)
        pane.fit(cols: 20, rows: 4)
        pane.theme = cream
        XCTAssertEqual(background(pane), [0xFBF3DD, 0xFBF3DD])
        XCTAssertEqual(TerminalPane.rgb(pane.term.caretColor), 0xD1603D)
        pane.output(Data("\u{1b}]11;#102030\u{07}".utf8))
        XCTAssertEqual(background(pane), [0x102030, 0x102030])
        pane.theme = RexTheme(foreground: 0xDDDDDD, background: 0x1D1F21, dark: true)
        XCTAssertEqual(background(pane), [0x102030, 0x102030])
        XCTAssertEqual(TerminalPane.rgb(pane.term.nativeForegroundColor), 0xDDDDDD)
    }
}
