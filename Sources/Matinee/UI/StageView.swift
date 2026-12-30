import AppKit
import MatineeCore
import QuartzCore
import SwiftUI

/// Where the film is right now. Kept apart, so that only the playhead and the clock are drawn again for each picture.
@MainActor @Observable final class FilmClock {
    static let shared = FilmClock()
    var time = 0.0
}

/// Draws the film: live while it is made, and when it plays.
final class StageNSView: NSView {
    private let gear = Gear.shared, renderer = FilmRenderer()
    private let metal = CAMetalLayer()
    private let curtainP: MTLRenderPipelineState
    private var link: CADisplayLink?
    private var last = CACurrentMediaTime()
    private var studio: Studio { .shared }

    /// Where the film may be, in this view, from the top left.
    var area = CGRect.zero { didSet { if area != oldValue { settled = false } } }
    /// Where a film grows from: the bar it was asked for in, or the picture that was pressed.
    var cradle = CGRect.zero
    var bright = true

    private var x = Spring(0, 90, 1), y = Spring(0, 90, 1), w = Spring(0, 90, 1), h = Spring(0, 90, 1), a = Spring(0, 90, 1), s = Spring(0, 60, 1)
    private var lean = (Spring(0, 26, 1), Spring(0, 26, 1))
    private var mouse: CGPoint?
    private var settled = false, shown = Studio.Phase.start, curtain = 0.0, curtainAt = 0.0
    /// Nothing is shown and nothing has to be drawn.
    private var empty = false
    private let badge = TagLayer()

    override init(frame: NSRect) {
        curtainP = gear.pipeline("full", "curtain", blend: true)
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        metal.device = gear.device
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = false
        metal.framebufferOnly = true
        metal.colorspace = CSSColor.space
        metal.maximumDrawableCount = 3
        metal.allowsNextDrawableTimeout = true
        layer?.addSublayer(metal)
        layer?.addSublayer(badge)
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    /// The film is only looked at. What can be pressed lies on top of it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with e: NSEvent) { mouse = convert(e.locationInWindow, from: nil) }
    override func mouseExited(with e: NSEvent) { mouse = nil }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let k = window?.backingScaleFactor ?? 2
        metal.frame = bounds; metal.contentsScale = k; badge.contentsScale = k
        let size = CGSize(width: max(1, bounds.width * k), height: max(1, bounds.height * k))
        if metal.drawableSize != size { metal.drawableSize = size; empty = false }
        CATransaction.commit()
    }

    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The largest place for a shape in the area.
    static func fit(_ shape: Double, in area: CGRect) -> CGRect {
        let f = FilmRenderer.size(shape), k = min(area.width / f.width, area.height / f.height)
        return CGRect(x: area.midX - f.width * k / 2, y: area.midY - f.height * k / 2, width: f.width * k, height: f.height * k)
    }

    @objc private func tick(_ link: CADisplayLink) { draw(at: link.targetTimestamp) }

    func draw(at host: CFTimeInterval) {
        let now = CACurrentMediaTime(), d = min(0.05, now - last)
        last = now
        let phase = studio.phase
        if phase != shown { arrive(from: shown, to: phase); shown = phase }
        guard bounds.width > 40, bounds.height > 40, area.width > 40, !(phase == .start && empty) else { return }
        if phase == .work, studio.live?.page == nil { hold() } else if phase != .start { aim() }
        for _ in 0..<2 { x.step(d / 2); y.step(d / 2); w.step(d / 2); h.step(d / 2); a.step(d / 2); s.step(d / 2); lean.0.step(d / 2); lean.1.step(d / 2) }
        if still { x.snap(); y.snap(); w.snap(); h.snap(); s.snap(); lean.0.snap(0); lean.1.snap(0) }
        guard metal.drawableSize.width > 2, let drawable = metal.nextDrawable(), let buffer = gear.queue.makeCommandBuffer() else { return }
        paint(into: drawable.texture, with: buffer, scale: metal.contentsScale, host: host, step: d)
        buffer.present(drawable)
        buffer.commit()
    }

    private func arrive(from: Studio.Phase, to: Studio.Phase) {
        switch to {
        case .start: a.target = 0
        case .work:
            if from == .start {
                let c = cradle.isEmpty ? CGRect(x: bounds.midX - 80, y: bounds.midY - 45, width: 160, height: 90) : cradle
                x.snap(c.minX); y.snap(c.minY); w.snap(c.width); h.snap(c.height); s.snap(0); a.snap(0)
            }
            a.target = 1
        case .film:
            a.target = 1
            // One that is opened again grows out of its picture. Only a new one has its first night.
            if from == .start {
                s.snap(Double(studio.shape.rawValue)); a.snap(cradle.isEmpty || still ? 0 : 1)
                if cradle.isEmpty { settled = false } else { settled = true; x.snap(cradle.minX); y.snap(cradle.minY); w.snap(cradle.width); h.snap(cradle.height) }
            } else if !still { curtain = 1; curtainAt = CACurrentMediaTime() }
        }
    }

    /// Before the first picture there is nothing to frame: the film waits in the bar and grows out of it then.
    private func hold() {
        let c = cradle.isEmpty ? CGRect(x: bounds.midX - 80, y: bounds.maxY - 80, width: 160, height: 60) : cradle
        x.snap(c.minX); y.snap(c.minY); w.snap(c.width); h.snap(c.height); a.snap(0); a.target = 1; settled = true
    }

    private func aim() {
        let shape = studio.phase == .film ? Double(studio.shape.rawValue) : 0
        s.target = shape
        let r = Self.fit(shape, in: area)
        x.target = r.minX; y.target = r.minY; w.target = r.width; h.target = r.height
        if !settled, studio.phase == .film, a.value < 0.05 { x.snap(); y.snap(); w.snap(); h.snap() }
        settled = true
        if let m = mouse, !still { lean.0.target = (m.x / bounds.width - 0.5) * 2.2; lean.1.target = -(m.y / bounds.height - 0.5) * 1.6 } else { lean.0.target = 0; lean.1.target = 0 }
    }

    /// Everything of this view into a picture. Also used to look at the app without a screen.
    func paint(into target: MTLTexture, with buffer: MTLCommandBuffer, scale k: Double, host: CFTimeInterval, step d: Double) {
        if studio.phase == .work, let live = studio.live, live.page == nil { _ = live.picture(shape: 0, rect: CGRect(x: 0, y: 0, width: 16, height: 9)); wipe(target, buffer); badge.isHidden = true; return }
        guard studio.phase != .start else { wipe(target, buffer); badge.isHidden = true; empty = true; return }
        empty = false
        let rect = CGRect(x: x.value * k, y: y.value * k, width: max(8, w.value * k), height: max(8, h.value * k)), shape = clamp(s.value, 0, 2)
        var pic: Picture?
        if studio.phase == .work, let live = studio.live { pic = live.picture(shape: shape, rect: rect) }
        else if studio.phase == .film, let scene = studio.scene {
            let t = studio.filmTime(at: host)
            if abs(FilmClock.shared.time - t) > 1.0 / 40 || (t != FilmClock.shared.time && !studio.playing) { FilmClock.shared.time = t }
            pic = scene.picture(at: t, page: studio.player.page, shape: shape, rect: rect)
        }
        if var pic {
            pic.radius = 14 * k; pic.alpha = clamp(a.value, 0, 1); pic.shadow = pic.alpha * (studio.phase == .work && bright ? 0.42 : 1)
            pic.tilt = CGPoint(x: lean.0.value, y: lean.1.value)
            renderer.draw(pic, into: target, with: buffer)
            label(pic, k)
        } else { wipe(target, buffer); badge.isHidden = true }
        if studio.phase == .film, curtain > 0 {
            let t = CACurrentMediaTime() - curtainAt, open = Motion.ease(clamp((t - 0.25) / 1.5, 0, 1))
            if open >= 1 { curtain = 0 }
            var u = [SIMD4<Float>(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height)), SIMD4<Float>(Float(14 * k), Float(open), Float(t), Float(Motion.smooth(0, 0.22, t) * a.value))]
            over(target, buffer) { e in
                e.setRenderPipelineState(self.curtainP)
                e.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
        }
    }

    private func over(_ target: MTLTexture, _ buffer: MTLCommandBuffer, clear: Bool = false, _ body: (MTLRenderCommandEncoder) -> Void) {
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = target
        p.colorAttachments[0].loadAction = clear ? .clear : .load
        p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        p.colorAttachments[0].storeAction = .store
        guard let e = buffer.makeRenderCommandEncoder(descriptor: p) else { return }
        body(e)
        e.endEncoding()
    }

    private func wipe(_ target: MTLTexture, _ buffer: MTLCommandBuffer) { over(target, buffer, clear: true) { _ in } }

    /// The name of what is worked on, next to it.
    private func label(_ pic: Picture, _ k: Double) {
        guard studio.phase == .work, let live = studio.live, !live.tag.isEmpty, let b = pic.pose.box, pic.pose.ringOn > 0.05 else { badge.isHidden = true; return }
        var cam = pic.pose.cam(pic.shape)
        cam.rx += pic.tilt.y; cam.ry += pic.tilt.x
        let K = pic.rect.width / FilmRenderer.size(pic.shape).width, up = b.y + b.h > pic.pageSize.height * 0.78
        let p = cam.seen(b.midX, up ? b.y - 24 : b.y + b.h + 24), at = CGPoint(x: (pic.rect.midX + p.x * K) / k, y: (pic.rect.midY + p.y * K) / k)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        badge.isHidden = false
        badge.say(live.tag)
        let size = badge.bounds.size
        badge.position = CGPoint(x: clamp(at.x, x.value + size.width / 2 + 8, max(x.value + size.width / 2 + 8, x.value + w.value - size.width / 2 - 8)), y: at.y + (up ? -size.height / 2 : size.height / 2))
        badge.opacity = Float(clamp(pic.pose.ringOn, 0, 1))
        let z = 0.86 + 0.14 * clamp(pic.pose.ringOn, 0, 1)
        badge.setAffineTransform(CGAffineTransform(scaleX: z, y: z))
        CATransaction.commit()
    }

    /// The picture of this moment as a plain image, for looking at the window while the screen is off.
    private lazy var plate: CALayer = { let l = CALayer(); l.contentsGravity = .resize; layer?.insertSublayer(l, above: metal); return l }()
    func freeze() {
        layoutSubtreeIfNeeded()
        let k = 2.0, w = Int(bounds.width * k), h = Int(bounds.height * k)
        guard w > 80, h > 80, let buffer = gear.queue.makeCommandBuffer() else { return }
        if studio.phase != shown { arrive(from: shown, to: studio.phase); shown = studio.phase }
        for _ in 0..<240 { if studio.phase != .start { aim() }; for v in [\StageNSView.x, \.y, \.w, \.h, \.a, \.s] { self[keyPath: v].step(1 / 120) } }
        if curtain > 0 { curtainAt = CACurrentMediaTime() - Drawing.curtain }
        let t = gear.texture(w, h, target: true, readable: true)
        paint(into: t, with: buffer, scale: k, host: CACurrentMediaTime(), step: 0.001)
        buffer.commit(); buffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let c = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        plate.frame = bounds; plate.contents = c?.makeImage()
        CATransaction.commit()
    }
}

private final class TagLayer: CALayer {
    private let words = CATextLayer()
    private var said = ""

    override init() {
        super.init()
        backgroundColor = CGColor(gray: 1, alpha: 1)
        cornerRadius = 12; cornerCurve = .continuous
        shadowOpacity = 0.35; shadowRadius = 12; shadowOffset = CGSize(width: 0, height: 8); shadowColor = CGColor(red: 0.08, green: 0, blue: 0.02, alpha: 1)
        words.fontSize = 14; words.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        words.foregroundColor = CGColor(red: 0.106, green: 0.07, blue: 0.08, alpha: 1)
        addSublayer(words)
        isHidden = true
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    override var contentsScale: CGFloat { didSet { words.contentsScale = contentsScale } }

    func say(_ text: String) {
        guard text != said else { return }
        said = text
        words.string = text
        let size = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold)])
        bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 24, height: 32)
        words.frame = CGRect(x: 12, y: 7, width: ceil(size.width) + 2, height: 18)
        shadowPath = CGPath(roundedRect: bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
    }
}

struct StageLayer: NSViewRepresentable {
    /// `cradle` is nil once a film is on its way: it has grown out of there already.
    var area: CGRect, cradle: CGRect?, bright: Bool

    func makeNSView(context: Context) -> StageNSView { let v = StageNSView(frame: .zero); update(v); return v }
    func updateNSView(_ v: StageNSView, context: Context) { update(v) }
    private func update(_ v: StageNSView) { v.area = area; if let cradle { v.cradle = cradle }; v.bright = bright }
}
