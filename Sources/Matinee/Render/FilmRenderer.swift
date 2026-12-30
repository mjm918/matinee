import AppKit
import CoreVideo
import MatineeCore
import Metal

/// What every drawing on the graphics chip shares.
final class Gear: @unchecked Sendable {
    static let shared = Gear()
    let device: MTLDevice
    let library: MTLLibrary
    let queue: MTLCommandQueue

    private init() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { fatalError("This Mac has no graphics chip Matinee can use.") }
        self.device = device; self.queue = queue
        do { library = try device.makeLibrary(source: Shaders.source, options: nil) } catch { fatalError("The drawing programs do not build: \(error)") }
    }

    func pipeline(_ vertex: String, _ fragment: String, blend: Bool, format: MTLPixelFormat = .bgra8Unorm) -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: vertex); d.fragmentFunction = library.makeFunction(name: fragment)
        let c = d.colorAttachments[0]!
        c.pixelFormat = format
        if blend { c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha }
        do { return try device.makeRenderPipelineState(descriptor: d) } catch { fatalError("\(vertex)+\(fragment): \(error)") }
    }

    func texture(_ w: Int, _ h: Int, mip: Bool = false, target: Bool = false, readable: Bool = false) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: max(1, w), height: max(1, h), mipmapped: mip)
        d.usage = target ? [.renderTarget, .shaderRead] : .shaderRead
        d.storageMode = target && !readable ? .private : .shared
        return device.makeTexture(descriptor: d)!
    }
}

/// One picture to draw.
struct Picture {
    var pose: Pose
    /// The same a hundredth of a second earlier, for the blur of moving.
    var before: Pose?
    /// Where the pointer is drawn, for looks that move in steps.
    var hand: Pose?
    var page: MTLTexture?
    var pageSize = CGSize(width: 1200, height: 750)
    var corner = 12.0
    var program: LookProgram
    var marks: [Mark] = []
    /// The camera drifts closer over a shot.
    var drift = 1.0
    /// Leaning after the mouse, in degrees.
    var tilt = CGPoint.zero
    /// 0 wide, 1 square, 2 tall, and between.
    var shape = 0.0
    /// The frame in film points, when it is not one of a film's own: a wider one gets more ground at the sides.
    var frame: CGSize?
    var rect: CGRect
    var radius = 0.0, alpha = 1.0, shadow = 0.0
    /// The app's own deep colour, for looks that leave the ground to the page. Nil: the page itself, softly blurred.
    var tint: CSSColor?
    var icon: CGImage?
    var iconID = ""
}

/// Draws pictures of a film: live while it is made, in the player, and into the finished file. Use one from one thread.
final class FilmRenderer {
    private let gear = Gear.shared
    private let glassP, stageP, spriteP: MTLRenderPipelineState
    private let painter = Painter()

    /// Pictures that change with every frame. Three sets, for the chip may still be drawing the last ones.
    private final class Slot {
        var bitmaps: [String: (context: CGContext, texture: MTLTexture)] = [:]
        var page: MTLTexture?
    }
    private let slots = [Slot(), Slot(), Slot()]
    private var turn = 0
    private let free = DispatchSemaphore(value: 3)
    private var texts: [String: Text] = [:]
    private let empty: MTLTexture

    init() {
        glassP = gear.pipeline("full", "glass", blend: false)
        stageP = gear.pipeline("full", "stage", blend: true)
        spriteP = gear.pipeline("spriteV", "spriteF", blend: true)
        empty = gear.texture(1, 1)
        var none: UInt32 = 0
        empty.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &none, bytesPerRow: 4)
    }

    static func size(_ shape: Double) -> CGSize {
        let r = shape < 1 ? mix(16.0 / 9, 1, shape) : mix(1, 9.0 / 16, shape - 1)
        return CGSize(width: 1200 * r.squareRoot(), height: 1200 / r.squareRoot())
    }

    // MARK: One frame

    private func f4(_ a: Double, _ b: Double = 0, _ c: Double = 0, _ d: Double = 0) -> SIMD4<Float> { SIMD4(Float(a), Float(b), Float(c), Float(d)) }

    /// Draws into `target`. `clear`: what is there already goes away first.
    func draw(_ pic: Picture, into target: MTLTexture, with buffer: MTLCommandBuffer, clear: Bool = true) {
        free.wait()
        turn = (turn + 1) % slots.count
        let slot = slots[turn], done = free
        buffer.addCompletedHandler { _ in done.signal() }
        painter.icon = pic.icon

        let o = pic.pose, look = pic.program, hand = pic.hand ?? o, W = Double(target.width), H = Double(target.height)
        let frame = pic.frame ?? Self.size(pic.shape), K = pic.rect.width / frame.width, P = pic.pageSize
        var cam = o.cam(pic.shape)
        cam.z *= Sim.drift(pic.drift, shape: pic.shape); cam.rx += pic.tilt.y; cam.ry += pic.tilt.x

        // The page with its glass.
        let source = pic.page ?? empty, pw = pic.page?.width ?? 2, ph = pic.page?.height ?? 2
        if slot.page?.width != pw || slot.page?.height != ph { slot.page = gear.texture(pw, ph, mip: true, target: true) }
        let page = slot.page!, glass = look.glass ? 1.0 : 0
        var g: [SIMD4<Float>] = [
            f4(P.width, P.height, Double(pw) / P.width, 1), f4(o.lx, o.ly, o.lw / 2, o.lh / 2), f4(o.waveX, o.waveY, look.glass ? o.wave : 1),
            f4(min(o.lr, o.lw / 2, o.lh / 2), clamp(o.lens, 0, 1) * glass * o.shows, 26, 11), f4(o.ring, clamp(o.ringOn, 0, 1) * glass, o.scan),
            f4(o.x, o.y, 330, look.pool ? clamp(o.pool, 0, 1) * o.shows : 0), f4(look.dim ? clamp(o.ringOn, 0, 1) * o.shows : 0),
        ]
        pass(buffer, page, clear: false) { e in
            e.setRenderPipelineState(glassP)
            e.setFragmentBytes(&g, length: MemoryLayout<SIMD4<Float>>.stride * g.count, index: 0)
            e.setFragmentTexture(source, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        if let blit = buffer.makeBlitCommandEncoder() { blit.generateMipmaps(for: page); blit.endEncoding() }

        // The look's own drawing on the ground.
        var art: MTLTexture?
        if look.hasBack {
            art = bitmap("back", slot, frame.width, frame.height, 0.6, middle: false) { c, k in
                self.painter.paint(look.run("back", ["t": hand.time, "w": frame.width, "h": frame.height, "p": min(1, hand.time / 10)]), in: c, scale: k)
            }
        }

        // The frame.
        var from = cam, samples = 1.0
        if let b = pic.before, b.cut == o.cut, look.step == 0 {
            from = b.cam(pic.shape); from.z *= Sim.drift(pic.drift, shape: pic.shape)
            let moved = abs(from.x - cam.x) + abs(from.y - cam.y) + abs(from.px - cam.px) + abs(from.py - cam.py) + abs(from.z - cam.z) * 500
            if moved > 0.9, o.blur < 0.02 { samples = 12 } else { from = cam }
        }
        let rad = Double.pi / 180, own = look.ground.map { CSSColor(r: $0.r, g: $0.g, b: $0.b) } ?? (pic.page == nil ? pic.tint ?? CSSColor(r: 0.09, g: 0.09, b: 0.11) : pic.tint)
        let veil = own ?? CSSColor(r: 0.05, g: 0.05, b: 0.07)
        var s: [SIMD4<Float>] = [
            f4(frame.width, frame.height, P.width, P.height), f4(pic.rect.minX, pic.rect.minY, pic.rect.width, pic.rect.height), f4(pic.radius, pic.alpha, K, pic.corner),
            f4(pic.page == nil ? 0 : o.page, o.blur, o.dark, own == nil ? 0.82 : 1), f4(pic.shadow, o.flash, samples, art == nil ? 0 : 1),
            own.map { f4($0.r, $0.g, $0.b, 1) } ?? f4(0), f4(Double(pw), Double(ph)),
            f4(from.x, from.y, from.px, from.py), f4(from.z, from.rx * rad, from.ry * rad), f4(cam.x, cam.y, cam.px, cam.py), f4(cam.z, cam.rx * rad, cam.ry * rad), f4(veil.r, veil.g, veil.b, o.blur * (own == nil ? 0.5 : 0.8)),
        ]

        // The small drawings are made first: they are uploads, not passes.
        let mid = CGPoint(x: pic.rect.midX, y: pic.rect.midY)
        func see(_ x: Double, _ y: Double) -> (x: Double, y: Double, z: Double) { let p = cam.seen(x, y); return (mid.x + p.x * K, mid.y + p.y * K, p.scale) }
        var sprites: [(MTLTexture, [SIMD4<Float>])] = []
        func put(_ t: MTLTexture, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ alpha: Double, uv: SIMD4<Float> = SIMD4(0, 0, 1, 1), blur: Double = 0, size: CGSize? = nil, turn: Double = 0) {
            sprites.append((t, [f4(W, H, size.map { Double($0.width) } ?? w, size.map { Double($0.height) } ?? h), f4(x, y, w, h), uv, f4(alpha * pic.alpha, blur, turn)]))
        }

        if look.hasMark, o.shows * o.page > 0.02, clamp(o.lens, 0, 1) > 0.02 {
            let follows = look.follows, strong = follows ? clamp(o.lens, 0, 1) : clamp(o.ringOn, 0, 1)
            if strong > 0.01, let b = follows ? (o.box ?? Box(x: o.lx, y: o.ly, w: 0, h: 0)) : o.box {
                let w = follows ? o.lw : b.w, h = follows ? o.lh : b.h, at = follows ? see(o.lx, o.ly) : see(b.midX, b.midY), bw = w + 90, bh = h + 90
                let q = clamp(at.z * K, 0.4, min(3, 2400 / bw))
                let t = bitmap("mark", slot, bw, bh, q, middle: true) { c, k in
                    self.painter.paint(look.run("mark", ["t": hand.time, "w": w, "h": h, "r": b.radius, "p": o.ring, "o": strong * o.shows, "land": o.landed]), in: c, scale: k)
                }
                put(t, at.x, at.y, bw * at.z * K, bh * at.z * K, 1 - o.blur)
            }
        }
        if o.shows * o.page > 0.02 {
            let at = see(hand.x, hand.y), side = 280.0, u = 1.62 * o.size * (1 + 0.12 * pic.shape)
            let t = bitmap("pointer", slot, side, side, clamp(u * K, 0.4, 4), middle: true) { c, k in
                self.painter.paint(look.run("pointer", LookProgram.pointerValues(time: hand.time, press: o.press, lean: hand.lean, height: hand.height, wave: o.wave, size: u, alone: false)), in: c, scale: k)
            }
            put(t, at.x, at.y, side * u * K, side * u * K, o.shows)
        }
        for m in pic.marks where m.cut == o.cut && o.time >= m.at && o.time < m.end + 0.3 {
            say(m, o.time, pic, K, frame, mid) { put($0, $1, $2, $3, $4, $5, uv: $6, blur: $7, size: $8, turn: $9) }
        }

        pass(buffer, target, clear: clear) { e in
            e.setRenderPipelineState(stageP)
            e.setFragmentBytes(&s, length: MemoryLayout<SIMD4<Float>>.stride * s.count, index: 0)
            e.setFragmentTexture(page, index: 0)
            e.setFragmentTexture(art ?? empty, index: 1)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            let x = clamp(pic.rect.minX.rounded(), 0, W - 1), y = clamp(pic.rect.minY.rounded(), 0, H - 1)
            e.setScissorRect(MTLScissorRect(x: Int(x), y: Int(y), width: Int(clamp(pic.rect.width.rounded(), 1, W - x)), height: Int(clamp(pic.rect.height.rounded(), 1, H - y))))
            e.setRenderPipelineState(spriteP)
            for (t, u) in sprites {
                var u = u
                e.setVertexBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
                e.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
                e.setFragmentTexture(t, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }
    }

    private func pass(_ buffer: MTLCommandBuffer, _ target: MTLTexture, clear: Bool, _ body: (MTLRenderCommandEncoder) -> Void) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = target
        d.colorAttachments[0].loadAction = clear ? .clear : .dontCare
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        d.colorAttachments[0].storeAction = .store
        guard let e = buffer.makeRenderCommandEncoder(descriptor: d) else { return }
        body(e)
        e.endEncoding()
    }

    // MARK: Drawings

    private static func context(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    }

    /// A drawing `w` by `h` points at `k` pixels a point. Its y grows down; with `middle` 0,0 is its middle.
    private func bitmap(_ name: String, _ slot: Slot, _ w: Double, _ h: Double, _ k: Double, middle: Bool, _ draw: (CGContext, Double) -> Void) -> MTLTexture {
        // Sizes go in steps, so that a slowly growing drawing does not make a new picture for every frame.
        let pw = Int((max(2, w * k) / 32).rounded(.up)) * 32, ph = Int((max(2, h * k) / 32).rounded(.up)) * 32
        if slot.bitmaps[name]?.context.width != pw || slot.bitmaps[name]?.context.height != ph { slot.bitmaps[name] = (Self.context(pw, ph), gear.texture(pw, ph)) }
        let (c, t) = slot.bitmaps[name]!, sx = Double(pw) / w, sy = Double(ph) / h
        c.saveGState()
        c.clear(CGRect(x: 0, y: 0, width: pw, height: ph))
        c.translateBy(x: 0, y: Double(ph)); c.scaleBy(x: sx, y: -sy)
        if middle { c.translateBy(x: w / 2, y: h / 2) }
        draw(c, sx)
        c.restoreGState()
        t.replace(region: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: c.bytesPerRow)
        return t
    }

    // MARK: Words

    private struct Piece { var source: CGRect, x: Double, y: Double }
    private final class Text { var texture: MTLTexture; var size: CGSize; var pieces: [Piece]; var wide: Double; init(_ t: MTLTexture, _ s: CGSize, _ p: [Piece], _ w: Double) { texture = t; size = s; pieces = p; wide = w } }

    private static func line(_ s: String, _ font: CTFont, _ colour: CGColor, tracking: Double) -> (line: CTLine, width: Double, up: Double, down: Double) {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor(cgColor: colour) ?? .white, .kern: tracking]))
        var up: CGFloat = 0, down: CGFloat = 0
        let w = CTLineGetTypographicBounds(l, &up, &down, nil) - tracking
        return (l, w, up, down)
    }

    private static func draw(_ l: CTLine, at p: CGPoint, in c: CGContext) {
        c.saveGState(); c.textMatrix = CGAffineTransform(scaleX: 1, y: -1); c.textPosition = p; CTLineDraw(l, c); c.restoreGState()
    }

    private func make(_ w: Double, _ h: Double, _ draw: (CGContext, Double) -> Void) -> MTLTexture {
        let k = min(1.5, 8000 / max(w, h)), pw = Int(ceil(w * k)), ph = Int(ceil(h * k)), c = Self.context(pw, ph)
        c.translateBy(x: 0, y: Double(ph)); c.scaleBy(x: Double(pw) / w, y: -Double(ph) / h)
        draw(c, k)
        let t = gear.texture(pw, ph, mip: true)
        t.replace(region: MTLRegionMake2D(0, 0, pw, ph), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: c.bytesPerRow)
        if let b = gear.queue.makeCommandBuffer(), let e = b.makeBlitCommandEncoder() { e.generateMipmaps(for: t); e.endEncoding(); b.commit(); b.waitUntilCompleted() }
        return t
    }

    private func text(_ m: Mark, _ pic: Picture) -> Text {
        let look = pic.program, key = "\(m.kind)|\(look.look.id)|\(look.look.code.hashValue)|\(pic.iconID)|\(m.lines.joined(separator: "\n"))"
        if let t = texts[key] { return t }
        if texts.count > 60 { texts.removeAll() }
        let made: Text = switch m.kind { case .words: words(m.lines, look); case .keys: keys(m.lines); case .end: end(m.lines, look, pic.icon) }
        texts[key] = made
        return made
    }

    private func words(_ lines: [String], _ look: LookProgram) -> Text {
        typealias Row = [(line: CTLine, width: Double, up: Double, down: Double)]
        let l = look.lettering, font = Painter.font(family: l.family, weight: l.weight, size: l.size), ink = painter.colour(l.ink), tracking = l.size * l.tracking
        let pad = 40.0, space = look.hasWord ? 14.0 : l.size * 0.24, extra = look.hasWord ? 44.0 : 0, high = l.size * 1.5, step = l.size * (look.hasWord ? 1.34 : 1.06)
        let texts: [[String]] = lines.map { one in one.split(separator: " ").map { l.capitals ? $0.uppercased() : String($0) } }.filter { !$0.isEmpty }
        let set: [Row] = texts.map { row in row.map { Self.line($0, font, ink, tracking: tracking) } }
        var all = 1.0, count = 0
        for row in set { all = max(all, row.reduce(0.0) { $0 + $1.width + pad * 2 }); count += row.count }
        var pieces: [Piece] = [], wide = 1.0, spots: [(Int, Int, Double, Double)] = []
        for (j, row) in set.enumerated() {
            let full: Double = row.reduce(0.0) { $0 + $1.width } + (space + extra) * Double(row.count - 1), top = Double(j) * high, y = (Double(j) - Double(set.count - 1) / 2) * step
            wide = max(wide, full + extra)
            var sx = 0.0, x = -full / 2
            for (i, w) in row.enumerated() {
                pieces.append(Piece(source: CGRect(x: sx, y: top, width: w.width + pad * 2, height: high), x: x + w.width / 2, y: y))
                spots.append((j, i, sx + pad, top + high / 2))
                x += w.width + space + extra; sx += w.width + pad * 2
            }
        }
        let t = make(all, max(1, Double(set.count)) * high) { c, k in
            for (n, s) in spots.enumerated() {
                let w = set[s.0][s.1]
                guard look.hasWord else { Self.draw(w.line, at: CGPoint(x: s.2, y: s.3 + (w.up - w.down) / 2), in: c); continue }
                c.saveGState()
                c.clip(to: CGRect(x: s.2 - pad, y: s.3 - high / 2, width: w.width + pad * 2, height: high))
                c.translateBy(x: s.2 + w.width / 2, y: s.3)
                var d = look.run("word", ["t": 0, "text": texts[s.0][s.1], "w": w.width, "h": w.up + w.down, "size": l.size, "i": n, "n": count])
                // The look's own letters, set before its program starts.
                let first = d.words.count
                d.words += ["\(Int(l.weight)) \(l.size)px \(l.family)", l.ink]
                d.ops = [32, Double(first), 33, 1, 34, 1, 40, tracking, 19, Double(first + 1)] + d.ops
                self.painter.paint(d, in: c, scale: k)
                c.restoreGState()
            }
        }
        return Text(t, CGSize(width: all, height: Double(set.count) * high), pieces, wide)
    }

    private func keys(_ lines: [String]) -> Text {
        let side = 170.0, w = Double(lines.count) * 210
        let t = make(w, 220) { c, _ in
            for (i, s) in lines.enumerated() {
                let x = Double(i) * 210 + 20
                func cap(_ y: Double, _ colour: CGColor) { c.setFillColor(colour); c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: side, height: side), cornerWidth: 40, cornerHeight: 40, transform: nil)); c.fillPath() }
                cap(34, CGColor(gray: 0, alpha: 0.4)); cap(26, CGColor(gray: 0.78, alpha: 1)); cap(18, CGColor(gray: 0.985, alpha: 1))
                let l = Self.line(s, Painter.font(family: "system", weight: 500, size: s.count > 2 ? 44 : 84), CGColor(gray: 0.1, alpha: 1), tracking: 0)
                Self.draw(l.line, at: CGPoint(x: x + side / 2 - l.width / 2, y: 104 + (l.up - l.down) / 2), in: c)
            }
        }
        return Text(t, CGSize(width: w, height: 220), lines.indices.map { Piece(source: CGRect(x: Double($0) * 210, y: 0, width: 210, height: 220), x: (Double($0) - Double(lines.count - 1) / 2) * 200, y: 0) }, Double(lines.count) * 200)
    }

    private func end(_ lines: [String], _ look: LookProgram, _ icon: CGImage?) -> Text {
        let ink = painter.colour(look.lettering.ink), family = look.lettering.family, name = Self.line(lines.first ?? "", Painter.font(family: family, weight: 650, size: 104), ink, tracking: -3)
        let under = lines.count > 1 ? Self.line(lines[1], Painter.font(family: "system", weight: 500, size: 40), ink, tracking: 0) : nil
        let w = max(name.width, under?.width ?? 0, 300) + 80
        let t = make(w, 620) { c, k in
            if let icon {
                c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 34 * k, color: CGColor(gray: 0, alpha: 0.35))
                c.picture(icon, middle: CGPoint(x: w / 2, y: 160), size: CGSize(width: 280, height: 280)); c.restoreGState()
            }
            Self.draw(name.line, at: CGPoint(x: w / 2 - name.width / 2, y: 436), in: c)
            if let under { c.setAlpha(0.88); Self.draw(under.line, at: CGPoint(x: w / 2 - under.width / 2, y: 540), in: c) }
        }
        let has = icon != nil, up = has ? 0.0 : -130
        var pieces = [Piece(source: CGRect(x: 0, y: 0, width: w, height: 330), x: 0, y: -155), Piece(source: CGRect(x: 0, y: 330, width: w, height: 150), x: 0, y: 95 + up), Piece(source: CGRect(x: 0, y: 480, width: w, height: 100), x: 0, y: 215 + up)]
        if !has { pieces.removeFirst() }
        return Text(t, CGSize(width: w, height: 620), pieces, w)
    }

    private func noise(_ n: Double) -> Double { let x = sin(n * 127.1 + 11.7) * 43758.5453; return x - x.rounded(.down) }

    private func say(_ m: Mark, _ t: Double, _ pic: Picture, _ K: Double, _ frame: CGSize, _ mid: CGPoint, _ put: (MTLTexture, Double, Double, Double, Double, Double, SIMD4<Float>, Double, CGSize?, Double) -> Void) {
        let w = text(m, pic), enter = pic.program.lettering.enter, z = min(m.kind == .end ? 1 : m.kind == .keys ? 0.8 : 1.12, frame.width * 0.84 / w.wide), count = Double(w.pieces.count)
        let out = m.kind == .end ? 0 : Motion.smooth(m.end - 0.02, m.end + 0.26, t), cy = mid.y + (m.kind == .keys ? frame.height * 0.27 : 0) * K
        for (i, q) in w.pieces.enumerated() {
            let n = Double(i), d = t - m.at - n * (m.kind == .keys ? 0.05 : min(0.085, 0.7 / max(1, count)))
            guard d > 0 else { continue }
            var a = 1.0, y = 0.0, b = 0.0, s = 1.0, r = 0.0
            switch (m.kind, enter) {
            case (.keys, _):
                let e = 1 - exp(-d * 11), down = Motion.smooth(0.42, 0.5, t - m.at) - Motion.smooth(0.62, 0.8, t - m.at)
                a = min(1, e * 1.4) * (1 - out); y = (1 - e) * 60 + down * 12; s = 1 - down * 0.05
            case (.end, _):
                let first = i == 0 && w.pieces.count == 3, e = 1 - exp(-d * 6.5) * cos(d * 9)
                a = Motion.smooth(0, 0.3, d); s = first ? 0.6 + 0.4 * e : 1; y = first ? 0 : (1 - Motion.smooth(0, 0.6, d)) * 34; b = first ? 0 : (1 - a) * 14
            case (_, .glow): let e = Motion.smooth(0, 0.75, d); a = e * (1 - out); b = (1 - e) * 26 + out * 20; s = 1.05 - 0.05 * e
            case (_, .type): a = out > 0.1 ? 0 : 1
            case (_, .paper): let f = Int(d * 12); s = f == 0 ? 1.22 : f == 1 ? 1.06 : f == 2 ? 0.98 : 1; r = (noise(n + 3 + (t * 4).rounded(.down) * 0.13) - 0.5) * 0.06; a = out > 0.4 ? 0 : 1; y = out > 0 ? -20 : 0
            case (_, .pop): let e = 1 - exp(-d * 9) * cos(d * 13); a = min(1, d * 12) * (1 - out); s = max(0.01, 0.4 + 0.6 * e) * (1 - out * 0.3)
            default: let e = 1 - exp(-d * 7); a = Motion.smooth(0, 0.4, d) * (1 - out); y = (1 - e) * 46 - out * 26; b = (1 - e) * 18 + out * 12
            }
            guard a > 0.002 else { continue }
            let uv = SIMD4<Float>(Float(q.source.minX / w.size.width), Float(q.source.minY / w.size.height), Float(q.source.maxX / w.size.width), Float(q.source.maxY / w.size.height))
            put(w.texture, mid.x + q.x * z * K, cy + (q.y + y) * z * K, q.source.width * z * K * s, q.source.height * z * K * s, a, uv, b < 0.3 ? 0 : b, w.size, r)
        }
    }

    // MARK: Pictures for the screen and for files

    /// Draws one picture and waits for it.
    func image(_ pic: Picture, width: Int, height: Int) -> CGImage? {
        let t = gear.texture(width, height, target: true, readable: true)
        guard let b = gear.queue.makeCommandBuffer() else { return nil }
        draw(pic, into: t, with: b)
        b.commit(); b.waitUntilCompleted()
        return t.image
    }

    /// The pointer of a look by itself, for the button that picks the look and for the agent to judge its own drawing.
    static func swatch(_ program: LookProgram, side: Int, icon: CGImage?, press: Double = 0, wave: Double = 1, time: Double = 0, zoom: Double = 1, alone: Bool = true, offset: CGPoint = .zero, ground: CGColor? = nil) -> CGImage? {
        let c = context(side, side), painter = Painter(), k = Double(side) / 280 * zoom
        painter.icon = icon
        if let ground { c.setFillColor(ground); c.fill(CGRect(x: 0, y: 0, width: side, height: side)) }
        c.translateBy(x: Double(side) / 2, y: Double(side) / 2); c.scaleBy(x: k, y: -k); c.translateBy(x: offset.x, y: offset.y)
        painter.paint(program.run("pointer", LookProgram.pointerValues(time: time, press: press, lean: 0, height: alone ? 0 : 0.3 * (1 - press), wave: wave, size: 1, alone: alone)), in: c, scale: k)
        return c.makeImage()
    }
}

extension MTLTexture {
    var image: CGImage? {
        let row = width * 4
        var bytes = [UInt8](repeating: 0, count: row * height)
        getBytes(&bytes, bytesPerRow: row, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let data = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CSSColor.space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Turns pictures from the screen recorder and the player into something the chip can draw with, without copying.
final class PageTextures {
    private var cache: CVMetalTextureCache?
    /// `drawn`: the pictures are drawn into, not only read.
    init(drawn: Bool = false) {
        let use = drawn ? [kCVMetalTextureUsage as String: NSNumber(value: (MTLTextureUsage.renderTarget.rawValue | MTLTextureUsage.shaderRead.rawValue))] as CFDictionary : nil
        CVMetalTextureCacheCreate(nil, nil, Gear.shared.device, use, &cache)
    }

    func texture(_ buffer: CVPixelBuffer) -> (texture: MTLTexture, keep: CVMetalTexture)? {
        guard let cache else { return nil }
        var out: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, .bgra8Unorm, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &out)
        guard let out, let t = CVMetalTextureGetTexture(out) else { return nil }
        return (t, out)
    }

    static func texture(_ image: CGImage) -> MTLTexture? {
        let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let c, let data = { c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)); return c.data }() else { return nil }
        let t = Gear.shared.texture(image.width, image.height)
        t.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: data, bytesPerRow: c.bytesPerRow)
        return t
    }
}
