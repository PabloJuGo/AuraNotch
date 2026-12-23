import AppKit
import AuraCore
import CoreImage
import SwiftUI

/// Letra dibujada con Core Animation: cascada, desenfoque y barrido por palabra los mueve el servidor de render,
/// así que la app no trabaja por fotograma (la versión en SwiftUI costaba ~10 % de CPU medido).
struct LyricsCanvas: NSViewRepresentable {
    let lines: [LyricLine]
    let current: Int?
    let playing: Bool
    /// Cambia cuando la posición salta: hay que recolocar el barrido.
    let epoch: Int
    let glow: NSColor
    let motion: MotionPreference
    let position: () -> TimeInterval?
    let onSeek: ((TimeInterval) -> Void)?

    func makeNSView(context: Context) -> LyricsCanvasView { LyricsCanvasView() }
    func updateNSView(_ view: LyricsCanvasView, context: Context) { view.apply(self) }
}

final class LyricsCanvasView: NSView {
    private static let font: NSFont = {
        let f = NSFont.systemFont(ofSize: 23, weight: .bold)
        return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 23) } ?? f
    }()
    private static let rowHeight: CGFloat = 29, gap: CGFloat = 13, blurPad: CGFloat = 10, sweepEdge: CGFloat = 16
    private static let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
    private static let ci = CIContext()

    /// Una línea: nítida, desenfocada y, encima, las palabras que se van iluminando.
    @MainActor private final class Row {
        let line: LyricLine, widths: [CGFloat]
        var frames: [CGRect] = [], height: CGFloat = 0, y: CGFloat = 0
        let root = CALayer(), sharp = CALayer(), soft = CALayer(), lit = CALayer()

        init(_ line: LyricLine) {
            self.line = line
            widths = line.words.map { ceil(($0.text as NSString).size(withAttributes: LyricsCanvasView.attributes).width) }
            root.anchorPoint = CGPoint(x: 0, y: 0.5)
            lit.shadowOffset = .zero; lit.shadowRadius = 9; lit.shadowOpacity = 0.6
            for l in [sharp, soft, lit] { l.opacity = 0; root.addSublayer(l) }
        }

        /// Reparte las palabras en renglones. `true` si algo cambió.
        func flow(_ width: CGFloat) -> Bool {
            var x: CGFloat = 0, y: CGFloat = 0, out: [CGRect] = []
            for w in widths {
                if x > 0, x + w > width { x = 0; y += LyricsCanvasView.rowHeight }
                out.append(CGRect(x: x, y: y, width: w, height: LyricsCanvasView.rowHeight)); x += w
            }
            guard out != frames else { return false }
            frames = out; height = y + LyricsCanvasView.rowHeight
            sharp.contents = nil; soft.contents = nil
            return true
        }
    }

    private var rows: [Row] = []
    private var state: LyricsCanvas?
    private var laidOut: CGFloat = 0
    private let stage = CALayer(), fade = CAGradientLayer()
    private var hovered: Int?
    /// Desplazamiento a mano; la letra vuelve a seguir la canción al cambiar de línea pasado un momento.
    private var manual: CGFloat = 0, manualAt: TimeInterval = -.infinity
    private var browsing: Bool { manual != 0 }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(stage)
        fade.colors = [NSColor.clear, .white, .white, .clear].map(\.cgColor)
        fade.locations = [0, 0.16, 0.78, 1]
        layer?.mask = fade
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }

    func apply(_ new: LyricsCanvas) {
        let old = state
        state = new
        if old?.lines != new.lines {
            rows.forEach { $0.root.removeFromSuperlayer() }
            rows = new.lines.map(Row.init)
            rows.forEach { stage.addSublayer($0.root) }
            manual = 0; hovered = nil; laidOut = 0
            needsLayout = true
            return
        }
        if old?.glow != new.glow { rows.forEach { $0.lit.shadowColor = new.glow.cgColor } }
        if old?.current != new.current {
            if CACurrentMediaTime() - manualAt > 2.5 { manual = 0 }
            place(animated: old?.current != nil && new.motion == .full)
            relight()
        } else if old?.playing != new.playing || old?.epoch != new.epoch { relight() }
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fade.frame = bounds; stage.frame = bounds
        CATransaction.commit()
        guard bounds.width > 1, bounds.size.width != laidOut || needsPlacing else { return }
        laidOut = bounds.width; placedHeight = bounds.height
        var y: CGFloat = 0
        // La línea activa crece un poco: se reserva ese ancho.
        for row in rows { _ = row.flow(bounds.width - 6); row.y = y; y += row.height + Self.gap }
        place(animated: false)
        relight()
    }
    private var placedHeight: CGFloat = 0
    private var needsPlacing: Bool { placedHeight != bounds.height }

    // MARK: Colocación

    private func place(animated: Bool) {
        guard let state, !rows.isEmpty, laidOut > 0 else { return }
        let cur = state.current, focus = min(cur ?? 0, rows.count - 1)
        let anchor = bounds.height * 0.34, end = rows[rows.count - 1]
        manual = min(max(manual, -rows[focus].y), end.y - rows[focus].y)
        let offset = rows[focus].y - anchor + manual
        let t = CACurrentMediaTime()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, row) in rows.enumerated() {
            let target = CGPoint(x: 0, y: row.y - offset + row.height / 2)
            let before = row.root.presentation()?.position.y ?? row.root.position.y
            func inView(_ y: CGFloat) -> Bool { y + row.height > -40 && y - row.height < bounds.height + 40 }
            let visible = inView(target.y) || (animated && inView(before))
            row.root.isHidden = !visible
            row.root.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: row.height)
            row.root.position = target
            guard visible else { row.root.removeAllAnimations(); clear(row); continue }
            draw(row)
            let active = i == cur, scale: CGFloat = active || state.motion != .full ? 1 : 0.95
            let oldScale = (row.root.presentation() ?? row.root).transform.m11
            row.root.transform = CATransform3DMakeScale(scale, scale, 1)
            if animated {
                // Cascada: cada línea arranca un poco después que la de encima.
                let delay = Double(min(max(i - focus + 1, 0), 7)) * 0.045
                spring(row.root, "position.y", before, target.y, t + delay)
                spring(row.root, "transform.scale", oldScale, scale, t + delay)
            }
        }
        CATransaction.commit()
        shade(duration: animated ? 0.45 : 0)
        // Al hojear, la línea actual pudo salir de la vista y perder su barrido.
        if let cur, rows.indices.contains(cur), !rows[cur].root.isHidden, rows[cur].lit.sublayers == nil { relight() }
    }

    private func spring(_ layer: CALayer, _ key: String, _ from: CGFloat, _ to: CGFloat, _ begin: CFTimeInterval) {
        let a = CASpringAnimation(perceptualDuration: 0.7, bounce: 0.14)
        a.keyPath = key; a.fromValue = from; a.toValue = to
        a.beginTime = layer.convertTime(begin, from: nil); a.fillMode = .backwards; a.duration = a.settlingDuration
        layer.add(a, forKey: key)
    }

    /// Nitidez y brillo según la distancia a la línea actual (al hojear a mano, todo nítido).
    private func shade(duration: TimeInterval) {
        guard let state else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration); CATransaction.setDisableActions(duration == 0)
        for (i, row) in rows.enumerated() where !row.root.isHidden {
            let d = abs(i - (state.current ?? -1)), clear = browsing || state.motion != .full
            let (sharp, soft): (Float, Float) = i == hovered && d > 0 ? (0.85, 0) : d == 0 ? (0.3, 0) : d == 1 ? (0.42, 0)
                : clear ? (0.35, 0) : d == 2 ? (0, 0.42) : (0, 0.28)
            row.sharp.opacity = sharp; row.soft.opacity = soft
            if d != 0 { row.lit.opacity = 0 }
        }
        CATransaction.commit()
    }

    // MARK: Barrido por palabra

    /// Reconstruye el barrido de la línea actual desde la posición real: vale igual al avanzar, pausar o saltar.
    private func relight() {
        guard let state, let i = state.current, rows.indices.contains(i), laidOut > 0 else { return }
        let row = rows[i], now = state.position() ?? .infinity, t = CACurrentMediaTime()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        row.lit.sublayers = nil
        row.lit.frame = CGRect(origin: .zero, size: row.root.bounds.size)
        row.lit.shadowColor = state.glow.cgColor
        row.lit.opacity = 1
        for (word, frame) in zip(row.line.words, row.frames) {
            let w = CALayer(), mask = CAGradientLayer(), full = frame.width + Self.sweepEdge
            w.frame = frame
            w.contents = bitmap(frame.size) { (word.text as NSString).draw(at: .zero, withAttributes: Self.attributes) }
            w.contentsScale = scale
            mask.colors = [NSColor.white.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
            mask.startPoint = CGPoint(x: 0, y: 0.5); mask.endPoint = CGPoint(x: 1, y: 0.5)
            mask.locations = [0, NSNumber(value: Double(frame.width / full)), 1]
            mask.anchorPoint = .zero
            mask.bounds = CGRect(x: 0, y: 0, width: full, height: frame.height)
            let done = state.motion != .full ? 1 : min(max((now - word.start) / (word.end - word.start), 0), 1)
            let from = -full * (1 - done)
            mask.position = CGPoint(x: state.playing ? 0 : from, y: 0)
            if state.playing, done < 1 {
                let a = CABasicAnimation(keyPath: "position.x")
                a.fromValue = from; a.toValue = 0
                a.duration = (word.end - word.start) * (1 - done)
                a.beginTime = mask.convertTime(t + max(0, word.start - now), from: nil); a.fillMode = .backwards
                mask.add(a, forKey: "sweep")
            }
            w.mask = mask
            row.lit.addSublayer(w)
        }
        CATransaction.commit()
    }

    // MARK: Imágenes

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// Solo las líneas a la vista tienen imagen; al salir se liberan.
    private func draw(_ row: Row) {
        guard row.sharp.contents == nil else { return }
        let size = CGSize(width: bounds.width, height: row.height), pad = Self.blurPad
        func text() { for (w, f) in zip(row.line.words, row.frames) { (w.text as NSString).draw(at: f.origin, withAttributes: Self.attributes) } }
        row.sharp.contents = bitmap(size, text)
        row.sharp.frame = CGRect(origin: .zero, size: size)
        row.soft.frame = row.sharp.frame.insetBy(dx: -pad, dy: -pad)
        if let padded = bitmap(row.soft.frame.size, { NSGraphicsContext.current?.cgContext.translateBy(x: pad, y: pad); text() }) {
            let image = CIImage(cgImage: padded)
            row.soft.contents = Self.ci.createCGImage(image.applyingGaussianBlur(sigma: 1.7 * scale), from: image.extent)
        }
        row.sharp.contentsScale = scale; row.soft.contentsScale = scale
    }

    private func clear(_ row: Row) { row.sharp.contents = nil; row.soft.contents = nil; row.lit.sublayers = nil }

    private func bitmap(_ size: CGSize, _ draw: () -> Void) -> CGImage? {
        let s = scale
        guard let ctx = CGContext(data: nil, width: max(1, Int(ceil(size.width * s))), height: max(1, Int(ceil(size.height * s))), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(ctx.height)); ctx.scaleBy(x: s, y: -s)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: Ratón

    private func index(at event: NSEvent) -> Int? {
        let y = convert(event.locationInWindow, from: nil).y
        return rows.firstIndex { !$0.root.isHidden && abs($0.root.position.y - y) <= ($0.height + Self.gap) / 2 }
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        guard let seek = state?.onSeek, let i = index(at: event) else { return }
        manual = 0
        place(animated: state?.motion == .full)
        seek(rows[i].line.time)
    }

    override func mouseMoved(with event: NSEvent) { hover(state?.onSeek == nil ? nil : index(at: event)) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    private func hover(_ i: Int?) { if i != hovered { hovered = i; shade(duration: 0.15) } }

    override func scrollWheel(with event: NSEvent) {
        guard event.scrollingDeltaY != 0 else { return }
        manual -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)
        manualAt = CACurrentMediaTime()
        place(animated: false)
    }
}
