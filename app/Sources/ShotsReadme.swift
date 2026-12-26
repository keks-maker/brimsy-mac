import AppKit

/// Die Bilder der README, aus den Einzelbildern zusammengesetzt: gleicher
/// Aufbau und gleiche Breite wie die der veröffentlichten.
extension Shots {
    static func readme(from shots: URL, into dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let load = { (name: String) -> CGImage? in
            NSBitmapImageRep(data: (try? Data(contentsOf: shots.appendingPathComponent(name + ".png"))) ?? Data())?.cgImage
        }
        let all = { (names: [String]) in names.compactMap(load) }
        column(all(["rex-zu", "rex-karten", "rex-terminal"]), width: 1460, margin: 30, gap: 30, dir, "terminal-steps")
        column(all(["sitzungen-notch-ruht", "sitzungen-notch-vier-266", "sitzungen-meldung-zweite", "sitzungen-seite-fuenf"]),
               width: 1040, margin: 20, gap: 24, dir, "sessions")
        cells(all(["seite-musik", "seite-songtext", "seite-pomodoro", "seite-wasser", "seite-aufgaben", "seite-planer",
                   "seite-ablage", "seite-zwischenablage", "seite-geraete", "kalender"]),
              cell: CGSize(width: 650, height: 430.8), image: 620, dir, "pages")
        cells(all(["stil-classic", "stil-smoke", "stil-frost", "stil-liquid", "stil-light", "stil-rusty-files"]),
              cell: CGSize(width: 660, height: 310), image: 640, dir, "styles")
        for (from, name, width) in [("einstellungen-links", "helpers", 1300.0), ("einstellungen-look", "settings", 1200),
                                    ("figuren", "mascots", 1100)] {
            column(all([from]), width: width, margin: 0, gap: 0, dir, name)
        }
    }

    private static func height(_ image: CGImage, _ width: CGFloat) -> CGFloat {
        (CGFloat(image.height) * width / CGFloat(image.width)).rounded()
    }

    /// `boxes` zählen von oben links.
    private static func compose(_ images: [(CGImage, CGRect)], _ size: CGSize, _ dir: URL, _ name: String) {
        guard !images.isEmpty, let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(srgbRed: 58 / 255, green: 42 / 255, blue: 154 / 255, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.interpolationQuality = .high
        for (image, box) in images {
            ctx.draw(image, in: CGRect(x: box.minX, y: size.height - box.maxY, width: box.width, height: box.height))
        }
        write(ctx.makeImage(), dir, name)
    }

    private static func column(_ images: [CGImage], width: CGFloat, margin: CGFloat, gap: CGFloat, _ dir: URL, _ name: String) {
        var y = margin
        let inner = width - 2 * margin
        let placed = images.map { image -> (CGImage, CGRect) in
            let box = CGRect(x: margin, y: y, width: inner, height: height(image, inner))
            y = box.maxY + gap
            return (image, box)
        }
        compose(placed, CGSize(width: width, height: y - gap + margin), dir, name)
    }

    /// Zwei Spalten, jedes Bild mittig in seinem Feld.
    private static func cells(_ images: [CGImage], cell: CGSize, image width: CGFloat, _ dir: URL, _ name: String) {
        let placed = images.enumerated().map { i, image -> (CGImage, CGRect) in
            let h = height(image, width)
            return (image, CGRect(x: CGFloat(i % 2) * cell.width + (cell.width - width) / 2,
                                  y: (CGFloat(i / 2) * cell.height + (cell.height - h) / 2).rounded(), width: width, height: h))
        }
        compose(placed, CGSize(width: cell.width * 2, height: (cell.height * CGFloat((images.count + 1) / 2)).rounded()), dir, name)
    }
}
