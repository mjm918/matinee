import CoreGraphics
import Foundation

/// How the page is held in front of the camera.
public struct Cam: Equatable, Sendable {
    /// The point of the page that is held…
    public var x = 0.0, y = 0.0
    /// …where it is held, from the middle of the frame…
    public var px = 0.0, py = 0.0
    /// …how close, and tilted by how many degrees.
    public var z = 1.0, rx = 0.0, ry = 0.0

    public static let depth = 1700.0

    public init(x: Double = 0, y: Double = 0, px: Double = 0, py: Double = 0, z: Double = 1, rx: Double = 0, ry: Double = 0) {
        self.x = x; self.y = y; self.px = px; self.py = py; self.z = z; self.rx = rx; self.ry = ry
    }

    /// Where a point of the page is seen, from the middle of the frame, and how large.
    public func seen(_ a: Double, _ b: Double) -> (x: Double, y: Double, scale: Double) {
        let ax = rx * .pi / 180, ay = ry * .pi / 180, X = (a - x) * z, Y = (b - y) * z
        let x1 = X * cos(ay), z1 = -X * sin(ay), y2 = Y * cos(ax) - z1 * sin(ax), z2 = Y * sin(ax) + z1 * cos(ax)
        let near = Cam.depth / (Cam.depth - z2)
        return ((px + x1) * near, (py + y2) * near, z * near)
    }

    static let parts: [WritableKeyPath<Cam, Double>] = [\.x, \.y, \.px, \.py, \.z, \.rx, \.ry]
    static func between(_ a: Cam, _ b: Cam, _ t: Double) -> Cam {
        var c = a
        for p in parts { c[keyPath: p] = mix(a[keyPath: p], b[keyPath: p], t) }
        return c
    }
}

/// Everything one picture needs to know.
public struct Pose: Sendable {
    // The pointer: where, how high, how far it leans, how far it is pressed, how much of it shows, how large.
    public var x = 600.0, y = 400.0, height = 0.3, lean = 0.0, press = 0.0, shows = 0.0, size = 1.0
    /// How far the ring round the target is closed, 0…1.
    public var ring = 0.0
    /// The wave after a press: where, and how far along. 1: none.
    public var waveX = 0.0, waveY = 0.0, wave = 1.0
    /// Light crossing the glass while it reads. Under 0: none.
    public var scan = -1.0
    // The page: how much of it shows, how blurred, how dark, how flashed.
    public var page = 1.0, blur = 0.0, dark = 0.0, flash = 0.0
    // The lens: middle, size, corner, strength, ring strength, light pool.
    public var lx = 600.0, ly = 400.0, lw = 50.0, lh = 50.0, lr = 25.0, lens = 0.0, ringOn = 0.0, pool = 0.0
    /// One camera for each shape.
    public var cams = [Cam(), Cam(), Cam()]
    /// What the pointer is on, and whether it has landed there.
    public var box: Box?
    public var landed = false
    /// Goes up at every cut. Nothing is blended across a cut.
    public var cut = 0
    public var time = 0.0

    public init() {}

    static let parts: [WritableKeyPath<Pose, Double>] = [\.x, \.y, \.height, \.lean, \.press, \.shows, \.size, \.ring, \.waveX, \.waveY, \.page, \.blur, \.dark, \.flash,
                                                         \.lx, \.ly, \.lw, \.lh, \.lr, \.lens, \.ringOn, \.pool]

    static func between(_ a: Pose, _ b: Pose, _ t: Double) -> Pose {
        guard a.cut == b.cut, t > 0 else { return a }
        var p = a
        for k in parts { p[keyPath: k] = mix(a[keyPath: k], b[keyPath: k], t) }
        for i in 0..<3 { p.cams[i] = Cam.between(a.cams[i], b.cams[i], t) }
        return p
    }

    /// The camera for a shape, or for a moment between two shapes.
    public func cam(_ shape: Double) -> Cam {
        let i = min(1, Int(shape)), f = shape - Double(i)
        var c = Cam.between(cams[i], cams[i + 1], f)
        c.z = exp(mix(log(cams[i].z), log(cams[i + 1].z), f))
        return c
    }
}

/// How close the camera goes, for wide, square and tall. Nil: the whole page.
public struct Zoom: Equatable, Sendable {
    public var close: [Double?]
    public var tilt = 1.0
    public init(_ wide: Double?, _ square: Double?, _ tall: Double?, tilt: Double = 1) { close = [wide, square, tall]; self.tilt = tilt }
    public static let all = Zoom(nil, nil, nil)
}

/// The pointer, the lens, the page and the camera, moving. The live view steps it with the screen; a film steps it 120
/// times a second once, and keeps every step.
public final class Sim {
    public var page: CGSize
    public private(set) var now = 0.0
    public var pose = Pose()

    private enum Hold { case none, bead, held, landed }
    private var hold = Hold.none
    private var lens: [Spring] = [Spring(600, 210, 0.74), Spring(400, 210, 0.74), Spring(50, 190, 0.62), Spring(50, 190, 0.62), Spring(25, 190, 0.8),
                                  Spring(0, 240, 1), Spring(0, 240, 1), Spring(0, 60, 1)]
    private var cams: [[Spring]]
    private var waves = 0

    private struct Act {
        var start: Double, length: Double
        var begin: (Sim) -> (Double) -> Void
        var body: ((Double) -> Void)?
    }
    private var acts: [Act] = []

    static let rest = [1.0, 0.94, 0.72], near = [1.0, 0.94, 1.36], pull = [0.2, 0.5, 0.86]

    /// How much closer the camera has drifted, for a shape from 0 to 2. Where the page fills the width there is less room for it.
    public static func drift(_ whole: Double, shape: Double) -> Double { 1 + (whole - 1) * (shape < 1 ? mix(1, 0.6, shape) : mix(0.6, 0.35, shape - 1)) }

    public init(page: CGSize, film: Bool) {
        self.page = page
        let k = film ? 30.0 : 60.0, z = film ? 1.0 : 0.95
        cams = (0..<3).map { _ in (0..<7).map { Spring($0 == 4 ? 1 : 0, k, z) } }
        pose.x = page.width * 0.63; pose.y = page.height * 0.66
        look(nil, now: true)
    }

    // MARK: Time

    public var isBusy: Bool { !acts.isEmpty }

    /// From `start` for `length` seconds, `begin` says once what to do and then gets 0…1.
    public func add(at start: Double, for length: Double, _ begin: @escaping (Sim) -> (Double) -> Void) {
        acts.append(Act(start: start, length: length, begin: begin))
    }

    public func at(_ start: Double, _ body: @escaping (Sim) -> Void) { add(at: start, for: 0) { sim in body(sim); return { _ in } } }

    public func ramp(_ part: WritableKeyPath<Pose, Double>, to end: Double, at start: Double, for length: Double) {
        add(at: start, for: length) { sim in
            let from = sim.pose[keyPath: part]
            return { [unowned sim] t in sim.pose[keyPath: part] = mix(from, end, Motion.ease(t)) }
        }
    }

    public func step(_ time: Double) {
        var left = min(time, 0.1)
        while left > 1e-9 {
            let part = min(left, 1.0 / 120)
            advance(part)
            left -= part
        }
    }

    private func advance(_ d: Double) {
        now += d
        var i = 0
        while i < acts.count {
            guard acts[i].start <= now + 1e-9 else { i += 1; continue }
            if acts[i].body == nil { acts[i].body = acts[i].begin(self) }
            let t = acts[i].length <= 0 ? 1 : min(1, (now - acts[i].start) / acts[i].length)
            acts[i].body?(t)
            if t >= 1 { acts.remove(at: i) } else { i += 1 }
        }
        switch hold {
        case .held: lens[0].snap(pose.x); lens[1].snap(pose.y)
        case .bead: lens[0].target = pose.x + 9; lens[1].target = pose.y + 13
        default: break
        }
        for n in lens.indices { lens[n].step(d) }
        for n in 0..<3 { for m in 0..<7 { cams[n][m].step(d) } }
        // Glass on the move stretches the way it goes.
        let sx = hold == .bead ? min(46, abs(lens[0].speed) * 0.028) : 0, sy = hold == .bead ? min(46, abs(lens[1].speed) * 0.028) : 0
        pose.lx = lens[0].value; pose.ly = lens[1].value
        pose.lw = max(8, lens[2].value + sx - sy * 0.25); pose.lh = max(8, lens[3].value + sy - sx * 0.25)
        pose.lr = lens[4].value; pose.lens = lens[5].value; pose.ringOn = lens[6].value; pose.pool = lens[7].value
        for n in 0..<3 { pose.cams[n] = Cam(x: cams[n][0].value, y: cams[n][1].value, px: cams[n][2].value, py: cams[n][3].value, z: cams[n][4].value, rx: cams[n][5].value, ry: cams[n][6].value) }
        pose.time = now
    }

    // MARK: Camera

    private func aim(_ i: Int, _ c: Cam, now: Bool) {
        for (n, p) in Cam.parts.enumerated() { if now { cams[i][n].snap(c[keyPath: p]) } else { cams[i][n].target = c[keyPath: p] } }
    }

    /// Nothing is the whole page. A box leans in on it.
    /// A close-up is never closer than the box has room in it: nothing it is about is cut off at the sides.
    public func look(_ box: Box?, _ zoom: Zoom = Zoom(1.24, 1.3, 1.3), now: Bool = false) {
        let cx = page.width / 2, cy = page.height / 2
        for i in 0..<3 {
            guard let box, let close = zoom.close[i] else {
                aim(i, Cam(x: cx, y: cy, z: Sim.rest[i], rx: 1.8 * zoom.tilt), now: now)
                continue
            }
            let r = Sim.near[i], x = box.midX, y = box.midY, px = (x - cx) * r * (1 - Sim.pull[i]), py = (y - cy) * r * (1 - Sim.pull[i])
            let frame = Shape(rawValue: i)!.frame, fits = min((frame.width * 0.9 - 2 * abs(px)) / max(box.w, 1), (frame.height * 0.9 - 2 * abs(py)) / max(box.h, 1))
            let z = min(r * close, fits)
            // Hardly closer than the whole page: then it is the whole page, not one with a side just missing.
            if i > 0, z < Sim.rest[i] * 1.14 { aim(i, Cam(x: cx, y: cy, z: Sim.rest[i], rx: 1.8 * zoom.tilt), now: now); continue }
            aim(i, Cam(x: x, y: y, px: px, py: py, z: max(Sim.rest[i], z),
                       rx: (1.8 - clamp((y - cy) / cy, -1, 1) * 6) * zoom.tilt, ry: clamp((x - cx) / cx, -1, 1) * 7 * zoom.tilt), now: now)
        }
    }

    public func aim(all c: (Shape) -> Cam, now: Bool = false) { for s in Shape.allCases { aim(s.rawValue, c(s), now: now) } }

    // MARK: The pointer. Times are seconds on this clock.

    public func place(_ p: CGPoint) {
        pose.x = p.x; pose.y = p.y; pose.lean = 0; pose.press = 0; pose.wave = 1
        bead()
        lens[0].snap(p.x + 9); lens[1].snap(p.y + 13)
        for n in 2...6 { lens[n].snap() }
    }

    public func bead() {
        hold = .bead; pose.landed = false
        lens[5].target = 1; lens[2].target = 50; lens[3].target = 50; lens[4].target = 25; lens[6].target = 0; lens[7].target = 0
    }

    /// Holds on to a knob while it is dragged.
    public func grip(_ size: Double = 70) {
        hold = .held; pose.landed = false
        lens[5].target = 1; lens[2].target = size; lens[3].target = size; lens[4].target = size / 2
    }

    public func land(_ b: Box, pad: Double = 11) {
        hold = .landed; pose.box = b; pose.landed = true
        lens[5].target = 1; lens[0].target = b.midX; lens[1].target = b.midY
        lens[2].target = b.w + pad * 2; lens[3].target = b.h + pad * 2; lens[4].target = b.radius + pad; lens[7].target = 1
    }

    public func melt() {
        hold = .none
        lens[5].target = 0; lens[2].target *= 0.7; lens[3].target *= 0.7; lens[6].target = 0; lens[7].target = 0
    }

    /// Flies to a thing and flows onto it. Says how long that takes.
    @discardableResult
    public func fly(to box: Box, from: CGPoint? = nil, at start: Double, zoom: Zoom? = nil, pace: Double = 1, tip: CGPoint? = nil, marks: Bool = true) -> Double {
        let end = tip ?? Motion.landing(on: box), begin = from ?? CGPoint(x: pose.x, y: pose.y)
        let length = Motion.travel(from: begin, to: end, target: min(box.w, box.h)) * pace
        add(at: start, for: length) { sim in
            let a = CGPoint(x: sim.pose.x, y: sim.pose.y)
            var gone = false, last = a.x
            sim.bead()
            return { [unowned sim] t in
                let e = Motion.ease(t), p = Motion.way(from: a, to: end, at: e)
                sim.pose.x = p.x; sim.pose.y = p.y
                sim.pose.height = 0.3 + 0.7 * sin(.pi * e)
                sim.pose.lean += (clamp((p.x - last) * 2.8, -18, 18) - sim.pose.lean) * 0.1
                last = p.x
                if t > 0.56, !gone {
                    gone = true
                    sim.pose.ring = 0
                    sim.land(box)
                    if marks { sim.lens[6].target = 1 }
                    if let zoom { sim.look(box, zoom) }
                }
                if t >= 1 { sim.pose.lean = 0; sim.pose.height = 0.3 }
            }
        }
        return length
    }

    /// The ring closes. Then the press can come.
    public func close(at start: Double, for length: Double = 0.56) {
        add(at: start, for: length) { sim in sim.lens[6].target = 1; return { [unowned sim] t in sim.pose.ring = t } }
    }

    /// Down, a wave, and up again. The click itself is `down` seconds after the start.
    public static let down = 0.105
    public func press(_ box: Box, at start: Double, hold: Bool = false, shutter: Bool = false) {
        add(at: start, for: Sim.down) { sim in
            sim.lens[2].target -= 9; sim.lens[3].target -= 7
            return { [unowned sim] t in
                sim.pose.height = 0.3 * (1 - t); sim.pose.press = t
                guard t >= 1 else { return }
                let cx = sim.page.width / 2, cy = sim.page.height / 2
                for i in 0..<3 {
                    sim.cams[i][5].speed += (box.midY - cy) / cy * -30
                    sim.cams[i][6].speed += (box.midX - cx) / cx * 34
                    sim.cams[i][4].speed -= 0.22 * sim.cams[i][4].value
                }
                sim.lens[2].target += 9; sim.lens[3].target += 7; sim.lens[6].target = 0; sim.lens[7].target = 0
                sim.pose.waveX = sim.pose.x; sim.pose.waveY = sim.pose.y
            }
        }
        add(at: start + Sim.down, for: 0.82) { sim in
            sim.waves += 1
            let mine = sim.waves
            return { [unowned sim] t in if sim.waves == mine { sim.pose.wave = t } }
        }
        if shutter {
            ramp(\.dark, to: 1, at: start + Sim.down, for: 0.045)
            ramp(\.dark, to: 0, at: start + Sim.down + 0.07, for: 0.085)
        }
        guard !hold else { return }
        lift(at: start + Sim.down)
    }

    /// Pulls along a way while it is held down.
    public func pull(_ path: [CGPoint], at start: Double, for length: Double) {
        add(at: start, for: length) { sim in
            sim.grip()
            return { [unowned sim] t in let p = Motion.along(path, Motion.ease(t)); sim.pose.x = p.x; sim.pose.y = p.y }
        }
    }

    public func lift(at start: Double) {
        add(at: start, for: 0.22) { sim in { [unowned sim] t in sim.pose.press = 1 - t; sim.pose.height = 0.3 * t } }
    }

    /// The glass lies over something and light crosses it.
    @discardableResult
    public func read(_ box: Box, at start: Double, zoom: Zoom? = nil) -> Double {
        at(start) { sim in sim.land(box, pad: 8); if let zoom { sim.look(box, zoom) } }
        add(at: start + 0.33, for: 0.5) { sim in { [unowned sim] t in sim.pose.scan = t >= 1 ? -1 : t } }
        return 0.95
    }

    public func snip() { pose.cut += 1 }
}
