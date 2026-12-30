import CoreGraphics
import Foundation
import JavaScriptCore

/// What the agent designs for one film: the pointer, what a click does, how a target is marked, the words, the ground.
/// It is a small program that draws on a canvas, so it can be anything the agent can think of. It runs on its own: it
/// cannot reach the internet, files or this Mac, and it is stopped when it takes too long.
public struct Look: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// One or two short lines on why it fits.
    public var why: [String]
    public var code: String

    public init(id: String, name: String, why: [String], code: String) { self.id = id; self.name = name; self.why = why; self.code = code }
}

/// How the words of a film look and arrive.
public struct Lettering: Equatable, Sendable {
    public enum Enter: String, CaseIterable, Sendable { case rise, glow, type, paper, pop }
    /// "system", "rounded", "serif", "mono", or the name of a font on this Mac.
    public var family = "system"
    public var weight = 700.0
    public var size = 124.0
    public var tracking = -0.035
    public var capitals = false
    public var ink = "#ffffff"
    public var enter = Enter.rise
}

public struct LookError: LocalizedError, Equatable {
    public var text: String
    public init(_ text: String) { self.text = text }
    public var errorDescription: String? { text }
}

/// A look, ready to draw. Use it from one thread at a time.
public final class LookProgram {
    public let look: Look
    public private(set) var lettering = Lettering()
    /// The film's ground as red, green, blue, 0…1, or nil: the page's own colours, softly blurred.
    public private(set) var ground: (r: Double, g: Double, b: Double)?
    /// The lens of clear glass that flows onto the target.
    public private(set) var glass = false
    /// The rest of the page goes dark round the target.
    public private(set) var dim = false
    /// The pointer throws warm light on the page.
    public private(set) var pool = false
    public private(set) var shutter = false
    /// Pictures a second, for a hand-made feel. 0: smooth.
    public private(set) var step = 0.0
    /// The mark travels with the pointer and closes on the target, instead of waiting there.
    public private(set) var follows = false
    public private(set) var hasMark = false, hasBack = false, hasWord = false, hasPointer = false

    private let context: JSContext
    private let draw: JSValue
    /// What went wrong while it was drawing, once.
    public private(set) var failure: String?

    /// `limit`: seconds one drawing may take.
    public init(_ look: Look, limit: Double = 0.12) throws {
        self.look = look
        guard let context = JSContext() else { throw LookError("The drawing program could not start.") }
        self.context = context
        Self.limit(context, limit * 4)
        var problem: String?
        context.exceptionHandler = { _, e in problem = e.map { "\($0)" + ($0.objectForKeyedSubscript("line").map { " (line \($0))" } ?? "") } }
        context.evaluateScript(Self.prelude)
        if let problem { throw LookError("prelude: \(problem)") }
        var code = look.code.trimmingCharacters(in: .whitespacesAndNewlines)
        while code.hasSuffix(";") { code.removeLast() }
        if code.count > 60_000 { throw LookError("The look is too long: 60,000 characters at most.") }
        context.setObject(code, forKeyedSubscript: "__code" as NSString)
        context.evaluateScript("var LOOK = (0, eval)('(' + __code + '\\n)'); if (!LOOK || typeof LOOK !== 'object') throw Error('A look is one object: ({ … })');")
        if let problem { throw LookError(problem) }
        guard let object = context.objectForKeyedSubscript("LOOK"), let draw = context.objectForKeyedSubscript("__draw") else { throw LookError("A look is one object: ({ … })") }
        self.draw = draw
        func flag(_ key: String) -> Bool { object.objectForKeyedSubscript(key)?.toBool() ?? false }
        func has(_ key: String) -> Bool { context.evaluateScript("typeof LOOK['\(key)'] === 'function'").toBool() }
        func text(_ v: JSValue?) -> String? { v?.isString == true ? v?.toString() : nil }
        func number(_ v: JSValue?) -> Double? { v?.isNumber == true && v!.toDouble().isFinite ? v?.toDouble() : nil }
        glass = flag("glass"); dim = flag("dim"); pool = flag("pool"); shutter = flag("shutter"); follows = flag("follows")
        step = clamp(number(object.objectForKeyedSubscript("step")) ?? 0, 0, 60)
        hasPointer = has("pointer"); hasMark = has("mark"); hasBack = has("back"); hasWord = has("word")
        guard hasPointer else { throw LookError("A look needs a pointer(c, s) function.") }
        if let g = text(object.objectForKeyedSubscript("ground")) {
            guard let c = CSSColor.parse(g) else { throw LookError("ground is not a colour: \(g)") }
            ground = (c.r, c.g, c.b)
        }
        if let f = object.objectForKeyedSubscript("font"), f.isObject {
            lettering.family = text(f.objectForKeyedSubscript("family")) ?? lettering.family
            lettering.weight = clamp(number(f.objectForKeyedSubscript("weight")) ?? lettering.weight, 100, 900)
            lettering.size = clamp(number(f.objectForKeyedSubscript("size")) ?? lettering.size, 48, 200)
            lettering.tracking = clamp(number(f.objectForKeyedSubscript("tracking")) ?? lettering.tracking, -0.08, 0.3)
            lettering.capitals = f.objectForKeyedSubscript("capitals")?.toBool() ?? false
        }
        if let ink = text(object.objectForKeyedSubscript("ink")) {
            guard CSSColor.parse(ink) != nil else { throw LookError("ink is not a colour: \(ink)") }
            lettering.ink = ink
        }
        // Words nobody can read help nobody: a poor pair of colours is put right.
        if let g = ground, !hasWord, let ink = CSSColor.parse(lettering.ink) {
            let back = CSSColor(r: g.r, g: g.g, b: g.b)
            if CSSColor.contrast(ink, back) < 3.2 { lettering.ink = CSSColor.contrast(CSSColor(r: 1, g: 1, b: 1), back) > 3.2 ? "#ffffff" : "#141416" }
        }
        lettering.enter = text(object.objectForKeyedSubscript("enter")).flatMap(Lettering.Enter.init) ?? .rise
        context.exceptionHandler = { [weak self] _, e in if self?.failure == nil { self?.failure = e.map { "\($0)" } ?? "stopped" } }
        Self.limit(context, limit)
    }

    private static func limit(_ context: JSContext, _ seconds: Double) {
        typealias Set = @convention(c) (JSContextGroupRef?, Double, UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Void
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else { return }
        unsafeBitCast(symbol, to: Set.self)(JSContextGetGroup(context.jsGlobalContextRef), seconds, nil, nil)
    }

    /// Runs one of the look's functions and says what it drew.
    public func run(_ part: String, _ values: [String: Any]) -> Drawing {
        guard failure == nil, let answer = draw.call(withArguments: [part, values]), failure == nil, !answer.isUndefined else { return Drawing(ops: [], words: []) }
        let ops = answer.objectForKeyedSubscript("n")?.toInt32() ?? 0
        guard ops > 0, let array = answer.objectForKeyedSubscript("ops"), let ref = context.jsGlobalContextRef,
              JSValueGetTypedArrayType(ref, array.jsValueRef, nil) == kJSTypedArrayTypeFloat64Array, let object = JSValueToObject(ref, array.jsValueRef, nil),
              let pointer = JSObjectGetTypedArrayBytesPtr(ref, object, nil) else { return Drawing(ops: [], words: []) }
        // The look's code can reach these names too, so neither the count nor the numbers are taken on trust.
        let most = min(Int(ops), JSObjectGetTypedArrayLength(ref, object, nil))
        let numbers = UnsafeBufferPointer(start: pointer.assumingMemoryBound(to: Double.self), count: most).map { $0.isFinite ? min(max($0, -1_000_000), 1_000_000) : 0 }
        return Drawing(ops: numbers, words: answer.objectForKeyedSubscript("words")?.toArray() as? [String] ?? [])
    }

    /// Draws every part once, at a few moments, and says what is wrong with it.
    public func check() -> String? {
        for t in [0.0, 0.4, 0.9] {
            _ = run("pointer", LookProgram.pointerValues(time: t, press: t, lean: 0, height: 0.3, wave: t, size: 1, alone: false))
            if hasMark { _ = run("mark", ["t": t, "w": 220.0, "h": 60.0, "r": 14.0, "p": t, "o": 1.0, "land": true]) }
            if hasBack { _ = run("back", ["t": t, "w": 1600.0, "h": 900.0, "p": t]) }
            if hasWord { _ = run("word", ["t": t, "text": "Hello", "w": 320.0, "h": 150.0, "size": 124.0, "i": 0, "n": 2]) }
            if let failure { return failure }
        }
        return nil
    }

    public static func pointerValues(time: Double, press: Double, lean: Double, height: Double, wave: Double, size: Double, alone: Bool) -> [String: Any] {
        ["t": time, "press": press, "lean": lean, "h": height, "wave": wave, "hit": wave < 1 ? 1 - wave : 0, "size": size, "alone": alone]
    }
}

/// What a look drew: numbers for the painter, and the words and names they point at.
public struct Drawing: Equatable, Sendable {
    public var ops: [Double]
    public var words: [String]
    public init(ops: [Double], words: [String]) { self.ops = ops; self.words = words }
    public var isEmpty: Bool { ops.isEmpty }
}

extension LookProgram {
    /// A canvas as every web page has it, that notes down what is drawn. `Painter` does the drawing.
    static let prelude = #"""
    'use strict';
    var OPS = new Float64Array(120000), N = 0, WORDS = [], SEEN = new Map(), GR = 0;
    const word = s => { s = String(s).slice(0, 200); let i = SEEN.get(s); if (i === undefined) { i = WORDS.length; WORDS.push(s); SEEN.set(s, i) } return i };
    const put = (...a) => { if (N + a.length > 119000) throw Error('too much is drawn at once'); for (const v of a) OPS[N++] = Number.isFinite(+v) ? +v : 0 };
    class Gradient { constructor(kind, a) { this.id = GR++; this.kind = kind; this.a = a; this.stops = []; this.sent = 0 } addColorStop(o, c) { this.stops.push([Math.max(0, Math.min(1, +o || 0)), word(c)]); this.sent = 0 } send() { if (this.sent) return this.id; this.sent = 1; put(37, this.id, this.kind, ...this.a, this.stops.length); for (const [o, c] of this.stops) put(o, c); return this.id } }
    class Canvas {
      constructor() { this.s = []; this.st = {} }
      save() { this.s.push({ ...this.st }); put(0) } restore() { if (this.s.length) { this.st = this.s.pop(); put(1) } }
      translate(x, y) { put(2, x, y) } rotate(a) { put(3, a) } scale(x, y = x) { put(4, x, y) } transform(a, b, c, d, e, f) { put(5, a, b, c, d, e, f) }
      setTransform() { } resetTransform() { }
      beginPath() { put(6) } moveTo(x, y) { put(7, x, y) } lineTo(x, y) { put(8, x, y) } quadraticCurveTo(a, b, x, y) { put(9, a, b, x, y) } bezierCurveTo(a, b, c, d, x, y) { put(10, a, b, c, d, x, y) }
      arc(x, y, r, a, b, c) { put(11, x, y, Math.max(0, r), a, b, c ? 1 : 0) } ellipse(x, y, rx, ry, o, a, b, c) { put(12, x, y, Math.max(0, rx), Math.max(0, ry), o, a, b, c ? 1 : 0) }
      rect(x, y, w, h) { put(13, x, y, w, h) } roundRect(x, y, w, h, r = 0) { const q = Array.isArray(r) ? r : [r]; put(14, x, y, w, h, q[0] || 0, q[1] ?? q[0] ?? 0, q[2] ?? q[0] ?? 0, q[3] ?? q[1] ?? q[0] ?? 0) }
      arcTo(a, b, c, d, r) { put(41, a, b, c, d, Math.max(0, r)) } closePath() { put(15) }
      fill(rule) { put(16, rule === 'evenodd' ? 1 : 0) } stroke() { put(17) } clip(rule) { put(18, rule === 'evenodd' ? 1 : 0) }
      fillRect(x, y, w, h) { put(42, x, y, w, h) } strokeRect(x, y, w, h) { put(43, x, y, w, h) } clearRect(x, y, w, h) { put(44, x, y, w, h) }
      set fillStyle(v) { this.st.f = v; v instanceof Gradient ? put(20, v.send()) : put(19, word(v)) } get fillStyle() { return this.st.f ?? '#000' }
      set strokeStyle(v) { this.st.k = v; v instanceof Gradient ? put(22, v.send()) : put(21, word(v)) } get strokeStyle() { return this.st.k ?? '#000' }
      set lineWidth(v) { this.st.w = v; put(23, Math.max(0, v)) } get lineWidth() { return this.st.w ?? 1 }
      set lineCap(v) { put(24, ['butt', 'round', 'square'].indexOf(v)) } set lineJoin(v) { put(25, ['miter', 'round', 'bevel'].indexOf(v)) } set miterLimit(v) { put(26, v) }
      setLineDash(a) { a = Array.from(a).slice(0, 16); put(27, a.length, ...a) } set lineDashOffset(v) { put(28, v) }
      set globalAlpha(v) { this.st.a = v; put(29, Math.max(0, Math.min(1, v))) } get globalAlpha() { return this.st.a ?? 1 }
      sh() { const q = this.st; put(30, word(q.sc ?? 'rgba(0,0,0,0)'), q.sb || 0, q.sx || 0, q.sy || 0) }
      set shadowColor(v) { this.st.sc = v; this.sh() } set shadowBlur(v) { this.st.sb = v; this.sh() } set shadowOffsetX(v) { this.st.sx = v; this.sh() } set shadowOffsetY(v) { this.st.sy = v; this.sh() }
      set globalCompositeOperation(v) { put(31, Math.max(0, ['source-over', 'multiply', 'screen', 'overlay', 'lighter', 'destination-out', 'destination-over', 'source-atop', 'darken', 'lighten', 'color-dodge', 'color-burn', 'soft-light', 'hard-light', 'difference', 'exclusion', 'source-in', 'destination-in', 'xor'].indexOf(v))) }
      set font(v) { this.st.font = v; put(32, word(v)) } get font() { return this.st.font ?? '10px system' } set textAlign(v) { put(33, ['left', 'center', 'right', 'start', 'end'].indexOf(v)) } set textBaseline(v) { put(34, ['alphabetic', 'middle', 'top', 'bottom', 'hanging', 'ideographic'].indexOf(v)) } set letterSpacing(v) { put(40, parseFloat(v) || 0) }
      fillText(s, x, y) { put(35, word(s), x, y) } strokeText(s, x, y) { put(36, word(s), x, y) } measureText(s) { const m = /([\d.]+)px/.exec(this.font); return { width: String(s).length * (m ? +m[1] : 10) * .56 } }
      createLinearGradient(a, b, c, d) { return new Gradient(0, [a, b, 0, c, d, 0]) } createRadialGradient(a, b, r, c, d, q) { return new Gradient(1, [a, b, r, c, d, q]) } createConicGradient(a, x, y) { return new Gradient(2, [x, y, a, 0, 0, 0]) }
      /* two of ours: any SF Symbol in one colour (the fill), and the app's own icon */
      symbol(name, x, y, size, weight = 600) { put(38, word(name), x, y, size, weight) } icon(x, y, size) { put(39, x, y, size) }
    }
    const TAU = Math.PI * 2;
    /* the same number for the same n, always: a film must look the same each time it is played */
    const rnd = n => { const x = Math.sin(n * 127.1 + 11.7) * 43758.5453; return x - Math.floor(x) };
    { let seed = 1; Math.random = () => rnd(seed++) }
    const mix = (a, b, t) => a + (b - a) * t, clamp = (v, a, b) => Math.max(a, Math.min(b, v)), smooth = (a, b, v) => { const t = clamp((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t) };
    /* the outline of a Mac pointer, its tip at 0,0 */
    const arrow = (c, k = 1) => { c.beginPath(); [[0, 0], [0, 25.6], [6, 19.8], [10.2, 29.4], [14.3, 27.7], [10.2, 18.3], [18.3, 18.3]].forEach(([x, y], i) => c[i ? 'lineTo' : 'moveTo'](x * k, y * k)); c.closePath() };
    /* four corners round 0,0: w and h to each side, arms n long */
    const corners = (c, w, h, n, col, lw) => { const r = Math.min(7, n * .5); c.lineCap = 'round'; c.lineJoin = 'round'; for (const [sh, st] of [['rgba(0,0,0,.35)', lw + 2.4], [col, lw]]) { c.strokeStyle = sh; c.lineWidth = st; c.beginPath(); for (const [x, y] of [[-1, -1], [1, -1], [1, 1], [-1, 1]]) { c.moveTo(x * w, y * (h - n)); c.lineTo(x * w, y * (h - r)); c.quadraticCurveTo(x * w, y * h, x * (w - r), y * h); c.lineTo(x * (w - n), y * h) } c.stroke() } };
    var __draw = (part, s) => { N = 0; WORDS = []; SEEN = new Map(); GR = 0; const c = new Canvas(); LOOK[part](c, s); while (c.s.length) c.restore(); return { n: N, ops: OPS, words: WORDS } };
    """#
}
