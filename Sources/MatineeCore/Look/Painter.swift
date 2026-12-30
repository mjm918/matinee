import AppKit
import CoreText

/// Turns what a look drew into a picture.
public final class Painter {
    /// The app's own icon, for looks that show it.
    public var icon: CGImage?
    private var colours: [String: CGColor] = [:]
    private var fonts: [String: CTFont] = [:]
    private var symbols: [String: CGImage] = [:]

    public init() {}

    private struct Paint { var colour: CGColor; var gradient: Int? }
    private struct State { var fill: Paint, stroke: Paint, font = "10px system", align = 0, base = 0, spacing = 0.0 }
    private struct Grade { var kind: Int, a: [Double], gradient: CGGradient? }

    public func colour(_ s: String) -> CGColor {
        if let c = colours[s] { return c }
        let c = (CSSColor.parse(s) ?? CSSColor(r: 0, g: 0, b: 0)).cg
        if colours.count > 4000 { colours.removeAll() }
        colours[s] = c
        return c
    }

    /// `600 48px mono`, `italic 700 60px "New York"`: weight, size and name.
    public func font(_ css: String) -> CTFont {
        if let f = fonts[css] { return f }
        var weight = 400.0, size = 16.0, family = "system"
        if let m = css.range(of: #"([\d.]+)px"#, options: .regularExpression) {
            size = Double(css[m].dropLast(2)) ?? 16
            let front = css[..<m.lowerBound].split(separator: " ")
            for w in front { if w == "bold" { weight = 700 } else if let n = Double(w), n >= 100 { weight = n } }
            family = css[m.upperBound...].split(separator: ",").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } ?? family
        }
        let made = Self.font(family: family, weight: weight, size: size)
        fonts[css] = made
        return made
    }

    public static func font(family: String, weight: Double, size: Double) -> CTFont {
        let scale: [(Double, NSFont.Weight)] = [(150, .ultraLight), (250, .thin), (350, .light), (450, .regular), (550, .medium), (650, .semibold), (750, .bold), (850, .heavy), (1000, .black)]
        let w = scale.first { weight < $0.0 }?.1 ?? .bold
        let plain = NSFont.systemFont(ofSize: size, weight: w)
        let design: NSFontDescriptor.SystemDesign? = switch family.lowercased() {
        case "rounded", "ui-rounded", "sf pro rounded": .rounded
        case "serif", "ui-serif", "new york", "georgia": .serif
        case "mono", "monospace", "ui-monospace", "sf mono", "menlo": .monospaced
        default: nil
        }
        if let design, let d = plain.fontDescriptor.withDesign(design) { return NSFont(descriptor: d, size: size) ?? plain }
        if ["system", "system-ui", "-apple-system", "sans-serif", "sf pro", "sf pro display", "inter", ""].contains(family.lowercased()) { return plain }
        let named = NSFontManager.shared.font(withFamily: family, traits: weight >= 600 ? .boldFontMask : [], weight: Int(clamp(weight / 100 + 1, 2, 12)), size: size) ?? NSFont(name: family, size: size)
        return named ?? plain
    }

    /// An SF Symbol in one colour.
    public func symbol(_ name: String, size: Double, weight: Double, colour: CGColor) -> CGImage? {
        let size = clamp(size, 1, 600), weight = clamp(weight, 100, 900)
        let key = "\(name)|\(Int(size))|\(Int(weight))|\(colour.components ?? [])"
        if let s = symbols[key] { return s }
        let w: NSFont.Weight = weight >= 800 ? .heavy : weight >= 700 ? .bold : weight >= 600 ? .semibold : weight >= 500 ? .medium : .regular
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: w).applying(.init(paletteColors: [NSColor(cgColor: colour) ?? .white]))
        guard let image = (NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage(systemSymbolName: "sparkle", accessibilityDescription: nil))?.withSymbolConfiguration(config) else { return nil }
        var box = CGRect(origin: .zero, size: image.size)
        let wide = Int(ceil(box.width * 3)), high = Int(ceil(box.height * 3))
        guard wide > 0, high > 0, let c = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 3, y: 3)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        image.draw(in: box)
        NSGraphicsContext.restoreGraphicsState()
        box = .zero
        let made = c.makeImage()
        if symbols.count > 200 { symbols.removeAll() }
        symbols[key] = made
        return made
    }

    /// Draws into `c`, whose y grows downwards. `scale`: pixels for one unit, for the shadows, which know no scale.
    public func paint(_ d: Drawing, in c: CGContext, scale: Double) {
        let n = d.ops
        var i = 0, all: [State] = [], s = State(fill: Paint(colour: colour("#000")), stroke: Paint(colour: colour("#000"))), grades: [Int: Grade] = [:]
        func next() -> Double { defer { i += 1 }; return i < n.count ? n[i] : 0 }
        func word() -> String { let k = Int(next()); return d.words.indices.contains(k) ? d.words[k] : "" }
        func point() -> CGPoint { let x = next(); return CGPoint(x: x, y: next()) }
        func box() -> CGRect { let p = point(); let w = next(); return CGRect(x: p.x, y: p.y, width: w, height: next()) }
        func pour(_ g: Grade) {
            guard let gradient = g.gradient else { return }
            let o: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            switch g.kind {
            case 0: c.drawLinearGradient(gradient, start: CGPoint(x: g.a[0], y: g.a[1]), end: CGPoint(x: g.a[3], y: g.a[4]), options: o)
            case 1: c.drawRadialGradient(gradient, startCenter: CGPoint(x: g.a[0], y: g.a[1]), startRadius: g.a[2], endCenter: CGPoint(x: g.a[3], y: g.a[4]), endRadius: max(0, g.a[5]), options: o)
            default: CGContextDrawConicGradient(c, gradient, CGPoint(x: g.a[0], y: g.a[1]), g.a[2])
            }
        }
        /// Fills the path and keeps it, as a web canvas does.
        func fill(_ paint: Paint, odd: Bool) {
            guard let path = c.path?.copy() else { return }
            if let id = paint.gradient, let g = grades[id] {
                c.saveGState()
                c.clip(using: odd ? .evenOdd : .winding)
                // One layer, so that a shadow falls from the shape and not from every step of the gradient.
                c.beginTransparencyLayer(auxiliaryInfo: nil); pour(g); c.endTransparencyLayer()
                c.restoreGState()
            } else { c.setFillColor(paint.colour); c.fillPath(using: odd ? .evenOdd : .winding) }
            c.addPath(path)
        }
        func stroke() {
            guard let path = c.path?.copy() else { return }
            if let id = s.stroke.gradient, let g = grades[id] { c.saveGState(); c.replacePathWithStrokedPath(); c.clip(); pour(g); c.restoreGState() } else { c.setStrokeColor(s.stroke.colour); c.strokePath() }
            c.addPath(path)
        }
        func text(_ line: Bool) {
            let t = word(), at = point(), f = font(s.font)
            var a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor(cgColor: line ? s.stroke.colour : s.fill.colour) ?? .black]
            if s.spacing != 0 { a[.kern] = s.spacing }
            if line { a[.strokeWidth] = 4 }
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: a))
            var up: CGFloat = 0, down: CGFloat = 0
            let w = CTLineGetTypographicBounds(l, &up, &down, nil) - s.spacing
            let x = s.align == 1 ? at.x - w / 2 : s.align == 2 || s.align == 4 ? at.x - w : at.x
            let y = switch s.base { case 1: at.y + (up - down) / 2; case 2, 4: at.y + up; case 3, 5: at.y - down; default: at.y }
            c.saveGState()
            c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            c.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(l, c)
            c.restoreGState()
        }
        c.saveGState()
        while i < n.count {
            switch Int(next()) {
            case 0: c.saveGState(); all.append(s)
            case 1: c.restoreGState(); if let last = all.popLast() { s = last }
            case 2: let p = point(); c.translateBy(x: p.x, y: p.y)
            case 3: c.rotate(by: next())
            case 4: let p = point(); c.scaleBy(x: p.x == 0 ? 0.0001 : p.x, y: p.y == 0 ? 0.0001 : p.y)
            case 5: let a = next(), b = next(), e = next(), f = next(); let p = point(); c.concatenate(CGAffineTransform(a: a, b: b, c: e, d: f, tx: p.x, ty: p.y))
            case 6: c.beginPath()
            case 7: c.move(to: point())
            case 8: let p = point(); if c.isPathEmpty { c.move(to: p) } else { c.addLine(to: p) }
            case 9: let a = point(), p = point(); if c.isPathEmpty { c.move(to: a) }; c.addQuadCurve(to: p, control: a)
            case 10: let a = point(), b = point(), p = point(); if c.isPathEmpty { c.move(to: a) }; c.addCurve(to: p, control1: a, control2: b)
            case 11: let p = point(), r = next(), a = next(), b = next(), back = next() > 0; c.arc(p, r, a, b, back)
            case 12:
                let p = point(), rx = next(), ry = next(), turn = next(), a = next(), b = next(), back = next() > 0
                guard rx > 0, ry > 0 else { break }
                c.saveGState(); c.translateBy(x: p.x, y: p.y); c.rotate(by: turn); c.scaleBy(x: rx, y: ry); c.arc(.zero, 1, a, b, back); c.restoreGState()
            case 13: c.addRect(box())
            case 14:
                let b = box().standardized, r = [next(), next(), next(), next()], most = min(b.width, b.height) / 2, q = r.map { clamp($0, 0, most) }
                c.move(to: CGPoint(x: b.minX + q[0], y: b.minY))
                c.addArc(tangent1End: CGPoint(x: b.maxX, y: b.minY), tangent2End: CGPoint(x: b.maxX, y: b.maxY), radius: q[1])
                c.addArc(tangent1End: CGPoint(x: b.maxX, y: b.maxY), tangent2End: CGPoint(x: b.minX, y: b.maxY), radius: q[2])
                c.addArc(tangent1End: CGPoint(x: b.minX, y: b.maxY), tangent2End: CGPoint(x: b.minX, y: b.minY), radius: q[3])
                c.addArc(tangent1End: CGPoint(x: b.minX, y: b.minY), tangent2End: CGPoint(x: b.maxX, y: b.minY), radius: q[0])
                c.closePath()
            case 15: if !c.isPathEmpty { c.closePath() }
            case 16: fill(s.fill, odd: next() > 0)
            case 17: stroke()
            case 18: let odd = next() > 0; if c.isPathEmpty { c.clip(to: .zero) } else { c.clip(using: odd ? .evenOdd : .winding) }
            case 19: s.fill = Paint(colour: colour(word()))
            case 20: s.fill.gradient = Int(next())
            case 21: s.stroke = Paint(colour: colour(word()))
            case 22: s.stroke.gradient = Int(next())
            case 23: c.setLineWidth(next())
            case 24: c.setLineCap([.butt, .round, .square][Int(clamp(next(), 0, 2))])
            case 25: c.setLineJoin([.miter, .round, .bevel][Int(clamp(next(), 0, 2))])
            case 26: c.setMiterLimit(max(1, next()))
            case 27: let k = Int(next()); var a: [CGFloat] = []
                for _ in 0..<min(max(0, k), 32) { a.append(max(0, next())) }
                let any = a.contains(where: { $0 > 0 })
                c.setLineDash(phase: 0, lengths: any ? a : [])
            case 28: _ = next()
            case 29: c.setAlpha(next())
            case 30: let col = colour(word()), blur = next(), p = point(); c.setShadow(offset: CGSize(width: p.x * scale, height: -p.y * scale), blur: blur * scale, color: col.alpha > 0 ? col : nil)
            case 31:
                let modes: [CGBlendMode] = [.normal, .multiply, .screen, .overlay, .plusLighter, .destinationOut, .destinationOver, .sourceAtop, .darken, .lighten, .colorDodge, .colorBurn, .softLight, .hardLight, .difference, .exclusion, .sourceIn, .destinationIn, .xor]
                let k = Int(next()); c.setBlendMode(modes.indices.contains(k) ? modes[k] : .normal)
            case 32: s.font = word()
            case 33: s.align = Int(next())
            case 34: s.base = Int(next())
            case 35: text(false)
            case 36: text(true)
            case 37:
                let id = Int(next()), kind = Int(next()), a = (0..<6).map { _ in next() }, k = Int(next())
                var at: [CGFloat] = [], colours: [CGColor] = []
                for _ in 0..<min(max(0, k), 64) { at.append(next()); colours.append(colour(word())) }
                grades[id] = Grade(kind: kind, a: a, gradient: colours.count > 0 ? CGGradient(colorsSpace: CSSColor.space, colors: colours as CFArray, locations: at) : nil)
            case 38:
                let name = word(), p = point(), size = next(), weight = next()
                if size > 1, let image = symbol(name, size: min(size, 600), weight: weight, colour: s.fill.colour) { c.picture(image, middle: p, size: CGSize(width: Double(image.width) / 3, height: Double(image.height) / 3)) }
            case 39: let p = point(), size = next(); if let icon { c.picture(icon, middle: p, size: CGSize(width: size, height: size)) }
            case 40: s.spacing = next()
            case 41: let a = point(), b = point(), r = next(); if !c.isPathEmpty { c.addArc(tangent1End: a, tangent2End: b, radius: r) }
            case 42: let b = box(), path = c.path?.copy(); c.beginPath(); c.addRect(b); fill(s.fill, odd: false); c.beginPath(); if let path { c.addPath(path) }
            case 43: let b = box(), path = c.path?.copy(); c.beginPath(); c.addRect(b); stroke(); c.beginPath(); if let path { c.addPath(path) }
            case 44: c.clear(box())
            default: i = n.count
            }
        }
        while !all.isEmpty { c.restoreGState(); all.removeLast() }
        c.restoreGState()
    }
}

extension CGContext {
    fileprivate func arc(_ p: CGPoint, _ r: Double, _ a: Double, _ b: Double, _ back: Bool) {
        // A web canvas draws the whole round once the angles are a full turn apart.
        let full = back ? a - b >= .pi * 2 : b - a >= .pi * 2
        // This context's y grows down, so "clockwise" is the other way round here than in its own words.
        if full { addArc(center: p, radius: r, startAngle: a, endAngle: a + .pi * (back ? -2 : 2), clockwise: back) } else { addArc(center: p, radius: r, startAngle: a, endAngle: b, clockwise: back) }
    }

    /// A picture the right way up in a context whose y grows down.
    public func picture(_ image: CGImage, middle: CGPoint, size: CGSize) {
        saveGState()
        translateBy(x: middle.x, y: middle.y)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        restoreGState()
    }
}
