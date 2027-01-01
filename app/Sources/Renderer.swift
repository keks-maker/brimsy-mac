import AppKit

/// Führt die Befehlsliste der Brücke mit CoreGraphics aus. Der Kontext hat den
/// Ursprung oben links.
enum Renderer {
    static var family = ""

    static func font(_ size: CGFloat, _ weight: Int, _ tabular: Bool) -> NSFont {
        let w: NSFont.Weight = [.regular, .medium, .semibold, .bold][min(max(weight, 0), 3)]
        let system: NSFont = tabular ? .monospacedDigitSystemFont(ofSize: size, weight: w) : .systemFont(ofSize: size, weight: w)
        // Die Schrift von Rusty Files, wenn der Stil ihr folgt und es sie gibt.
        guard !family.isEmpty, !tabular else { return system }
        let wanted = NSFontDescriptor(fontAttributes: [.family: family, .traits: [NSFontDescriptor.TraitKey.weight: w]])
        return NSFont(descriptor: wanted, size: size) ?? system
    }

    private static func color(_ c: (Float, Float, Float, Float)) -> CGColor {
        CGColor(srgbRed: CGFloat(c.0), green: CGFloat(c.1), blue: CGFloat(c.2), alpha: CGFloat(c.3))
    }

    static func draw(_ list: BrimsyDrawList, in ctx: CGContext, images: (Int) -> CGImage? = { _ in nil }) {
        guard let cmds = list.cmds else { return }
        var logical = CGAffineTransform.identity
        var stack: [CGAffineTransform] = []
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for i in 0..<list.n_cmds {
            let c = cmds[i]
            let a = withUnsafeBytes(of: c.a) { Array($0.bindMemory(to: Float.self)).map { CGFloat($0) } }
            let fill = color(c.color)
            switch c.op {
            case 1, 2:
                let r = CGRect(x: a[0], y: a[1], width: max(a[2], 0), height: max(a[3], 0))
                let rad = max(0, min(a[4], r.width / 2, r.height / 2))
                let path = CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
                ctx.addPath(path)
                if c.op == 1 {
                    ctx.setFillColor(fill)
                    ctx.fillPath()
                } else {
                    ctx.setStrokeColor(fill)
                    ctx.setLineWidth(a[5])
                    ctx.strokePath()
                }
            case 3:
                ctx.setFillColor(fill)
                ctx.fillEllipse(in: CGRect(x: a[0] - a[2], y: a[1] - a[2], width: 2 * a[2], height: 2 * a[2]))
            case 4:
                ctx.setStrokeColor(fill)
                ctx.setLineWidth(a[4])
                ctx.move(to: CGPoint(x: a[0], y: a[1]))
                ctx.addLine(to: CGPoint(x: a[2], y: a[3]))
                ctx.strokePath()
            case 5:
                let from = a[3] * 2 * .pi - .pi / 2
                ctx.setStrokeColor(fill)
                ctx.setLineWidth(a[5])
                ctx.addArc(center: CGPoint(x: a[0], y: a[1]), radius: a[2], startAngle: from,
                           endAngle: from + a[4] * 2 * .pi, clockwise: false)
                ctx.strokePath()
            case 6:
                let path = Renderer.path(UnsafeBufferPointer(start: list.segs! + Int(c.off), count: Int(c.len)))
                if c.flags & 1 != 0 {
                    ctx.addPath(path)
                    if c.flags & 4 != 0 {
                        fadingFill(fill, from: (a[1], a[3]), to: (a[2], a[4]), ctx)
                    } else {
                        ctx.setFillColor(fill)
                        ctx.fillPath()
                    }
                }
                if c.flags & 2 != 0 {
                    ctx.addPath(path)
                    ctx.setLineWidth(a[0])
                    if c.flags & 4 != 0 {
                        fading(color(c.color2), from: a[1], to: a[2], ctx)
                    } else {
                        ctx.setStrokeColor(color(c.color2))
                        ctx.strokePath()
                    }
                }
            case 8:
                let bytes = UnsafeBufferPointer(start: list.text! + Int(c.off), count: Int(c.len))
                text(String(decoding: bytes, as: UTF8.self), in: CGRect(x: a[0], y: a[1], width: a[2], height: a[3]),
                     font: font(a[4], Int(a[5]), c.flags & 1 != 0), color: fill, align: Int(a[6]),
                     wrap: c.flags & 2 != 0, top: c.flags & 4 != 0, line: a[7], ctx: ctx)
            case 9:
                stack.append(logical)
                ctx.saveGState()
                ctx.clip(to: CGRect(x: a[0], y: a[1], width: max(a[2], 0), height: max(a[3], 0)))
            case 10:
                if let t = stack.popLast() {
                    ctx.restoreGState()
                    apply(logical, over: t, ctx)
                }
            case 11:
                let t = CGAffineTransform(a: a[0], b: a[1], c: a[2], d: a[3], tx: a[4], ty: a[5])
                apply(t, over: logical, ctx)
                logical = t
            case 12:
                guard let image = images(Int(a[5])) else { break }
                let r = CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
                let rad = max(0, min(a[4], r.width / 2, r.height / 2))
                // Füllend wie im Original; der Kontext hat y nach unten.
                let k = max(r.width / CGFloat(image.width), r.height / CGFloat(image.height))
                let size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
                ctx.saveGState()
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil))
                ctx.clip()
                ctx.setAlpha(CGFloat(c.color.3))
                ctx.translateBy(x: r.midX, y: r.midY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
                ctx.restoreGState()
            default:
                break
            }
        }
        while stack.popLast() != nil { ctx.restoreGState() }
        ctx.restoreGState()
    }

    static func path(_ segs: some Sequence<BrimsySeg>) -> CGMutablePath {
        let path = CGMutablePath()
        for s in segs {
            let p = withUnsafeBytes(of: s.p) { Array($0.bindMemory(to: Float.self)).map { CGFloat($0) } }
            let pt = { (k: Int) in CGPoint(x: p[k], y: p[k + 1]) }
            switch s.kind {
            case 0: path.move(to: pt(0))
            case 1: path.addLine(to: pt(0))
            case 2: path.addQuadCurve(to: pt(2), control: pt(0))
            case 3: path.addCurve(to: pt(4), control1: pt(0), control2: pt(2))
            default: path.closeSubpath()
            }
        }
        return path
    }

    /// Zieht den gesetzten Pfad als Linie, die von `y0` (unsichtbar) bis `y1`
    /// (voll) einblendet.
    private static func fading(_ color: CGColor, from y0: CGFloat, to y1: CGFloat, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let colors = [color.copy(alpha: 0)!, color] as CFArray
        if let g = CGGradient(colorsSpace: color.colorSpace, colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()
    }

    /// Füllt den gesetzten Pfad mit einem senkrechten Verlauf der Deckkraft.
    private static func fadingFill(_ color: CGColor, from: (y: CGFloat, alpha: CGFloat), to: (y: CGFloat, alpha: CGFloat),
                                   _ ctx: CGContext) {
        ctx.saveGState()
        ctx.clip()
        let colors = [color.copy(alpha: color.alpha * from.alpha)!, color.copy(alpha: color.alpha * to.alpha)!] as CFArray
        if let g = CGGradient(colorsSpace: color.colorSpace, colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: from.y), end: CGPoint(x: 0, y: to.y),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()
    }

    private static func apply(_ new: CGAffineTransform, over old: CGAffineTransform, _ ctx: CGContext) {
        guard new != old, abs(old.a * old.d - old.b * old.c) > 1e-6 else { return }
        ctx.concatenate(old.inverted())
        ctx.concatenate(new)
    }

    private static func text(_ s: String, in r: CGRect, font: NSFont, color: CGColor, align: Int, wrap: Bool, top: Bool, line: CGFloat, ctx: CGContext) {
        let style = NSMutableParagraphStyle()
        style.alignment = [NSTextAlignment.left, .center, .right][min(max(align, 0), 2)]
        style.lineBreakMode = wrap ? .byWordWrapping : .byTruncatingTail
        if wrap, line > 0 {
            style.minimumLineHeight = font.pointSize * line
            style.maximumLineHeight = font.pointSize * line
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor(cgColor: color) ?? .white, .paragraphStyle: style,
        ]
        let str = NSAttributedString(string: s, attributes: attrs)
        let height = wrap
            ? str.boundingRect(with: CGSize(width: r.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
            : font.ascender - font.descender
        // Senkrecht mittig (wie im Original) oder oben.
        let box = CGRect(x: r.minX, y: top ? r.minY : r.midY - height / 2, width: r.width, height: ceil(height) + 1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        str.draw(with: box, options: wrap ? [.usesLineFragmentOrigin] : [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Ein Bild der Befehlsliste in `size` Punkten, `scale` Pixel je Punkt.
    static func image(_ list: BrimsyDrawList, size: CGSize, scale: CGFloat, background: NSColor? = nil,
                      images: (Int) -> CGImage? = { _ in nil }) -> CGImage? {
        let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        if let background {
            ctx.setFillColor(background.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        draw(list, in: ctx, images: images)
        return ctx.makeImage()
    }
}
