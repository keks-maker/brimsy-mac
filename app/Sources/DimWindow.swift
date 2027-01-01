import AppKit
import IOKit

/// Die Penumbra der Tour: der Bildschirm hinter der Notch wird dunkler
/// (`dim.rs` des Originals). Sie nimmt keine Klicks und erscheint nicht auf
/// Bildschirmfotos; das Fenster gibt es nur, solange etwas davon zu sehen ist.
final class DimWindow {
    private static let dark: CGFloat = 0.5
    private static let fade = 0.4

    private var window: NSWindow?
    private var on = false

    /// Verdunkelt `screen`, oder mit `nil` wieder hell.
    func show(_ screen: NSRect?) {
        if let screen {
            let w = window ?? open()
            window = w
            if w.frame != screen { w.setFrame(screen, display: false) }
            if !on {
                on = true
                w.orderFrontRegardless()
                animate(w, to: Self.dark, done: nil)
            }
        } else if on, let w = window {
            on = false
            animate(w, to: 0) { [weak self] in
                guard let self, !on else { return }
                w.orderOut(nil)
                window = nil
            }
        }
    }

    private func animate(_ w: NSWindow, to alpha: CGFloat, done: (() -> Void)?) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Self.fade
            w.animator().alphaValue = alpha
        }, completionHandler: done)
    }

    private func open() -> NSWindow {
        let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Unter der Notch, über allem anderen.
        w.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.isOpaque = false
        w.backgroundColor = .black
        w.alphaValue = 0
        w.hasShadow = false
        w.hidesOnDeactivate = false
        w.ignoresMouseEvents = true
        w.sharingType = .none
        w.animationBehavior = .none
        w.isReleasedWhenClosed = false
        return w
    }

    /// Ob der Mac ein Trackpad hat; dafür braucht es keine Erlaubnis.
    static let hasTrackpad: Bool = {
        let found = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"))
        if found != 0 { IOObjectRelease(found) }
        return found != 0
    }()
}
