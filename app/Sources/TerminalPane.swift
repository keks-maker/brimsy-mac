import AppKit
import SwiftTerm

/// Nimmt Tasten, Maus und Rad des Terminals an. Das Terminal darunter zeigt
/// nur an; was hier getippt wird, geht über `send` an Rex und nirgends sonst.
final class TerminalInput: NSView, NSTextInputClient {
    /// `false`: gesperrt, es geht nichts hinaus.
    var enabled = false {
        didSet { if !enabled { unmarkText() } }
    }
    var send: (_ type: String, _ payload: [String: Any]) -> Void = { _, _ in }
    var focusChanged: (Bool) -> Void = { _ in }
    var clicked: () -> Void = {}
    /// Der Nutzer hat etwas markiert (oder nichts mehr).
    var marked: () -> Void = {}
    /// Die Auswahl aufheben (Tippen, Einfügen).
    var unmark: () -> Void = {}
    /// Gilt die Auswahl noch? `false`: das laufende Markieren ist verworfen.
    var verify: () -> Bool = { true }
    /// Die Maus markiert gerade (Druck bis Loslassen).
    var selecting: (Bool) -> Void = { _ in }
    /// Schriftgröße per Tastatur; geht nie an Rex.
    var zoom: (RexKeys.Zoom) -> Void = { _ in }
    var pasteboard = NSPasteboard.general
    weak var term: TerminalView?
    /// Verschieben, wenn das Terminal größer ist als die Notch; `false`: dort
    /// gibt es nichts zu verschieben.
    var pan: (_ dx: CGFloat, _ dy: CGFloat) -> Bool = { _, _ in false }
    private var composed = ""
    private var pressed: NSEvent?
    /// Der Druck der Maus, bis klar ist, ob geklickt oder gezogen wird.
    private var down: (event: NSEvent, forProgram: Bool)?
    private var dragging = false
    /// So weit darf sich die Maus bei einem Klick bewegen.
    static let slack: CGFloat = 4
    private var wheeled: CGFloat = 0
    /// Die Belegung; in Prüfungen ersetzbar.
    var plain: (NSEvent) -> String = { $0.characters(byApplyingModifiers: []) ?? "" }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        focusChanged(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        unmarkText()
        focusChanged(false)
        return true
    }

    // MARK: Tasten

    override func keyDown(with e: NSEvent) {
        // Auch gesperrt: die Größe ist nur Darstellung.
        if let step = RexKeys.zoom(e.charactersIgnoringModifiers ?? "", flags: e.modifierFlags) { return zoom(step) }
        guard enabled else { return }
        if !e.modifierFlags.contains(.command) { unmark() }
        if RexKeys.command(e.charactersIgnoringModifiers ?? "", flags: e.modifierFlags) != nil {
            _ = performKeyEquivalent(with: e)
        } else if e.modifierFlags.contains(.command) {
            return
        } else if RexKeys.direct(code: e.keyCode, flags: e.modifierFlags, composing: hasMarkedText()) {
            key(e, text: "")
        } else {
            pressed = e
            interpretKeyEvents([e])
            pressed = nil
        }
    }

    private func key(_ e: NSEvent, text: String) {
        send("key", RexKeys.event(code: e.keyCode, flags: e.modifierFlags, text: text, plain: plain(e), repeated: e.isARepeat))
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return false }
        let flags = e.modifierFlags
        if let step = RexKeys.zoom(e.charactersIgnoringModifiers ?? "", flags: flags) {
            zoom(step)
            return true
        }
        switch RexKeys.command(e.charactersIgnoringModifiers ?? "", flags: flags) {
        case .paste:
            paste()
            return true
        case .copy:
            copySelection()
            return true
        case nil:
            // Strg+Tab und dergleichen nähme sonst das Fenster.
            if flags.contains(.control), !flags.contains(.command) {
                keyDown(with: e)
                return true
            }
            // Cmd+Q, Cmd+W, Cmd+, … gehören während des Tippens niemandem.
            return flags.contains(.command)
        }
    }

    /// Ohne Auswahl bleibt die Zwischenablage, wie sie ist.
    func copySelection() {
        _ = verify()
        guard let term, term.selectionActive, let selected = term.getSelection() else { return }
        // Ohne die Leerzeichen, mit denen die Zeilen aufgefüllt sind.
        let text = selected.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0.reversed().drop(while: { $0 == " " }).reversed()) }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func paste() {
        guard enabled, let text = pasteboard.string(forType: .string), !text.isEmpty else { return }
        unmark()
        send("paste", ["text": RexKeys.pasted(text)])
    }

    /// Befehle der Texteingabe (Pfeile während einer Tottaste …).
    override func doCommand(by selector: Selector) {
        unmarkText()
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        unmarkText()
        guard enabled, !text.isEmpty else { return }
        unmark()
        if text.count == 1, let e = pressed {
            key(e, text: text)
        } else if text.count == 1 {
            // Zusammengesetzt ohne Taste (Akzentwahl): wie getippt, nicht eingefügt.
            var event = RexKeys.event(code: .max, flags: [], text: text, plain: "", repeated: false)
            event["unshifted_codepoint"] = 0
            send("key", event)
        } else {
            send("paste", ["text": text])
        }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        composed = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        term?.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }
    func unmarkText() {
        composed = ""
        term?.unmarkText()
    }
    func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func markedRange() -> NSRange { composed.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: composed.utf16.count) }
    func hasMarkedText() -> Bool { !composed.isEmpty }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        term?.firstRect(forCharacterRange: range, actualRange: actualRange) ?? .zero
    }
    func characterIndex(for point: NSPoint) -> Int { 0 }

    // MARK: Maus

    /// Das Programm will die Maus selbst; Ziehen markiert trotzdem immer hier.
    private func reports(_ e: NSEvent) -> Bool {
        enabled && !e.modifierFlags.contains(.shift) && (term?.terminal.mouseMode ?? .off) != .off
    }

    private func cell(_ e: NSEvent) -> (x: Int, y: Int) {
        guard let term else { return (0, 0) }
        let p = term.convert(e.locationInWindow, from: nil)
        let size = term.getOptimalFrameSize().size
        let cols = term.terminal.cols, rows = term.terminal.rows
        let x = Int(p.x / (size.width / CGFloat(cols)))
        let y = Int((term.bounds.height - p.y) / (size.height / CGFloat(rows)))
        return (min(max(x, 0), cols - 1), min(max(y, 0), rows - 1))
    }

    private func mouse(_ e: NSEvent, _ action: String) {
        let c = cell(e)
        send("mouse", ["x": c.x, "y": c.y, "button": "left", "action": action, "mods": RexKeys.mods(e.modifierFlags).joined(separator: "+")])
    }

    override func mouseDown(with e: NSEvent) {
        // Der Klick, der erst die Tastatur holt, erreicht das Programm nicht.
        let focused = window?.firstResponder === self
        clicked()
        window?.makeFirstResponder(self)
        down = (e, focused && e.clickCount == 1 && reports(e))
        dragging = false
        // Ein neues Markieren löst das alte ab (Umschalt erweitert es, wenn es
        // noch stimmt).
        _ = verify()
        selecting(true)
        term?.mouseDown(with: e)
        marked()
        // Die Tastatur bleibt hier.
        window?.makeFirstResponder(self)
    }

    override func mouseDragged(with e: NSEvent) {
        guard let start = down?.event else { return }
        if !dragging {
            let by = hypot(e.locationInWindow.x - start.locationInWindow.x, e.locationInWindow.y - start.locationInWindow.y)
            guard by >= Self.slack else { return }
            dragging = true
            guard verify() else { return }
            // Die Auswahl beginnt dort, wo gedrückt wurde (Doppelklick und
            // Umschalt haben ihren Anfang schon).
            if term?.selectionActive == false { term?.mouseDragged(with: start) }
        }
        guard verify() else { return }
        term?.mouseDragged(with: e)
        marked()
    }

    override func mouseUp(with e: NSEvent) {
        let start = down
        down = nil
        let kept = verify()
        term?.mouseUp(with: e)
        if !dragging, let start, start.forProgram, reports(start.event) {
            mouse(start.event, "press")
            mouse(e, "release")
        }
        dragging = false
        if kept { marked() } else { unmark() }
        selecting(false)
        window?.makeFirstResponder(self)
    }

    override func scrollWheel(with e: NSEvent) {
        if abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) {
            _ = pan(e.scrollingDeltaX, 0)
            return
        }
        // Ragt das Terminal oben oder unten hinaus, erst dorthin.
        if pan(0, e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 16)) { return }
        guard let terminal = term?.terminal, e.scrollingDeltaY != 0 else { return }
        // Im Vollbildprogramm oder mit Mausmeldung gehört das Rad dem Programm.
        guard terminal.isCurrentBufferAlternate || terminal.mouseMode != .off else {
            term?.scrollWheel(with: e)
            return
        }
        guard enabled else { return }
        wheeled += e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 16 : e.scrollingDeltaY
        var steps = Int(wheeled)
        wheeled -= CGFloat(steps)
        steps = min(max(steps, -10), 10)
        let c = cell(e)
        for _ in 0..<abs(steps) {
            send("wheel", ["x": c.x, "y": c.y, "delta_x": 0.0, "delta_y": steps > 0 ? -1.0 : 1.0, "mods": ""])
        }
    }
}

/// Terminal, Eingabe und Hinweis in einem Ausschnitt. Die Größe des Terminals
/// bleibt, der Ausschnitt wächst mit der Notch.
final class TerminalPane: NSView {
    static let fallbackSize: CGFloat = 14

    /// Die Punktgröße der Schrift in Rex nach seiner Zelle in Pixeln,
    /// angenommen mit JetBrains Mono (Zeile 1,32 × Größe). Rex' Fenster kann
    /// auf einem Monitor mit anderer Pixeldichte liegen.
    static func pointSize(cell: CGSize?, backing: CGFloat) -> CGFloat {
        // 8 × 16 ist die Vorgabe des Servers, solange kein Fenster die Zelle nennt.
        guard let cell, backing > 0, cell != CGSize(width: 8, height: 16) else { return fallbackSize }
        return [backing, 2, 1].lazy.map { (cell.height / $0 / 1.32).rounded() }.first { (10...20).contains($0) } ?? fallbackSize
    }

    /// Antworten des Terminals auf Anfragen des Programms gibt Rex selbst.
    private final class Silent: TerminalViewDelegate {
        func send(source: TerminalView, data: ArraySlice<UInt8>) {}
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

    let term: TerminalView
    let input = TerminalInput()
    private let silent = Silent()
    private let note = NSButton(title: "", target: nil, action: nil)
    var reconnect: () -> Void = {}
    /// Der Mac hat bei offenem Terminal hell oder dunkel gewechselt.
    var appearanceSwitched: (_ dark: Bool) -> Void = { _ in }
    /// Was Rex dem Block gegeben hat; `nil`: nichts gehört.
    var theme: RexTheme? { didSet { recolor() } }
    private(set) var colors = TerminalColors.standardDark
    private var painted = false, systemWasDark: Bool?
    /// Verschiebung von links oben nach rechts und von unten nach oben.
    private var panX: CGFloat = 0, panY: CGFloat = 0
    /// Der Platz in der Notch; nur was darüber hinausragt (ein anderer Client
    /// bestimmt die Größe), wird verschoben.
    var area = CGSize.zero { didSet { place() } }
    private(set) var images = KittyKeep()
    /// Hinweis, solange die Tastatur bei einer anderen App ist.
    var elsewhere: String? { didSet { showNote() } }
    /// Hinweis, solange ein anderer Client die Größe bestimmt.
    var foreign: String? { didSet { showNote() } }
    private(set) var fontSize: CGFloat = 0
    /// Was der Nutzer markiert hat: nur solange dort genau das steht, gilt
    /// die Auswahl.
    private var held: String?
    /// Die Maus markiert gerade; `dropped`: dabei änderte sich der Text.
    private var selecting = false, dropped = false
    private var checking = false
    /// So lange darf ein Programm beim Neuzeichnen den Text kurz wegnehmen.
    static let recheck = 0.12

    override var isFlipped: Bool { true }

    /// Links und rechts so viel Grund über den Platz hinaus: auf hellem Grund
    /// klebte die Schrift sonst sichtbar an der Kante.
    static let edge: CGFloat = 4

    /// Setzt die Ansicht auf ihren Platz; die Koordinaten darin bleiben die
    /// des Platzes, das Raster also auch.
    func seat(_ visible: NSRect) {
        let next = visible.insetBy(dx: -Self.edge, dy: 0)
        guard frame != next else { return }
        frame = next
        setBoundsOrigin(NSPoint(x: -Self.edge, y: 0))
        needsLayout = true
    }

    init() {
        var options = TerminalOptions.default
        options.scrollback = 5000
        options.cursorStyle = .steadyBlock
        // Ab 16 wie Rex, nicht aus den Grundfarben gemischt.
        options.ansi256PaletteStrategy = .xterm
        term = TerminalView(frame: .zero, font: nil, options: options)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 6
        term.terminalDelegate = silent
        term.allowMouseReporting = false
        term.bellStyle = .none
        input.term = term
        input.marked = { [weak self] in self?.hold() }
        input.unmark = { [weak self] in self?.deselect() }
        input.verify = { [weak self] in
            guard let self else { return false }
            verifySelection()
            return !dropped
        }
        input.selecting = { [weak self] on in
            self?.selecting = on
            self?.dropped = false
            if on { self?.held = nil }
        }
        // Die Leiste nähme dem Raster Platz und verschöbe die Maus; das Rad genügt.
        term.subviews.compactMap { $0 as? NSScroller }.forEach { $0.isHidden = true }
        wantsLayer = true
        input.pan = { [weak self] dx, dy in
            guard let self else { return false }
            let before = (panX, panY)
            panX -= dx
            panY += dy
            place()
            return before != (panX, panY)
        }
        note.isBordered = false
        note.wantsLayer = true
        note.layer?.cornerRadius = 8
        note.target = self
        note.action = #selector(noteClicked)
        note.isHidden = true
        addSubview(term)
        addSubview(input)
        addSubview(note)
        setFont(Self.fallbackSize)
        systemWasDark = systemDark
        recolor()
    }
    required init?(coder: NSCoder) { nil }

    @objc private func noteClicked() { reconnect() }

    var message: String? { didSet { showNote() } }

    private func showNote() {
        let text = message ?? elsewhere ?? foreign
        note.isHidden = text == nil
        note.attributedTitle = NSAttributedString(string: text ?? "", attributes: [
            .foregroundColor: Self.color(colors.foreground), .font: NSFont.systemFont(ofSize: 12, weight: .medium)])
        needsLayout = true
    }

    // MARK: Farben

    var systemDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        let dark = systemDark
        guard dark != systemWasDark else { return }
        systemWasDark = dark
        // Die Farben ändern sich erst, wenn Rex sie dem Block neu gibt.
        appearanceSwitched(dark)
    }

    static func color(_ c: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1)
    }

    static func rgb(_ color: NSColor) -> UInt32 {
        guard let c = color.usingColorSpace(.sRGB) else { return 0 }
        return [c.redComponent, c.greenComponent, c.blueComponent].reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
    }

    /// Nur Darstellung: Inhalt, Auswahl, Verlauf und Fokus bleiben.
    private func recolor() {
        let next = TerminalColors.choose(theme: theme)
        guard !painted || next != colors else { return }
        // Was ein Programm selbst gesetzt hat (OSC 10, 11, 12), bleibt.
        let ours = { [painted] (now: NSColor, before: UInt32) in !painted || Self.rgb(now) == before }
        if ours(term.nativeForegroundColor, colors.foreground) { term.nativeForegroundColor = Self.color(next.foreground) }
        if ours(term.nativeBackgroundColor, colors.background) { term.nativeBackgroundColor = Self.color(next.background) }
        if ours(term.caretColor, colors.cursor) { term.caretColor = Self.color(next.cursor) }
        term.caretTextColor = Self.color(next.background)
        term.selectedTextBackgroundColor = Self.color(next.selection)
        colors = next
        painted = true
        installPalette()
        note.layer?.backgroundColor = Self.color(TerminalColors.mix(next.background, next.foreground, 0.12)).cgColor
        note.layer?.borderWidth = 1
        note.layer?.borderColor = Self.color(TerminalColors.mix(next.background, next.foreground, 0.3)).cgColor
        showNote()
        matchBackground()
        term.needsDisplay = true
    }

    private func installPalette() {
        term.installColors(colors.ansi.map {
            SwiftTerm.Color(red: UInt16($0 >> 16 & 255) * 257, green: UInt16($0 >> 8 & 255) * 257, blue: UInt16($0 & 255) * 257)
        })
    }

    /// Der Rand um das Raster hat die Farbe des Terminals.
    private func matchBackground() {
        let color = term.nativeBackgroundColor.cgColor
        if layer?.backgroundColor != color { layer?.backgroundColor = color }
    }

    func setFont(_ size: CGFloat) {
        guard size != fontSize else { return }
        fontSize = size
        term.font = NSFont(name: "JetBrainsMono-Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        // Das Setzen der Schrift rechnet die Spalten aus dem Rahmen neu.
        fit(cols: term.terminal.cols, rows: term.terminal.rows)
    }

    /// Andere Größe bei offenem Terminal: Auswahl und Stelle im Verlauf
    /// bleiben, auch über das Neuholen danach.
    func resizeFont(_ size: CGFloat) {
        guard size != fontSize else { return }
        verifySelection()
        if held == nil { hold() }
        let back = term.canScroll && term.scrollPosition < 1 ? term.scrollPosition : nil
        setFont(size)
        if let back { term.scroll(toPosition: back) }
        reselect()
    }

    /// Nach Umbruch oder Neuholen steht der Text vielleicht woanders. Nur wenn
    /// er genau einmal vorkommt, ist klar, welcher gemeint war.
    private func reselect() {
        guard let held, term.getSelection() != held else { return }
        term.selectNone()
        let all = String(decoding: term.terminal.getBufferAsData(), as: UTF8.self).replacingOccurrences(of: "\n", with: "")
        let text = held.replacingOccurrences(of: "\n", with: "")
        guard !text.isEmpty, all.components(separatedBy: text).count == 2,
              term.findNext(held, options: SearchOptions(caseSensitive: true), scrollToResult: false) else {
            dropped = selecting
            return deselect()
        }
    }

    /// Merkt sich, was markiert ist.
    private func hold() {
        // Mitten im Neuzeichnen steht dort kurz etwas anderes.
        if held != nil, term.terminal.synchronizedOutputActive { return }
        let text = term.selectionActive ? term.getSelection() : nil
        held = text?.isEmpty == false ? text : nil
    }

    func deselect() {
        held = nil
        term.selectNone()
    }

    /// Steht dort inzwischen anderes, gilt die Auswahl nicht mehr.
    func verifySelection() {
        guard let held, !term.terminal.synchronizedOutputActive, term.getSelection() != held else { return }
        // Beim Ziehen über den Rand wächst die Auswahl von selbst; der schon
        // markierte Text muss dabei stehen bleiben.
        if selecting, let now = term.getSelection(), now.contains(held) {
            self.held = now
            return
        }
        dropped = selecting
        deselect()
    }

    /// Kurz nach neuer Ausgabe nachsehen, nicht bei jedem Stück davon.
    private func checkSoon() {
        guard held != nil, !checking else { return }
        checking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.recheck) { [weak self] in
            guard let self else { return }
            checking = false
            if term.terminal.synchronizedOutputActive { checkSoon() } else { verifySelection() }
        }
    }

    /// Eine Zelle in Punkten.
    var cell: CGSize {
        let full = term.getOptimalFrameSize().size
        return CGSize(width: full.width / CGFloat(term.terminal.cols), height: full.height / CGFloat(term.terminal.rows))
    }

    /// So viele Spalten und Zeilen passen ganz in `area`.
    var grid: (cols: Int, rows: Int) {
        let c = cell
        return (max(Int((area.width - 0.5) / c.width), 20), max(Int((area.height - 0.5) / c.height), 5))
    }

    /// Übernimmt Spalten und Zeilen von Rex; die Schrift bleibt, wie sie ist.
    func fit(cols: Int, rows: Int) {
        term.terminal.resize(cols: cols, rows: rows)
        let full = term.getOptimalFrameSize().size
        term.setFrameSize(NSSize(width: ceil(full.width) + 0.5, height: ceil(full.height) + 0.5))
        term.terminal.resize(cols: cols, rows: rows)
        term.needsDisplay = true
        place()
    }

    /// Ganze Antwort von Rex: alles neu. Wer zurückgeblättert hat, bleibt
    /// dort; empfangene Bilder kommen wieder dazu.
    func show(_ content: Data) {
        let back = term.canScroll && term.scrollPosition < 1 ? term.scrollPosition : nil
        term.terminal.resetToInitialState()
        installPalette()
        // Das Abbild nennt alle 256 Farben so, wie Rex sie hat.
        term.feed(byteArray: [UInt8](content)[...])
        matchBackground()
        images.restore(into: term)
        if let back { term.scroll(toPosition: back) }
        reselect()
        place()
    }

    func output(_ bytes: Data) {
        images.feed(bytes, into: term)
        matchBackground()
        checkSoon()
        place()
    }

    /// Das ganze Terminal von oben links; nur was nicht in den Monitor passt,
    /// ragt hinaus, ab Werk oben (Eingabe und Statuszeilen stehen unten).
    private func place() {
        let size = term.frame.size
        guard size.height > 0 else { return }
        let view = area == .zero ? bounds.size : area
        let over = CGSize(width: max(size.width - view.width, 0), height: max(size.height - view.height, 0))
        // Halbe Punkte aus dem Aufrunden sind kein Überstand.
        panX = min(max(panX, 0), over.width < 2 ? 0 : over.width)
        panY = min(max(panY, 0), over.height < 2 ? 0 : over.height)
        let origin = CGPoint(x: -panX.rounded(), y: over.height < 2 ? 0 : -(over.height - panY).rounded())
        if term.frame.origin != origin { term.setFrameOrigin(origin) }
    }

    override func layout() {
        super.layout()
        input.frame = bounds
        let width = min(note.attributedTitle.size().width + 28, bounds.width - 12)
        note.frame = NSRect(x: bounds.midX - width / 2, y: bounds.height - 34, width: width, height: 26)
        place()
    }
}
