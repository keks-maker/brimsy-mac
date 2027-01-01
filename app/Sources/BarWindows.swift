import AppKit

/// Randloses Fenster über der Menüleiste; Brimsy wird dabei nie aktiv.
final class BarPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }
    /// Nur solange ein Textfeld die Tastatur will.
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
    /// AppKit hält Fenster sonst unter der Menüleiste.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

protocol IslandHost: AnyObject {
    var engine: Engine { get }
    /// Das Terminal hat die Tastatur.
    var holdsKeys: Bool { get }
    func changed()
    func contextMenu() -> NSMenu
    /// `true`: die Dateien würden angenommen.
    func fileDrag(_ phase: String, _ paths: [String]) -> Bool
    func dragOutEnded(_ ids: [Int], dropped: Bool)
}

/// Zeigt die Notch und gibt Zeiger, Wischen, Tasten und Dateien weiter.
final class IslandView: NSView, NSDraggingSource, NSTextInputClient {
    var scale: CGFloat = 1
    weak var host: IslandHost?
    private var swipe: CGFloat = 0
    private var scrolled: CGFloat = 0
    private var lastDrag: NSEvent?
    private var dragIDs: [Int] = []
    private var accepts = false
    private var marked = ""

    init(host: IslandHost) {
        self.host = host
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let host, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.scaleBy(x: scale, y: scale)
        host.engine.draw(0, in: ctx)
    }

    private func local(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: p.x / scale, y: p.y / scale)
    }

    private func send(_ event: UInt32, _ e: NSEvent) {
        if event == 0 { host?.engine.pointer(9, NSEvent.mouseLocation) }
        host?.engine.pointer(event, local(e))
        host?.changed()
    }

    override func mouseEntered(with e: NSEvent) { send(0, e) }
    override func mouseMoved(with e: NSEvent) { send(0, e) }
    override func mouseExited(with e: NSEvent) { send(1, e) }
    override func mouseDragged(with e: NSEvent) {
        lastDrag = e
        send(0, e)
    }

    private func modifiers(_ e: NSEvent) {
        host?.engine.pointer(7, CGPoint(x: e.modifierFlags.contains(.shift) ? 1 : 0,
                                        y: e.modifierFlags.contains(.command) ? 1 : 0))
    }

    override func mouseDown(with e: NSEvent) {
        lastDrag = e
        modifiers(e)
        // Wie unter Windows: jeder zweite Klick zählt als Doppelklick.
        send(e.clickCount % 2 == 0 ? 4 : 2, e)
    }

    override func mouseUp(with e: NSEvent) { send(3, e) }

    override func rightMouseDown(with e: NSEvent) {
        // Das Menü nähme dem Terminal die Tastatur.
        if host?.holdsKeys == true { return }
        if host?.engine.pointer(6, local(e)) == true {
            host?.changed()
        } else if let menu = host?.contextMenu() {
            NSMenu.popUpContextMenu(menu, with: e, for: self)
        }
    }

    override func scrollWheel(with e: NSEvent) {
        if e.phase == .began { swipe = 0 }
        if abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) {
            // Rasten: eine Mausrad-Raste oder 30 Punkte auf dem Trackpad.
            let step = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 30 : e.scrollingDeltaY
            scrolled += step
            let notches = scrolled.rounded(.towardZero)
            scrolled -= notches
            // Vom Trackpad auch der Bruchteil: damit gleiten Ablage und Bilder.
            let fine: CGFloat? = e.hasPreciseScrollingDeltas && step != 0 ? step : nil
            if notches != 0 || fine != nil {
                // Mit „natürlichem“ Scrollen zählt der Finger, nicht das Vorzeichen.
                let down = notches != 0 && (e.isDirectionInvertedFromDevice ? notches > 0 : notches < 0)
                var wheel: [String: Any] = ["cmd": "wheel", "delta": notches, "down": down]
                if let fine { wheel["fine"] = fine }
                host?.engine.command(wheel)
                host?.changed()
            }
            return
        }
        guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY), e.momentumPhase == [] else { return }
        let before = swipe
        swipe += e.scrollingDeltaX
        if abs(before) < 60, abs(swipe) >= 60 {
            host?.engine.swipe(forward: swipe < 0)
            host?.changed()
        }
    }

    // MARK: Dateien hinein

    private func paths(_ info: NSDraggingInfo) -> [String] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return (urls ?? []).map(\.path)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // Der eigene Zug zurück ist nichts Neues.
        guard sender.draggingSource as? IslandView == nil else { return [] }
        accepts = host?.fileDrag("drag_enter", paths(sender)) ?? false
        return accepts ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { accepts ? .copy : [] }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        _ = host?.fileDrag("drag_leave", [])
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard accepts else { return false }
        _ = host?.fileDrag("drop", paths(sender))
        return true
    }

    // MARK: Dateien hinaus

    func startDrag(_ files: [String], ids: [Int]) {
        guard let event = lastDrag, !files.isEmpty else { return }
        dragIDs = ids
        let at = convert(event.locationInWindow, from: nil)
        let items = files.map { path -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: path) as NSURL)
            item.setDraggingFrame(NSRect(x: at.x - 24, y: at.y - 24, width: 48, height: 48),
                                  contents: NSWorkspace.shared.icon(forFile: path))
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }

    /// Nie verschieben: das Ziel bekommt eine Kopie oder einen Verweis, die
    /// Datei bleibt, wo sie ist.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        DragRule.out
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        host?.dragOutEnded(dragIDs, dropped: operation != [])
    }

    // MARK: Tastatur

    /// Klicks in der Kopfzeile nehmen dem Terminal die Tastatur nicht.
    override var acceptsFirstResponder: Bool { host?.holdsKeys != true }

    private func key(_ name: String, _ extra: [String: Any] = [:]) {
        host?.engine.command(["cmd": "key", "key": name].merging(extra) { a, _ in a })
        host?.changed()
    }

    override func keyDown(with e: NSEvent) {
        interpretKeyEvents([e])
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.isKeyWindow == true, window?.firstResponder === self, e.modifierFlags.contains(.command) else { return false }
        switch e.charactersIgnoringModifiers {
        case "a": key("select_all")
        case "c": key("copy")
        case "x": key("cut")
        case "v": key("paste", ["text": NSPasteboard.general.string(forType: .string) ?? ""])
        default: return false
        }
        return true
    }

    override func doCommand(by selector: Selector) {
        let shift = NSEvent.modifierFlags.contains(.shift)
        let names: [Selector: String] = [
            #selector(deleteBackward(_:)): "backspace", #selector(deleteForward(_:)): "delete",
            #selector(insertNewline(_:)): "enter", #selector(cancelOperation(_:)): "escape",
            #selector(moveUp(_:)): "up", #selector(moveDown(_:)): "down",
            #selector(moveLeft(_:)): "left", #selector(moveRight(_:)): "right",
            #selector(moveLeftAndModifySelection(_:)): "left", #selector(moveRightAndModifySelection(_:)): "right",
            #selector(moveToBeginningOfLine(_:)): "home", #selector(moveToEndOfLine(_:)): "end",
        ]
        if let name = names[selector] { key(name, ["shift": shift]) }
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        marked = ""
        key("text", ["text": text])
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = (string as? NSAttributedString)?.string ?? string as? String ?? ""
    }
    func unmarkText() { marked = "" }
    func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: marked.utf16.count) }
    func hasMarkedText() -> Bool { !marked.isEmpty }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        window?.convertToScreen(convert(bounds, to: nil)) ?? .zero
    }
    func characterIndex(for point: NSPoint) -> Int { 0 }
}
