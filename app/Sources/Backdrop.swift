import AppKit

/// Das Material hinter der Form: Milchglas oder Liquid Glass. Die oberen Ecken
/// liegen über dem Fensterrand, sichtbar sind nur die unteren.
final class Backdrop: NSView {
    private var glass: NSView?
    private var kind: UInt32 = 0

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `body` in Punkten dieser Ansicht (Ursprung unten links).
    func show(kind new: UInt32, body: CGRect, radius: CGFloat, dark: Bool) {
        if new != kind {
            kind = new
            glass?.removeFromSuperview()
            glass = make(new)
            if let glass { addSubview(glass) }
        }
        guard let glass else { return }
        glass.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let frame = CGRect(x: body.minX, y: body.minY, width: body.width, height: body.height + radius)
        if glass.frame != frame { glass.frame = frame }
        if let g = glass as? NSGlassEffectView, g.cornerRadius != radius { g.cornerRadius = radius }
        if let v = glass as? NSVisualEffectView, v.maskImage?.capInsets.left != radius { v.maskImage = Self.mask(radius) }
    }

    private func make(_ kind: UInt32) -> NSView? {
        switch kind {
        case 1:
            let v = NSVisualEffectView()
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            return v
        case 2: return NSGlassEffectView()
        default: return nil
        }
    }

    private static func mask(_ r: CGFloat) -> NSImage {
        let side = 2 * r + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }
}
