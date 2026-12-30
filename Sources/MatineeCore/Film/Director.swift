import CoreGraphics
import Foundation

/// Cuts the takes into a film: where the camera looks, what is left out, and what falls on the beat.
public final class Director {
    public struct Style: Sendable {
        /// The screen blinks at a click, as a camera's shutter does.
        public var shutter = false
        public init(shutter: Bool = false) { self.shutter = shutter }
    }

    private let plan: FilmPlan, style: Style, sim: Sim
    private var t = 0.0
    private var cuts: [Cut] = [], marks: [Mark] = [], shots: [(name: String, at: Double, end: Double, take: Int?)] = []
    private var take = 0, src = 0.0, snips = 0
    /// The page of the take that is shown.
    private var page: CGSize
    /// Where the pointer will be by then.
    private var hand: CGPoint
    /// What the camera looks at closely by then. Nil: the whole page.
    private var close: Box?

    private init(_ plan: FilmPlan, _ style: Style) {
        self.plan = plan; self.style = style
        page = plan.takes.first { $0.used && !$0.steps.isEmpty }?.size ?? plan.page
        sim = Sim(page: page, film: true)
        hand = CGPoint(x: page.width * 0.64, y: page.height * 0.7)
    }

    public static func cut(_ plan: FilmPlan, style: Style = Style()) -> Film {
        let d = Director(plan, style)
        d.run()
        let count = Int((d.t * Film.rate).rounded())
        var poses: [Pose] = []
        poses.reserveCapacity(count + 1)
        for _ in 0...count { d.sim.step(1 / Film.rate); poses.append(d.sim.pose) }
        for i in d.shots.indices { d.shots[i].end = i + 1 < d.shots.count ? d.shots[i + 1].at : d.t }
        return Film(poses: poses, cuts: d.cuts, marks: d.marks, shots: d.shots, plan: plan)
    }

    // MARK: Time

    private var beat: Double { plan.beat }
    /// So many beats of a usual song. A faster one gets more of them: words need the same time to be read.
    private func beats(_ n: Double) -> Double { n <= 0 ? 0 : max(1, (n * Film.beat / beat + 0.15).rounded()) * beat }
    /// On to the next beat, and `more` beats further.
    private func toBeat(_ more: Double = 0) -> Double { ((t + 0.02) / beat).rounded(.up) * beat + beats(more) }

    private var takeLength: Double { plan.takes.first { $0.id == take }?.length ?? 0 }

    /// Film from now on for `length` seconds, from the take's `from` on.
    private func roll(_ from: Double, span: Double, length: Double) {
        guard length > 0.0005 else { return }
        cuts.append(Cut(take: take, from: from, span: span, at: t, length: length))
        t += length
        src = from + span
    }

    /// The take runs on for as long as it has pictures, then stands still.
    private func rest(until end: Double, live: Bool = true) {
        let want = end - t
        guard want > 0 else { return }
        let left = live ? max(0, takeLength - 0.05 - src) : 0
        let run = min(want, left)
        if run > 0.05 { roll(src, span: run, length: run) }
        if end - t > 0.0005 {
            let still = min(max(0, src), max(0, takeLength - 0.05))
            roll(still, span: 1.0 / 60, length: end - t)
            src = still
        }
    }

    private func snip() { snips += 1; sim.at(t) { $0.snip() } }
    private func shot(_ name: String, take: Int?) { shots.append((name, t, t, take)) }
    private func words(_ lines: [String], _ kind: Mark.Kind = .words, at: Double, until: Double) {
        let lines = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !lines.isEmpty, plan.words || kind == .end else { return }
        marks.append(Mark(kind: kind, lines: lines, at: at, end: until, cut: snips))
    }

    // MARK: The film

    private func run() {
        let used = plan.takes.filter { $0.used && !$0.steps.isEmpty }
        guard let first = used.first else { return }
        take = first.id
        open(first)
        for (i, one) in used.enumerated() { scene(one, first: i == 0) }
        finish()
    }

    /// Words first. Then the page rises from below and lies down flat in front of you.
    private func open(_ one: Take) {
        let long = plan.words && !plan.opening.isEmpty ? (plan.short ? 3.0 : 4.0) : 0
        shot("Opening", take: nil)
        src = 0
        let page = page, rise = beats(long)
        sim.at(0) { sim in
            sim.pose.page = 0; sim.pose.shows = 0
            sim.aim(all: { Cam(x: page.width / 2, y: page.height * 0.2, px: 0, py: $0 == .tall ? 760 : 560, z: Sim.rest[$0.rawValue] * 0.8, rx: 52) }, now: true)
        }
        words(plan.opening, at: 0.1, until: rise - 0.2)
        rest(until: rise, live: false)
        sim.at(rise) { $0.look(nil) }
        sim.ramp(\.page, to: 1, at: rise, for: 0.3)
        rest(until: rise + beats(plan.short ? 1 : 2), live: false)
    }

    private func scene(_ one: Take, first: Bool) {
        take = one.id
        let size = one.size ?? plan.page
        if size != page { page = size; hand = CGPoint(x: size.width * 0.64, y: size.height * 0.7) }
        if !first {
            snip()
            sim.at(t) { sim in sim.page = size; sim.look(nil, now: true); sim.pose.wave = 1; sim.pose.press = 0; sim.melt() }
        }
        shot(one.name, take: one.id)
        src = 0
        close = nil
        if !first, plan.words, !one.title.isEmpty {
            let end = t + beats(plan.short ? 3 : 4)
            sim.at(t) { $0.pose.blur = 1; $0.pose.dark = 0.16; $0.pose.shows = 0 }
            words(one.title, at: t + 0.06, until: end - 0.42)
            sim.ramp(\.blur, to: 0, at: end - 0.4, for: 0.45)
            sim.ramp(\.dark, to: 0, at: end - 0.4, for: 0.45)
            rest(until: end, live: false)
        }
        let from = hand
        if one.steps.contains(where: { $0.kind != .scroll && $0.kind != .keys && $0.kind != .watch }) {
            sim.at(t) { $0.place(from) }
            sim.ramp(\.shows, to: 1, at: t, for: 0.25)
        } else { sim.ramp(\.shows, to: 0, at: t, for: 0.2) }
        for (i, step) in one.steps.enumerated() { play(step, in: one, last: i == one.steps.count - 1) }
        // Time to see what came out of it.
        rest(until: t + (plan.short ? 0.45 : 0.85))
        rest(until: toBeat())
    }

    private func play(_ step: Step, in one: Take, last: Bool) {
        switch step.kind {
        case .click, .type, .hover, .drag:
            guard let box = step.box else { return }
            let way = step.path ?? [], tip = way.first ?? Motion.landing(on: box), lead = 0.14
            // A drag is shown with all the room it takes.
            let room = way.isEmpty ? box : way.reduce(box) { $0.joined(Box(x: $1.x - 40, y: $1.y - 40, w: 80, h: 80)) }.inside(page)
            let small = way.isEmpty ? clamp(1.95 - box.w / 620, 1.16, 1.58) : clamp(min(1000 / max(room.w, 1), 620 / max(room.h, 1)), 1, 1.4)
            let zoom = Zoom(small, small * 1.04, small * 0.86)
            let fly = Motion.travel(from: hand, to: tip, target: min(box.w, box.h))
            let ring = step.kind == .hover ? 0 : 0.5
            let least = lead + fly + ring + (step.kind == .hover ? 0 : Sim.down)
            // With music, a press falls on the beat or between two of them.
            let half = beat / 2, pause = plan.song != nil && step.kind != .hover ? lead + ((t + least) / half).rounded(.up) * half - (t + least) : lead
            let before = least + pause - lead
            sim.fly(to: box, from: hand, at: t + pause, zoom: zoom, tip: tip, marks: step.kind != .hover)
            if step.kind != .hover {
                sim.close(at: t + pause + fly, for: ring)
                sim.press(box, at: t + pause + fly + ring, hold: step.kind == .drag, shutter: style.shutter && step.kind == .click)
            }
            // The take is led up to the very moment of the press.
            let have = max(0, step.at - src)
            if have > before { src = step.at - before }
            if step.at - src > 0.03 { roll(src, span: step.at - src, length: before) } else { src = max(0, step.at - 1.0 / 60); roll(src, span: 1.0 / 60, length: before) }
            hand = way.last ?? tip
            close = way.isEmpty ? box : room
            if !way.isEmpty { sim.pull(way, at: t, for: max(0.05, step.until - step.at)); sim.lift(at: t + max(0.05, step.until - step.at)); sim.at(t + 0.1) { $0.look(room, zoom) } }
        case .keys:
            let lead = 0.55
            sim.ramp(\.shows, to: 0, at: t, for: 0.2)
            words(step.text.split(separator: " ").map(String.init), .keys, at: t + 0.05, until: t + 1.5)
            if step.at - src > lead { src = step.at - lead }
            roll(src, span: max(1.0 / 60, step.at - src), length: lead)
        case .scroll:
            sim.at(t) { $0.look(nil, Zoom.all); $0.melt() }
            close = nil
            sim.ramp(\.shows, to: 0, at: t, for: 0.2)
            src = max(src, step.at - 0.05)
        case .watch: src = max(src, step.at)
        }
        let parts = Director.squeeze(one.changes.map(\.at), from: src, to: max(step.done, step.until), busyUntil: step.until, room: plan.short ? 1.8 : 2.6)
        if step.kind == .click || step.kind == .type { follow(step, in: one) } else if step.kind == .watch || step.kind == .keys { chase(one, parts) }
        for part in parts { roll(part.from, span: part.span, length: part.length) }
        if !last { rest(until: t + (step.kind == .type ? 0.2 : 0.45)) }
    }

    /// The camera goes to what the step changed.
    private func follow(_ step: Step, in one: Take) {
        let page = page, seen = one.changes.filter { $0.at >= step.at - 0.02 && $0.at <= step.done + 0.05 && $0.amount > 0.0004 }
        guard var spot = seen.first?.box else { return }
        for c in seen.dropFirst() { spot = spot.joined(c.box) }
        spot = spot.inside(page)
        if step.kind == .type, let box = step.box, spot.area < page.width * page.height * 0.2 { spot = spot.joined(box) }
        go(to: spot, at: t + (step.kind == .type ? max(0.2, step.until - step.at - 0.1) : 0.22))
    }

    /// Follows what moves on the page by itself, from one place to the next. Each place gets a moment to be seen.
    private func chase(_ one: Take, _ parts: [(from: Double, span: Double, length: Double)]) {
        var at = t, spots: [(at: Double, box: Box)] = []
        for part in parts {
            for c in one.changes where c.amount > 0.0018 && c.at >= part.from && c.at <= part.from + part.span {
                let when = at + (c.at - part.from) / max(part.span, 0.001) * part.length
                if let last = spots.last, when - last.at < 1.3 { spots[spots.count - 1].box = last.box.joined(c.box) } else { spots.append((when, c.box)) }
            }
            at += part.length
        }
        for s in spots {
            let box = s.box.inside(page)
            // It is in the picture already, and not lost in it.
            if let close, close.joined(box).area < close.area * 1.15, box.area > close.area * 0.12 { continue }
            // Something tiny, like a turning wheel, is not worth going to. It only has to be in the picture.
            if box.area < page.width * page.height * 0.01 {
                if let close, close.joined(box).area > close.area * 1.01 { self.close = nil; sim.at(max(t, s.at - 0.12)) { $0.look(nil) } }
                continue
            }
            go(to: box, at: max(t, s.at - 0.12))
        }
    }

    /// Turns the camera to a part of the page, or to all of it when the part is nearly everything.
    private func go(to spot: Box, at: Double) {
        if spot.area > page.width * page.height * 0.42 || spot.w > page.width * 0.82 {
            close = nil
            sim.at(at) { $0.look(nil) }
        } else {
            let close = clamp(min(1020 / max(spot.w, 1), 620 / max(spot.h, 1)), 1.06, 1.5)
            let tall = clamp(620 / max(spot.w, 1), 0.72, 1.3)
            self.close = spot
            sim.at(at) { $0.look(spot, Zoom(close, clamp(1000 / max(spot.w, 1), 1, 1.5), tall)) }
        }
    }

    /// What to show of a stretch of a take: waiting where nothing moves is left out, and a long wait runs faster.
    /// Nobody can see such a cut, for the pictures on both sides are the same.
    public static func squeeze(_ changes: [Double], from: Double, to: Double, busyUntil: Double, room: Double) -> [(from: Double, span: Double, length: Double)] {
        guard to - from > 0.01 else { return [] }
        var busy: [(Double, Double)] = busyUntil > from ? [(from, min(to, busyUntil + 0.1))] : [(from, min(to, from + 0.08))]
        for c in changes.sorted() where c > from - 0.02 && c < to {
            let a = max(from, c - 0.04), b = min(to, c + 0.12)
            if a - busy[busy.count - 1].1 < 0.22 { busy[busy.count - 1].1 = max(busy[busy.count - 1].1, b) } else { busy.append((a, b)) }
        }
        let working = max(0, busyUntil - from), rest = busy.reduce(0) { $0 + $1.1 - $1.0 } - working
        let rate = clamp(rest / max(0.6, room), 1, 4)
        return busy.map { part in
            let span = part.1 - part.0, own = max(0, min(part.1, busyUntil) - part.0)
            return (part.0, span, own + (span - own) / rate)
        }
    }

    /// The page falls back and the name stands alone.
    private func finish() {
        shot("Ending", take: nil)
        let at = t
        sim.at(at) { sim in
            sim.melt()
            sim.aim(all: { Cam(x: sim.page.width / 2, y: sim.page.height / 2, z: Sim.rest[$0.rawValue] * 0.66, rx: 1.8) })
        }
        sim.ramp(\.shows, to: 0, at: at, for: 0.2)
        sim.ramp(\.blur, to: 0.8, at: at, for: 0.42)
        sim.ramp(\.page, to: 0, at: at + 0.04, for: 0.6)
        let end = at + beats(plan.short ? 4 : 6)
        words([plan.name, plan.line], .end, at: at + 0.4, until: end + 60)
        rest(until: end, live: false)
    }
}
