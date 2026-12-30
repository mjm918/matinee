import AppKit
import MatineeCore
import QuartzCore

/// What the window shows while a film is made: the page as it is right now, with the pointer that works on it.
/// The screen moves it on; when nobody looks at the window, the work does.
@MainActor final class Live {
    private(set) var sim: Sim
    var program: LookProgram
    var recorder: Recorder?
    var corner = 14.0
    /// The colour of what is filmed, for looks that have no ground of their own.
    var tint: CSSColor?
    /// Words next to the thing that is worked on.
    var tag = ""
    private var last = CACurrentMediaTime()
    private let textures = PageTextures()
    private(set) var page: MTLTexture?
    private var keep: [CVMetalTexture] = [], count = -1
    /// Pauses the pointer where it is.
    var frozen = false { didSet { last = CACurrentMediaTime() } }

    init(page: CGSize, program: LookProgram) {
        sim = Sim(page: page, film: false)
        self.program = program
        sim.place(CGPoint(x: page.width * 0.63, y: page.height * 0.66))
        sim.ramp(\.shows, to: 1, at: 0.3, for: 0.4)
    }

    func renew(page: CGSize) {
        let old = sim.pose
        sim = Sim(page: page, film: false)
        sim.place(CGPoint(x: min(old.x, page.width - 40), y: min(old.y, page.height - 40)))
        sim.pose.shows = 1
        last = CACurrentMediaTime()
    }

    func advance() {
        let now = CACurrentMediaTime()
        guard !frozen else { last = now; return }
        var left = min(now - last, 20)
        last = now
        while left > 0 { let d = min(left, 0.05); sim.step(d); left -= d }
    }

    func picture(shape: Double, rect: CGRect) -> Picture {
        advance()
        if let (buffer, n) = recorder?.latest, n != count, let (t, k) = textures.texture(buffer) {
            page = t; count = n; keep.append(k)
            if keep.count > 4 { keep.removeFirst() }
        }
        var p = Picture(pose: sim.pose, page: page, program: program, rect: rect)
        if program.step > 0 { var h = sim.pose; h.time = (h.time * program.step).rounded(.down) / program.step; p.hand = h }
        p.tint = tint; p.pageSize = sim.page; p.corner = corner; p.shape = shape
        return p
    }
}
