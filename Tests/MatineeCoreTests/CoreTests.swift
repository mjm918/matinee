import CoreGraphics
import Foundation
import Testing
@testable import MatineeCore

@Suite struct LookTests {
    @Test(arguments: Look.builtIn) func builtInsDraw(_ look: Look) throws { #expect(try LookProgram(look).check() == nil) }

    @Test func everyKindOfPartsDraws() throws {
        for click in Look.Parts.Click.allCases {
            for ring in Look.Parts.Ring.allCases {
                let p = Look.Parts(name: "A\"b", why: "x", pointer: "leaf.fill", click: click, ring: ring, main: "#0a0", second: "gold", ground: "#123", ink: "white", family: "serif", weight: 700, enter: "pop")
                #expect(try LookProgram(.made(of: p, id: "x")).check() == nil)
            }
        }
    }

    @Test func endlessLoopIsStopped() throws {
        let start = Date()
        let p = try LookProgram(Look(id: "x", name: "x", why: [], code: "{ pointer(c, s) { while (true) {} } }"))
        #expect(p.check() != nil)
        #expect(Date().timeIntervalSince(start) < 3)
        #expect(throws: LookError.self) { try LookProgram(Look(id: "x", name: "x", why: [], code: "(() => { while (true) {} })()")) }
    }

    @Test func mistakesAreSaidOutLoud() throws {
        #expect(throws: LookError.self) { try LookProgram(Look(id: "x", name: "x", why: [], code: "{ mark() {} }")) }
        #expect(throws: LookError.self) { try LookProgram(Look(id: "x", name: "x", why: [], code: "{ ground: 'blurple', pointer() {} }")) }
        #expect(try LookProgram(Look(id: "x", name: "x", why: [], code: "{ pointer(c) { c.nothing() } }")).check() != nil)
    }

    @Test func aLookCannotReachOut() throws {
        for word in ["fetch", "XMLHttpRequest", "require", "WebSocket", "document"] {
            #expect(try LookProgram(Look(id: "x", name: "x", why: [], code: "{ pointer(c) { if (typeof \(word) !== 'undefined') throw Error('reached') } }")).check() == nil)
        }
    }

    @Test func colours() {
        #expect(CSSColor.parse("#fff")?.hex == "#ffffff")
        #expect(CSSColor.parse("rgba(255, 0, 0, .5)") == CSSColor(r: 1, g: 0, b: 0, a: 0.5))
        #expect(CSSColor.parse("hsl(120 100% 25%)")?.hex == "#008000")
        #expect(CSSColor.parse("nope") == nil)
        #expect(CSSColor.contrast(CSSColor.parse("#000")!, CSSColor.parse("#fff")!) == 21)
    }
}

@Suite struct FilmTests {
    static func plan(_ takes: [Take]) -> FilmPlan { FilmPlan(name: "Test", line: "test.app", opening: ["Hello", "there."], post: "", takes: takes, width: 1200, height: 750, corner: 12) }
    static let one = Take(id: 1, file: "1.mov", length: 9, name: "First", title: ["One"], steps: [
        Step(kind: .click, box: Box(x: 100, y: 100, w: 120, h: 40), at: 2, done: 4),
        Step(kind: .type, box: Box(x: 400, y: 300, w: 400, h: 50), text: "Tea", at: 5, until: 6, done: 7),
    ], changes: [Change(at: 2.1, box: Box(x: 0, y: 0, w: 500, h: 500), amount: 0.3), Change(at: 3.8, box: Box(x: 0, y: 0, w: 500, h: 500), amount: 0.3), Change(at: 5.4, box: Box(x: 400, y: 300, w: 100, h: 50), amount: 0.01)])
    static let two = Take(id: 2, file: "2.mov", length: 0.4, name: "Second", title: ["Two", "lines"], steps: [Step(kind: .scroll, at: 0.1, until: 0.3, done: 0.4)])

    @Test func cutsFollowEachOtherAndStayInsideTheTakes() {
        for short in [false, true] {
            for words in [false, true] {
                var p = Self.plan([Self.one, Self.two]); p.short = short; p.words = words
                let f = Director.cut(p)
                var t = 0.0
                for c in f.cuts {
                    #expect(abs(c.at - t) < 1e-6)
                    let take = p.takes.first { $0.id == c.take }!
                    #expect(c.from >= -1e-6 && c.from + c.span <= take.length + 1e-6 && c.span > 0)
                    t += c.length
                }
                #expect(abs(t - f.time) < 0.02)
                #expect(f.time > 4 && f.time < 40)
                #expect(f.shots.map(\.name) == ["Opening", "First", "Second", "Ending"])
            }
        }
    }

    @Test func thePictureChangesWhenThePointerPresses() {
        let f = Director.cut(Self.plan([Self.one]))
        // The film moment that shows the take's second 2, the click.
        let cut = f.cuts.first { $0.from <= 2 && $0.from + $0.span >= 2 - 1e-6 && $0.span > 0.02 }!
        let moment = cut.at + (2 - cut.from) / cut.span * cut.length
        #expect(f.pose(at: moment).press > 0.8)
        #expect(f.pose(at: moment - 0.12).press < 0.1)
        #expect(abs(f.pose(at: moment).x - (160 + 26.4)) < 2)
    }

    /// Where a box is in the picture of a shape, without the camera's small tilt.
    private static func seen(_ b: Box, _ s: Shape, _ p: Pose) -> CGRect {
        // As close as the camera drifts in a shot of eight seconds.
        let f = s.frame
        var c = p.cams[s.rawValue]
        c.z *= Sim.drift(1.088, shape: Double(s.rawValue))
        return CGRect(x: f.width / 2 + c.px + (b.x - c.x) * c.z, y: f.height / 2 + c.py + (b.y - c.y) * c.z, width: b.w * c.z, height: b.h * c.z)
    }
    /// The film moment that shows a second of the take.
    private static func moment(_ f: Film, _ s: Double) -> Double {
        let c = f.cuts.first { $0.from <= s && $0.from + $0.span >= s - 1e-6 && $0.span > 0.02 }!
        return c.at + (s - c.from) / c.span * c.length
    }

    @Test(arguments: [Box(x: 760, y: 420, w: 380, h: 260), Box(x: 20, y: 560, w: 700, h: 160), Box(x: 700, y: 30, w: 460, h: 640)])
    func theCameraFollowsWhatHappensWhileWaiting(_ news: Box) {
        let changes = [Change(at: 2.1, box: Box(x: 60, y: 60, w: 200, h: 90), amount: 0.02)] + stride(from: 5.0, to: 8, by: 0.05).map { Change(at: $0, box: news, amount: 0.05) }
        let take = Take(id: 1, file: "1.mov", length: 9, name: "First", title: ["One"], steps: [
            Step(kind: .click, box: Box(x: 100, y: 80, w: 120, h: 40), at: 2, done: 2.4), Step(kind: .watch, at: 3, until: 8.2, done: 8.4),
        ], changes: changes)
        let f = Director.cut(Self.plan([take])), p = f.pose(at: Self.moment(f, 7.8))
        for s in Shape.allCases {
            let r = Self.seen(news, s, p)
            #expect(r.minX > 0 && r.minY > 0 && r.maxX < s.frame.width && r.maxY < s.frame.height, "\(s): \(r)")
        }
    }

    @Test func aTurningWheelDoesNotPullTheCameraIn() {
        let wheel = Box(x: 900, y: 500, w: 48, h: 48)
        let take = Take(id: 1, file: "1.mov", length: 9, name: "First", title: ["One"], steps: [
            Step(kind: .click, box: Box(x: 100, y: 80, w: 120, h: 40), at: 2, done: 2.4), Step(kind: .watch, at: 3, until: 8.2, done: 8.4),
        ], changes: stride(from: 3.5, to: 8, by: 0.05).map { Change(at: $0, box: wheel, amount: 0.0025) })
        let f = Director.cut(Self.plan([take])), p = f.pose(at: Self.moment(f, 7.8))
        #expect(abs(p.cams[0].z - Sim.rest[0]) < 0.05)
    }

    @Test func noShapeCutsOffAWideWindow() {
        let page = Box(x: 0, y: 0, w: 1200, h: 750), sim = Sim(page: CGSize(width: 1200, height: 750), film: true)
        sim.look(nil, now: true); sim.step(0.01)
        for s in Shape.allCases { let r = Self.seen(page, s, sim.pose); #expect(r.minX >= 0 && r.maxX <= s.frame.width, "\(s): \(r)") }
        // A close-up of a thing at the edge, wide and narrow ones.
        for b in [Box(x: 0, y: 40, w: 520, h: 300), Box(x: 640, y: 200, w: 560, h: 500), Box(x: 300, y: 300, w: 900, h: 90), Box(x: 1100, y: 700, w: 90, h: 40)] {
            sim.look(b, Zoom(1.5, 1.5, 1.3), now: true); sim.step(0.01)
            for s in Shape.allCases { let r = Self.seen(b, s, sim.pose); #expect(r.minX >= 0 && r.maxX <= s.frame.width && r.minY >= 0 && r.maxY <= s.frame.height, "\(s) \(b): \(r)") }
        }
    }

    @Test func waitingIsLeftOut() {
        let parts = Director.squeeze([0.1, 0.2, 4.0, 4.1], from: 0, to: 6, busyUntil: 0, room: 2.6)
        #expect(parts.reduce(0) { $0 + $1.length } < 0.8)
        let long = Director.squeeze(stride(from: 0, to: 9, by: 0.05).map { $0 }, from: 0, to: 9, busyUntil: 0, room: 2.6)
        #expect(long.reduce(0) { $0 + $1.length } < 2.8)
    }

    @Test func aShorterFilmIsShorter() {
        var p = Self.plan([Self.one, Self.two])
        let full = Director.cut(p).time
        p.short = true
        #expect(Director.cut(p).time < full - 2)
    }
}
