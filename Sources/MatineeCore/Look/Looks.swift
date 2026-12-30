import Foundation

/// Looks that come with the app. An agent can start from one of these or write its own from nothing.
extension Look {
    public static let sun = Look(id: "sun", name: "Sun", why: ["A small warm light.", "It lights up what it touches."], code: #"""
    {
      pool: true, enter: 'glow', ink: '#ffffff', font: { family: 'system', weight: 650, size: 126, tracking: -.035 },
      pointer(c, s) {
        if (!s.alone) c.translate(7 * (1 - s.press), 13 * (1 - s.press));
        const r = 11 * (1 - s.press * .18), hit = s.hit, g = c.createRadialGradient(0, 0, 0, 0, 0, 74 + hit * 60);
        g.addColorStop(0, 'rgba(255,214,140,.75)'); g.addColorStop(.22, 'rgba(255,176,82,.32)'); g.addColorStop(1, 'rgba(255,150,60,0)');
        c.fillStyle = g; c.beginPath(); c.arc(0, 0, 134, 0, TAU); c.fill();
        c.save(); c.rotate(s.t * .35 + s.lean * .02); c.lineCap = 'round'; c.strokeStyle = '#fff3d6'; c.lineWidth = 2.6;
        for (let i = 0; i < 12; i++) {
          const a = i / 12 * TAU, long = i % 2 ? 4.5 : 8, o = r + 6 + hit * 26 * (1 - hit * .4) - s.press * 2;
          c.globalAlpha = hit ? .3 + hit * .7 : 1; c.beginPath(); c.moveTo(Math.cos(a) * o, Math.sin(a) * o); c.lineTo(Math.cos(a) * (o + long + hit * 22), Math.sin(a) * (o + long + hit * 22)); c.stroke();
        }
        c.restore();
        const b = c.createRadialGradient(-3, -4, 0, 0, 0, r); b.addColorStop(0, '#fffdf4'); b.addColorStop(.7, '#ffe9b8'); b.addColorStop(1, '#ffc766');
        c.fillStyle = b; c.strokeStyle = 'rgba(150,80,0,.35)'; c.lineWidth = 1; c.beginPath(); c.arc(0, 0, r, 0, TAU); c.fill(); c.stroke();
      },
      mark(c, s) {
        const w = s.w / 2 + 9, h = s.h / 2 + 9; c.globalAlpha = s.o; c.lineCap = 'round'; c.setLineDash([s.p * 2 * (w * 2 + h * 2), 9999]);
        for (const [col, lw] of [['rgba(120,60,0,.35)', 5], ['#ffe3ad', 3]]) { c.strokeStyle = col; c.lineWidth = lw; c.beginPath(); c.roundRect(-w, -h, w * 2, h * 2, s.r + 9); c.stroke() }
      }
    }
    """#)

    public static let finder = Look(id: "finder", name: "Viewfinder", why: ["A camera’s focus frame.", "It locks on, and the shutter clicks."], code: #"""
    {
      dim: true, follows: true, shutter: true, enter: 'type', ground: '#101114', ink: '#ffffff', font: { family: 'mono', weight: 500, size: 100, tracking: -.04 },
      pointer(c, s) { if (s.alone) { corners(c, 15, 12, 7, '#fff', 2.4); c.fillStyle = '#fff'; c.beginPath(); c.arc(0, 0, 1.7, 0, TAU); c.fill() } },
      mark(c, s) {
        const lock = s.p > .55, w = s.w / 2, h = s.h / 2, col = lock ? '#ffd60a' : '#fff';
        c.globalAlpha = s.o; corners(c, w, h, Math.min(24, w * .55, h * .55), col, 3);
        if (!s.land) { c.strokeStyle = '#fff'; c.lineWidth = 2; c.beginPath(); c.moveTo(-5, 0); c.lineTo(5, 0); c.moveTo(0, -5); c.lineTo(0, 5); c.stroke() }
        if (lock && s.p < 1) { c.fillStyle = col; c.beginPath(); c.arc(w + 14, -h + 3, 4.5, 0, TAU); c.fill() }
      }
    }
    """#)

    public static let paper = Look(id: "paper", name: "Paper", why: ["Cut out by hand.", "A bit loose, a bit loud."], code: #"""
    {
      step: 12, enter: 'paper', ground: '#fb5c38', ink: '#161616', font: { family: 'system', weight: 800, size: 116, tracking: -.035 },
      pointer(c, s) {
        const f = Math.floor(s.t * 12), k = 1.32 * (1 - s.press * .14);
        if (s.wave < 1) {
          const e = 1 - (1 - s.wave) ** 2.4, q = Math.floor(e * 7) / 7;
          for (let i = 0; i < 11; i++) {
            const a = i / 11 * TAU + rnd(i) * .5, d = 24 + q * (54 + rnd(i + 5) * 46), z = (1 - s.wave) * (9 + rnd(i + 2) * 9) + 1;
            c.save(); c.translate(Math.cos(a) * d, Math.sin(a) * d + q * q * 18); c.rotate(rnd(i + f) * 6); c.fillStyle = ['#ffd60a', '#161616', '#fff', '#2f6bff'][i % 4];
            c.beginPath(); c.moveTo(-z, -z * .4); c.lineTo(z * .8, -z * .6); c.lineTo(z * .6, z * .7); c.lineTo(-z * .5, z * .5); c.fill(); c.restore();
          }
        }
        c.rotate((rnd(f) - .5) * .09 + s.lean * .012 - .06);
        const cut = (dx, dy, col) => { c.save(); c.translate(dx, dy); arrow(c, k * 1.12); c.fillStyle = c.strokeStyle = col; c.lineJoin = 'round'; c.lineWidth = 7; c.stroke(); c.fill(); c.restore() };
        cut(4 + s.h * 7, 6 + s.h * 9, 'rgba(0,0,0,.3)'); cut(0, 0, '#fffaf0');
        c.translate(1.5, 2.5); arrow(c, k); c.fillStyle = '#161616'; c.fill();
      },
      mark(c, s) {
        const w = s.w / 2 + 14, h = s.h / 2 + 13, f = Math.floor(s.t * 8) % 3, n = 90, p = Math.round(s.p * n * 1.09); if (!p) return;
        c.globalAlpha = s.o; c.lineCap = c.lineJoin = 'round';
        for (const [col, lw] of [['rgba(0,0,0,.25)', 12], ['#ffd60a', 9]]) {
          c.strokeStyle = col; c.lineWidth = lw; c.beginPath();
          for (let i = 0; i <= p; i++) { const a = -2.3 + i / n * TAU, X = Math.sign(Math.cos(a)) * Math.abs(Math.cos(a)) ** .588, Y = Math.sign(Math.sin(a)) * Math.abs(Math.sin(a)) ** .588, j = Math.sin(a * 3 + f * 2.1) * 2.2 + i / n * 5; c[i ? 'lineTo' : 'moveTo'](X * (w + j), Y * (h + j)) }
          c.stroke();
        }
      },
      word(c, s) {
        const w = s.w / 2 + 22, h = s.size * .62, col = s.i % 3 === 1 ? '#ffd60a' : '#fffaf0';
        for (const [dx, dy, f] of [[5, 8, 'rgba(0,0,0,.22)'], [0, 0, col]]) { c.fillStyle = f; c.beginPath(); c.moveTo(-w + 4 + dx, -h + dy); c.lineTo(w - 6 + dx, -h * 1.05 + dy); c.lineTo(w - 1 + dx, h * .97 + dy); c.lineTo(-w + dx, h * 1.03 + dy); c.fill() }
        c.fillStyle = '#161616'; c.fillText(s.text, 0, 0);
      }
    }
    """#)

    public static let glass = Look(id: "glass", name: "Glass", why: ["Clear glass that bends the page.", "It flows onto what it presses."], code: #"""
    {
      glass: true, enter: 'rise', ink: '#ffffff', font: { family: 'system', weight: 700, size: 126, tracking: -.035 },
      pointer(c, s) {
        const k = 1.22 * (1 + s.h * .16) * (1 - s.press * .16); c.rotate(s.lean * .0175); c.scale(k, k);
        c.save(); c.shadowColor = `rgba(2,20,40,${.42 - s.h * .16})`; c.shadowBlur = (6 + s.h * 14); c.shadowOffsetX = 1 + s.h * 7; c.shadowOffsetY = 3 + s.h * 11; arrow(c); c.fillStyle = '#1f7dff'; c.fill(); c.restore();
        const g = c.createLinearGradient(2, 0, 13, 28); g.addColorStop(0, '#9bd4ff'); g.addColorStop(.45, '#1f7dff'); g.addColorStop(1, '#4a57e8');
        arrow(c); c.fillStyle = g; c.fill(); c.strokeStyle = '#fff'; c.lineWidth = 1.9; c.lineJoin = 'round'; c.stroke();
        const q = c.createLinearGradient(0, 2, 7, 15); q.addColorStop(0, 'rgba(255,255,255,.75)'); q.addColorStop(1, 'rgba(255,255,255,0)'); c.fillStyle = q;
        c.beginPath(); c.moveTo(1.3, 3); c.lineTo(1.3, 16.5); c.quadraticCurveTo(7, 14.5, 9.6, 10.7); c.fill();
      }
    }
    """#)

    /// The ones to choose from beside the agent's own.
    public static let builtIn = [glass, sun, finder, paper]

    /// How the parts of a simple look can be chosen, for a small model that cannot write drawings itself.
    public struct Parts: Codable, Equatable, Sendable {
        public enum Click: String, Codable, CaseIterable, Sendable { case rings, sparks, confetti, petals, splash }
        public enum Ring: String, Codable, CaseIterable, Sendable { case outline, corners, marker, glow, underline }
        public var name: String, why: String
        /// An SF Symbol, or "icon" for the app's own icon, or "arrow".
        public var pointer: String
        public var click: Click
        public var ring: Ring
        public var main: String, second: String, ground: String, ink: String
        public var family: String, weight: Double, enter: String

        public init(name: String, why: String, pointer: String, click: Click, ring: Ring, main: String, second: String, ground: String, ink: String, family: String, weight: Double, enter: String) {
            self.name = name; self.why = why; self.pointer = pointer; self.click = click; self.ring = ring; self.main = main; self.second = second; self.ground = ground
            self.ink = ink; self.family = family; self.weight = weight; self.enter = enter
        }
    }

    /// A look put together from parts.
    public static func made(of p: Parts, id: String) -> Look {
        func quote(_ s: String) -> String { String(data: (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8), encoding: .utf8) ?? "\"\"" }
        let main = CSSColor.parse(p.main)?.hex ?? "#2f6bff", second = CSSColor.parse(p.second)?.hex ?? "#ffd60a"
        let ground = CSSColor.parse(p.ground)?.hex ?? "#17181c", ink = CSSColor.parse(p.ink)?.hex ?? "#ffffff"
        return Look(id: id, name: p.name, why: [p.why], code: """
        {
          enter: \(quote(p.enter)), ground: '\(ground)', ink: '\(ink)', pool: \(p.ring == .glow), font: { family: \(quote(p.family)), weight: \(Int(p.weight)), size: 120, tracking: -.035 },
          A: '\(main)', B: '\(second)', P: \(quote(p.pointer)), K: '\(p.click.rawValue)', R: '\(p.ring.rawValue)',
        """ + #"""
          pointer(c, s) {
            const A = this.A, B = this.B, e = 1 - (1 - s.wave) ** 2.4, left = 1 - s.wave;
            if (s.wave < 1) {
              if (this.K === 'rings') for (let i = 0; i < 3; i++) { const q = clamp(e * 1.25 - i * .14, 0, 1); c.globalAlpha = left * (1 - i * .25); c.strokeStyle = i % 2 ? B : A; c.lineWidth = 7 * left + 1; c.beginPath(); c.arc(0, 0, 14 + q * 100, 0, TAU); c.stroke() }
              else for (let i = 0; i < 14; i++) {
                const a = i / 14 * TAU + rnd(i) * .4, d = 22 + e * (54 + rnd(i + 5) * 50), z = left * (7 + rnd(i + 2) * 7); c.save(); c.globalAlpha = Math.min(1, left * 1.6); c.translate(Math.cos(a) * d, Math.sin(a) * d + (this.K === 'sparks' ? 0 : e * e * 22)); c.fillStyle = c.strokeStyle = i % 3 ? A : B; c.lineCap = 'round';
                if (this.K === 'sparks') { c.rotate(a); c.lineWidth = 4 * left + .5; c.beginPath(); c.moveTo(0, 0); c.lineTo(10 + 22 * left, 0); c.stroke() }
                else if (this.K === 'petals') { c.rotate(a + e * 2 + rnd(i)); c.beginPath(); c.ellipse(0, 0, z * 1.5, z * .7, 0, 0, TAU); c.fill() }
                else if (this.K === 'splash') { c.beginPath(); c.arc(0, 0, z * .8, 0, TAU); c.fill() }
                else { c.rotate(rnd(i) * 6 + e * 5); c.fillRect(-z, -z * .5, z * 2, z) }
                c.restore();
              }
              c.globalAlpha = 1;
            }
            const k = (1 + s.h * .12) * (1 - s.press * .16); c.rotate(s.lean * .0175); c.shadowColor = `rgba(0,0,0,${.4 - s.h * .14})`; c.shadowBlur = 7 + s.h * 14; c.shadowOffsetX = s.h * 5; c.shadowOffsetY = 3 + s.h * 12;
            if (this.P === 'arrow') { c.scale(k * 1.3, k * 1.3); arrow(c); c.lineJoin = 'round'; c.fillStyle = c.strokeStyle = '#fff'; c.lineWidth = 5; c.stroke(); c.shadowColor = 'transparent'; c.fillStyle = A; c.fill(); return }
            c.scale(k, k); if (!s.alone) c.translate(4, 6);
            if (this.P === 'icon') { c.icon(0, 0, 56); return }
            /* a sticker: the shape in white, cut a little larger, with the colour on it */
            c.fillStyle = '#fff'; for (let i = 0; i < 12; i++) { c.symbol(this.P, Math.cos(i / 12 * TAU) * 3.6, Math.sin(i / 12 * TAU) * 3.6, 40, 700); if (!i) c.shadowColor = 'transparent' }
            c.fillStyle = A; c.symbol(this.P, 0, 0, 40, 700);
          },
          mark(c, s) {
            const w = s.w / 2 + 11, h = s.h / 2 + 11, A = this.A; c.globalAlpha = s.o; c.lineCap = c.lineJoin = 'round';
            if (this.R === 'corners') { const g = 1 + (1 - s.p) * .12; corners(c, w * g, h * g, Math.min(22, w * .5, h * .5), A, 4); return }
            if (this.R === 'underline') { const p = s.p * 2 - 1; for (const [col, lw] of [['rgba(255,255,255,.9)', 11], [A, 7]]) { c.strokeStyle = col; c.lineWidth = lw; c.beginPath(); c.moveTo(-w, h); c.quadraticCurveTo(-w + (p + 1) * w * .5, h + 9, p * w, h); c.stroke() } return }
            if (this.R === 'marker') {
              const n = 80, p = Math.round(s.p * n * 1.08), f = Math.floor(s.t * 8) % 3; if (!p) return;
              for (const [col, lw] of [['rgba(255,255,255,.85)', 11], [A, 7]]) { c.strokeStyle = col; c.lineWidth = lw; c.beginPath(); for (let i = 0; i <= p; i++) { const a = -2.3 + i / n * TAU, X = Math.sign(Math.cos(a)) * Math.abs(Math.cos(a)) ** .588, Y = Math.sign(Math.sin(a)) * Math.abs(Math.sin(a)) ** .588, j = Math.sin(a * 3 + f * 2.1) * 1.6 + i / n * 5; c[i ? 'lineTo' : 'moveTo'](X * (w + j), Y * (h + j)) } c.stroke() }
              return;
            }
            c.setLineDash([s.p * 2 * (w * 2 + h * 2), 9999]);
            for (const [col, lw] of [['rgba(255,255,255,.9)', 7.5], [A, 4]]) { c.strokeStyle = col; c.lineWidth = lw; c.beginPath(); c.roundRect(-w, -h, w * 2, h * 2, s.r + 11); c.stroke() }
          }
        }
        """#)
    }
}
