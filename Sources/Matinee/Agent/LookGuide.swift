import MatineeCore

/// What an agent has to know to draw a look.
enum LookGuide {
    static let text = #"""
    A look is one JavaScript object that draws on a 2D canvas (the usual CanvasRenderingContext2D calls). It decides how the whole film feels: the pointer, what a click does, how a target is marked, the words, the ground. It can show anything you can draw. An arrow is the dull choice: draw a thing that belongs to this product.

    ({
      pointer(c, s) { … },   // needed. Draws the pointer. 0,0 is the exact point that presses. Keep it within 130 units; at rest about 30 to 60 units large. Drawn on every frame.
      mark(c, s) { … },      // the target. 0,0 is its middle.
      back(c, s) { … },      // on the ground behind the page. 0,0 is the top left of the frame.
      word(c, s) { … },      // draws one word by itself. 0,0 is its middle. Leave it out for plain, well-set letters.
      ground: '#101114',     // the ground's colour. Leave it out: the page's own deep colour.
      ink: '#ffffff',        // the words' colour. It must be easy to read on the ground.
      font: { family: 'system', weight: 700, size: 120, tracking: -.035, capitals: false },  // family: system, rounded, serif, mono, or a font every Mac has (Didot, Futura, Bodoni 72, Avenir Next, Rockwell, Chalkboard SE…)
      enter: 'rise',         // how words arrive: rise, glow, type, paper, pop
      glass: false,          // a lens of clear glass flows onto the target
      dim: false,            // the rest of the page goes dark round the target
      pool: false,           // the pointer lights up the page round it
      shutter: false,        // the picture blinks at a click, like a camera
      follows: false,        // the mark travels with the pointer and closes on the target
      step: 0                // 8 to 15 for a hand-made, stepped feel
    })

    pointer gets s: t seconds, press 0…1 (pressed down), h 0…1 (how high it flies), lean in degrees (−18…18, the way it moves), wave 0…1 (time since the press; 1 means none, so draw bursts while s.wave < 1), hit (1 − wave while a burst runs, else 0), alone (true when drawn as a button's icon: only the pointer then).
    mark gets s: t, w and h (size of the target), r (its corner), p 0…1 (how far the mark is closed; the press comes at 1), o (use it as globalAlpha), land.
    back gets s: t, w, h, p. word gets s: t, text, w, h, size, i, n. Its font and ink are set already: c.fillText(s.text, 0, 0) is the plain word.

    Also there: c.symbol('leaf.fill', x, y, size, weight) draws any SF Symbol in the fill colour. c.icon(x, y, size) draws the product's own icon. arrow(c, k) makes the path of a Mac pointer with its tip at 0,0. corners(c, w, h, long, colour, width) draws a focus frame. rnd(n) gives the same number 0…1 for the same n. mix(a, b, t), clamp(v, a, b), smooth(a, b, v), TAU.
    Not there: images, the internet, the clock, state between frames. The same s must always give the same picture. Every part must finish in a few milliseconds.

    What makes it good:
    - One clear idea taken from the product, drawn with care: a thing from its world, in its own colours. A tea shop: a tea leaf that bends as it flies, and drops that splash at a click.
    - The pressing point must be clear. Put the tip, the point or the middle of the thing exactly on 0,0.
    - It has weight: it leans with s.lean, throws a softer and longer shadow with s.h, and squeezes by about 15% with s.press.
    - It stands out on light and dark pages: a pale edge under a strong colour, or a soft shadow.
    - The burst is quick and joyful: things that fly out, slow down and vanish by wave = 1.
    - Few colours. Big, calm words. Nothing that hides the page.

    An example, a paper plane for a mail app:
    ({
      ground: '#10264a', ink: '#ffffff', enter: 'rise', font: { family: 'rounded', weight: 700, size: 122, tracking: -.03 },
      pointer(c, s) {
        if (s.wave < 1) { const e = 1 - (1 - s.wave) ** 2.4; c.strokeStyle = '#7db4ff'; c.lineCap = 'round'; for (let i = 0; i < 9; i++) { const a = i / 9 * TAU + .3, d = 26 + e * 62; c.globalAlpha = s.hit; c.lineWidth = 5 * s.hit + .5; c.beginPath(); c.moveTo(Math.cos(a) * d, Math.sin(a) * d); c.lineTo(Math.cos(a) * (d + 18 * s.hit), Math.sin(a) * (d + 18 * s.hit)); c.stroke() } c.globalAlpha = 1 }
        c.rotate(s.lean * .022); const k = (1 + s.h * .14) * (1 - s.press * .15); c.scale(k, k);
        c.shadowColor = `rgba(5,18,40,${.42 - s.h * .15})`; c.shadowBlur = 7 + s.h * 15; c.shadowOffsetX = s.h * 6; c.shadowOffsetY = 3 + s.h * 12;
        c.beginPath(); c.moveTo(0, 0); c.lineTo(44, 15); c.lineTo(23, 24); c.lineTo(14, 45); c.closePath(); c.fillStyle = '#fff'; c.fill(); c.shadowColor = 'transparent';
        c.beginPath(); c.moveTo(0, 0); c.lineTo(23, 24); c.lineTo(14, 45); c.closePath(); c.fillStyle = '#bcd7ff'; c.fill();
        c.beginPath(); c.moveTo(0, 0); c.lineTo(44, 15); c.lineTo(23, 24); c.lineTo(14, 45); c.closePath(); c.strokeStyle = '#2d6be0'; c.lineWidth = 2; c.lineJoin = 'round'; c.stroke();
      },
      mark(c, s) { const w = s.w / 2 + 11, h = s.h / 2 + 11; c.globalAlpha = s.o; c.lineCap = 'round'; c.setLineDash([s.p * 2 * (w * 2 + h * 2), 9999]); for (const [col, lw] of [['rgba(255,255,255,.9)', 7], ['#2d6be0', 3.6]]) { c.strokeStyle = col; c.lineWidth = lw; c.beginPath(); c.roundRect(-w, -h, w * 2, h * 2, s.r + 11); c.stroke() } }
    })
    """#
}
