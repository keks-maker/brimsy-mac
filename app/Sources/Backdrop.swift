import AppKit

/// Das Material hinter der Form: Milchglas oder Liquid Glass, auf genau die
/// Form samt Schultern zugeschnitten. Die Kurve liefert die Brücke.
final class Backdrop: NSView {
    private var glass: NSView?
    private var kind: UInt32 = 0
    /// Liquid Glass kennt nur runde Ecken; sein Träger schneidet es zu.
    private var cut: CAShapeLayer?
    /// Wofür Maske oder Zuschnitt zuletzt gebaut wurden.
    private var key: [CGFloat] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `body` in Punkten dieser Ansicht (Ursprung unten links), die Maße von
    /// `frame` ohne `scale`.
    func show(kind new: UInt32, body: CGRect, frame: BrimsyFrame, scale k: CGFloat, dark: Bool) {
        if new != kind {
            kind = new
            // Liquid Glass sitzt in seinem Träger.
            (cut == nil ? glass : glass?.superview)?.removeFromSuperview()
            key = []
            cut = nil
            glass = make(new)
        }
        guard let glass, body.height > 0 else { return }
        glass.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let r = CGFloat(frame.radius) * k, s = CGFloat(frame.shoulder) * k, sh = CGFloat(frame.shoulder_h) * k
        let area = body.insetBy(dx: -s, dy: 0)
        if let v = glass as? NSVisualEffectView {
            if v.frame != area { v.frame = area }
            // Dehnbar, solange zwischen Schulter und Ecke eine Zeile gerade
            // bleibt. Oben und unten gleich große Kappen: in welcher Richtung
            // AppKit die Ränder einer Maske zählt, spielt dann keine Rolle.
            // Ganze Punkte, damit auch krumme Größen nahtlos dehnen.
            let capX = (s + r).rounded(.up), capY = max(sh, r).rounded(.up)
            let cap = CGSize(width: 2 * capX + 1, height: 2 * capY + 1)
            let stretch = cap.width <= area.width && cap.height <= area.height
            let wanted = stretch ? [r, s, sh, k] : [r, s, sh, k, area.width, area.height]
            guard wanted != key else { return }
            key = wanted
            v.maskImage = Self.mask(stretch ? cap : area.size, radius: frame.radius, scale: k)
            if stretch {
                v.maskImage?.capInsets = NSEdgeInsets(top: capY, left: capX, bottom: capY, right: capX)
                v.maskImage?.resizingMode = .stretch
            }
        } else if let g = glass as? NSGlassEffectView, let holder = g.superview, let cut {
            if holder.frame != area { holder.frame = area }
            // Die oberen Ecken des Glases liegen über dem Fensterrand.
            let full = CGRect(x: 0, y: 0, width: area.width, height: area.height + r)
            if g.frame != full { g.frame = full }
            if g.cornerRadius != r { g.cornerRadius = r }
            let wanted = [r, s, sh, k, area.width, area.height]
            guard wanted != key else { return }
            key = wanted
            // Die Kurve zählt von oben, die Ebene von unten.
            var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: area.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cut.path = Self.path(area.size, radius: frame.radius, scale: k).copy(using: &flip)
            CATransaction.commit()
        }
    }

    private func make(_ kind: UInt32) -> NSView? {
        switch kind {
        case 1:
            let v = NSVisualEffectView()
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            addSubview(v)
            return v
        case 2:
            let holder = NSView(), shape = CAShapeLayer(), glass = NSGlassEffectView()
            holder.wantsLayer = true
            holder.layer?.mask = shape
            holder.addSubview(glass)
            addSubview(holder)
            cut = shape
            return glass
        default: return nil
        }
    }

    /// Die Form in einer Fläche der Größe `size` (Punkte, Ursprung oben links):
    /// die Schultern füllen die Breite, der Körper die Höhe.
    static func path(_ size: CGSize, radius: Float, scale k: CGFloat) -> CGPath {
        var segs = [BrimsySeg](repeating: BrimsySeg(), count: 24)
        let h = Float(size.height / k)
        // Erst die Schulter, dann der Körper in dem, was zwischen beiden bleibt.
        let s = brimsy_shoulder(radius)
        let w = max(Float(size.width / k) - 2 * s, 0)
        let n = brimsy_outline(w, h, radius, &segs, segs.count)
        var grow = CGAffineTransform(scaleX: k, y: k)
        let path = Renderer.path(segs.prefix(n))
        return path.copy(using: &grow) ?? path
    }

    private static func mask(_ size: CGSize, radius: Float, scale k: CGFloat) -> NSImage {
        let shape = path(size, radius: radius, scale: k)
        return NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(shape)
            ctx.setFillColor(.black)
            ctx.fillPath()
            return true
        }
    }
}
