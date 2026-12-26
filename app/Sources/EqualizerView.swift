import AppKit

/// Der laufende Equalizer auf eigenen Ebenen: Core Animation bewegt die Balken
/// in einer Schleife, die App zeichnet dafür nichts und wacht nicht auf.
final class EqualizerView: NSView {
    /// `brimsy_equalizer`: die Höhen der Vorlage, Bild für Bild.
    private struct Loop {
        var fps = 8.0
        var barWidth: CGFloat = 0, step: CGFloat = 0, tallest: CGFloat = 0
        var bars: [[CGFloat]] = []

        static func load() -> Loop {
            var values = [Float](repeating: 0, count: brimsy_equalizer(nil, 0))
            _ = values.withUnsafeMutableBufferPointer { brimsy_equalizer($0.baseAddress, $0.count) }
            let count = Int(values[3])
            var loop = Loop(fps: Double(values[0]), barWidth: CGFloat(values[1]), step: CGFloat(values[2]))
            let heights = values.dropFirst(4).map { CGFloat($0) }
            loop.tallest = heights.max() ?? 0
            loop.bars = (0..<count).map { bar in stride(from: bar, to: heights.count, by: count).map { heights[$0] } }
            return loop
        }
    }

    private lazy var loop = Loop.load()
    private var bars: [CALayer] = []
    private var scale: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
    }
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `at`: linke Kante und Mitte in der Zeichnung der Brücke (Ursprung oben
    /// links); `height`: Höhe des Fensters in Punkten. `nil`: nichts zu sehen.
    func show(_ at: CGPoint?, scale k: CGFloat, height: CGFloat) {
        guard let at else {
            isHidden = true
            bars.forEach { $0.removeAllAnimations() }
            return
        }
        isHidden = false
        let width = loop.step * CGFloat(loop.bars.count - 1) + loop.barWidth
        let box = CGRect(x: at.x * k, y: height - (at.y + loop.tallest / 2) * k, width: width * k, height: loop.tallest * k)
        if frame != box { frame = box }
        if bars.isEmpty {
            bars = loop.bars.map { _ in
                let bar = CALayer()
                bar.backgroundColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95)
                layer?.addSublayer(bar)
                return bar
            }
        }
        if scale != k || bars.first?.animation(forKey: "eq") == nil {
            scale = k
            animate()
        }
    }

    private func animate() {
        let duration = Double(loop.bars.first?.count ?? 0) / loop.fps
        guard let layer, duration > 0 else { return }
        // Die Schleife zählt in der Uhr der Brücke, wie die Zeichnung.
        let start = layer.convertTime((CACurrentMediaTime() / duration).rounded(.down) * duration, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            let heights = loop.bars[i].map { $0 * scale }
            bar.bounds = CGRect(x: 0, y: 0, width: loop.barWidth * scale, height: heights[0])
            bar.position = CGPoint(x: (CGFloat(i) * loop.step + loop.barWidth / 2) * scale, y: loop.tallest * scale / 2)
            bar.cornerRadius = loop.barWidth * scale / 2
            let dance = CAKeyframeAnimation(keyPath: "bounds.size.height")
            dance.values = heights
            dance.calculationMode = .discrete
            dance.keyTimes = (0...heights.count).map { NSNumber(value: Double($0) / Double(heights.count)) }
            dance.duration = duration
            dance.repeatCount = .infinity
            dance.beginTime = start
            dance.isRemovedOnCompletion = false
            bar.add(dance, forKey: "eq")
        }
        CATransaction.commit()
    }
}
