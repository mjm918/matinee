import AppKit
import MatineeCore
import QuartzCore
import SwiftUI

/// A saved film that plays by itself, without a sound: large at the top of the start page, and small on a card under the pointer.
@MainActor private final class PreviewDesk {
    private(set) var scene: Scene?
    private var reel: Reel?
    let player = ReelPlayer()

    func load(_ film: SavedFilm) async throws {
        player.isMuted = true
        let look = film.looks.first { $0.id == film.look } ?? .glass, program = try LookProgram(look), plan = film.plan, style = Director.Style(shutter: program.shutter)
        // The song sets the beat of the cuts, so it is only left out afterwards.
        var cut = await Task.detached(priority: .userInitiated) { Director.cut(plan, style: style) }.value
        cut.plan.song = nil
        try Task.checkCancellation()
        let made = try await Reel(cut, folder: film.folder)
        try Task.checkCancellation()
        reel = made
        scene = Scene(film: cut, program: program, icon: Lab.load(film.iconFile.path), iconID: film.id, tint: film.tint.flatMap(CSSColor.parse))
        player.load(made, length: cut.time, at: 0, play: false)
    }
}

final class PreviewNSView: NSView {
    private let gear = Gear.shared, renderer = FilmRenderer(), metal = CAMetalLayer(), desk = PreviewDesk()
    private var link: CADisplayLink?, job: Task<Void, Never>?
    private var film: String?, seen = 0.0, ended: Double?, stillDrawn = false
    /// How far the middle of the film stands to the right of the middle of this view. The words stand on the other side.
    var shift = 0.0
    /// Wider than a film, it gets more ground at the sides.
    var broad = false
    var plays = true { didSet { if plays != oldValue { run() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = true
        metal.device = gear.device; metal.pixelFormat = .bgra8Unorm; metal.isOpaque = false; metal.framebufferOnly = true; metal.colorspace = CSSColor.space
        metal.opacity = 0
        layer?.addSublayer(metal)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        NotificationCenter.default.removeObserver(self)
        guard let window else { job?.cancel(); desk.player.unload(); film = nil; return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification] { NotificationCenter.default.addObserver(self, selector: #selector(run), name: n, object: window) }
        run()
    }

    func show(_ saved: SavedFilm) {
        let id = "\(saved.id) \(saved.look) \(saved.plan.short) \(saved.plan.words) \(saved.plan.takes.filter(\.used).map(\.id))"
        guard id != film else { return }
        film = id; metal.opacity = 0; stillDrawn = false; ended = nil; seen = 0
        job?.cancel()
        job = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, (try? await self.desk.load(saved)) != nil, !Task.isCancelled else { return }
            if self.calm { self.desk.player.seek((self.desk.scene?.film.time ?? 0) * 0.36) }
            self.run()
        }
    }

    private var looked: Bool { Drawing.behind || window?.isKeyWindow == true && window?.occlusionState.contains(.visible) == true }
    private var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// It rests while nobody looks: when another window is in front, or this one is covered.
    @objc private func run() {
        let on = plays && !calm && desk.scene != nil && looked
        if on { if !desk.player.playing { desk.player.play() } } else if desk.player.playing { desk.player.pause() }
        stillDrawn = false
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let k = window?.backingScaleFactor ?? 2
        metal.frame = bounds; metal.contentsScale = k
        metal.drawableSize = CGSize(width: max(1, bounds.width * k), height: max(1, bounds.height * k))
        stillDrawn = false
        CATransaction.commit()
    }

    private func picture(_ size: CGSize, _ host: CFTimeInterval) -> Picture? {
        guard let scene = desk.scene else { return nil }
        let t = desk.player.time(at: host), ratio = size.width / size.height
        guard desk.player.page != nil || t > 0 else { return nil }
        guard broad, ratio > 1.7 else {
            let wide = max(size.width, size.height * 16 / 9), high = wide * 9 / 16
            return scene.picture(at: t, page: desk.player.page, shape: 0, rect: CGRect(x: (size.width - wide) / 2, y: (size.height - high) / 2, width: wide, height: high))
        }
        // A little smaller than a film, to the right and down: the words and the top bar have their own room.
        let push = shift * metal.contentsScale, down = 13 * metal.contentsScale, k = size.height * 0.9 / 900
        let rect = CGRect(x: 0, y: 0, width: size.width + push * 2, height: size.height + down * 2)
        var p = scene.picture(at: t, page: desk.player.page, shape: 0, rect: rect)
        p.frame = CGSize(width: rect.width / k, height: rect.height / k)
        return p
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard desk.scene != nil, bounds.width > 20, metal.drawableSize.width > 2 else { return }
        // At the end it stands still for a moment and begins again.
        if plays, !calm, !desk.player.playing, desk.player.length > 0, seen >= desk.player.length - 0.05, looked {
            if let e = ended { if CACurrentMediaTime() - e > 1.6 { ended = nil; seen = 0; desk.player.play() } } else { ended = CACurrentMediaTime() }
        }
        guard desk.player.playing || !stillDrawn else { return }
        guard let pic = picture(metal.drawableSize, link.targetTimestamp), let drawable = metal.nextDrawable(), let buffer = gear.queue.makeCommandBuffer() else { return }
        seen = desk.player.time(at: link.targetTimestamp)
        renderer.draw(pic, into: drawable.texture, with: buffer)
        buffer.present(drawable); buffer.commit()
        if !desk.player.playing, desk.player.page != nil { stillDrawn = true }
        if metal.opacity == 0 { CATransaction.begin(); CATransaction.setAnimationDuration(0.5); metal.opacity = 1; CATransaction.commit() }
    }

    /// This moment as a plain picture, for looking at the window without a screen.
    private lazy var plate: CALayer = { let l = CALayer(); layer?.addSublayer(l); return l }()
    func freeze() {
        let w = Int(bounds.width * 2), h = Int(bounds.height * 2)
        metal.contentsScale = 2
        guard w > 40, h > 40, let pic = picture(CGSize(width: w, height: h), CACurrentMediaTime()), let image = renderer.image(pic, width: w, height: h) else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true); plate.frame = bounds; plate.contents = image; CATransaction.commit()
    }
}

struct PreviewLayer: NSViewRepresentable {
    var film: SavedFilm, plays = true, broad = false, shift = 0.0
    func makeNSView(context: Context) -> PreviewNSView { let v = PreviewNSView(frame: .zero); update(v); return v }
    func updateNSView(_ v: PreviewNSView, context: Context) { update(v) }
    private func update(_ v: PreviewNSView) { v.shift = shift; v.broad = broad; v.plays = plays; v.show(film) }
}
