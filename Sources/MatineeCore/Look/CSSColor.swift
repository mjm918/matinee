import CoreGraphics
import Foundation

/// A colour as style sheets write it.
public struct CSSColor: Equatable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }

    public static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    public var cg: CGColor { CGColor(colorSpace: Self.space, components: [r, g, b, a])! }
    public var hex: String { String(format: "#%02x%02x%02x", Int((clamp(r, 0, 1) * 255).rounded()), Int((clamp(g, 0, 1) * 255).rounded()), Int((clamp(b, 0, 1) * 255).rounded())) }

    /// How bright it looks, 0…1.
    public var light: Double {
        func line(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * line(r) + 0.7152 * line(g) + 0.0722 * line(b)
    }

    public static func contrast(_ a: CSSColor, _ b: CSSColor) -> Double {
        let x = a.light, y = b.light
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    public var hsb: (h: Double, s: Double, b: Double) {
        let top = max(r, g, b), low = min(r, g, b), d = top - low
        guard d > 0.0001 else { return (0, 0, top) }
        var h = top == r ? (g - b) / d : top == g ? (b - r) / d + 2 : (r - g) / d + 4
        h /= 6
        return (h < 0 ? h + 1 : h, d / top, top)
    }

    public init(h: Double, s: Double, v: Double) {
        let f = { (n: Double) -> Double in let k = (n + h * 6).truncatingRemainder(dividingBy: 6); return v - v * s * max(0, min(k, 4 - k, 1)) }
        self.init(r: f(5), g: f(3), b: f(1))
    }

    /// A deep, rich version to put a page on. Greys become a warm near-black.
    public var deep: CSSColor {
        let c = hsb
        guard c.s > 0.18, c.b > 0.15 else { return CSSColor(h: 0.72, s: 0.16, v: 0.13) }
        // Yellow and lime turn to mud when they get dark. A warm near-black lets the colour itself shine on it.
        if c.h > 0.09 && c.h < 0.24 { return CSSColor(h: c.h, s: 0.3, v: 0.12) }
        return CSSColor(h: c.h, s: min(0.92, max(0.6, c.s)), v: 0.36)
    }

    static let names: [String: String] = ["black": "#000", "white": "#fff", "red": "#f00", "green": "#008000", "blue": "#00f", "yellow": "#ff0", "orange": "#ffa500", "pink": "#ffc0cb",
                                          "gold": "#ffd700", "gray": "#808080", "grey": "#808080", "silver": "#c0c0c0", "purple": "#800080", "cyan": "#0ff", "magenta": "#f0f", "navy": "#000080",
                                          "teal": "#008080", "tomato": "#ff6347", "crimson": "#dc143c", "ivory": "#fffff0", "coral": "#ff7f50", "indigo": "#4b0082", "lime": "#0f0", "brown": "#a52a2a"]

    public static func parse(_ text: String) -> CSSColor? {
        let s = text.trimmingCharacters(in: .whitespaces).lowercased()
        if s == "transparent" || s == "none" { return CSSColor(r: 0, g: 0, b: 0, a: 0) }
        if let named = names[s] { return parse(named) }
        if s.hasPrefix("#") {
            var h = String(s.dropFirst())
            if h.count == 3 || h.count == 4 { h = h.map { "\($0)\($0)" }.joined() }
            guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
            let full = h.count == 8 ? v : v << 8 | 0xff
            return CSSColor(r: Double(full >> 24 & 255) / 255, g: Double(full >> 16 & 255) / 255, b: Double(full >> 8 & 255) / 255, a: Double(full & 255) / 255)
        }
        guard let open = s.firstIndex(of: "("), s.hasSuffix(")") else { return nil }
        let kind = s[..<open], raw = s[s.index(after: open)...].dropLast().split(whereSeparator: { ", /".contains($0) }).map(String.init)
        func number(_ i: Int, _ whole: Double) -> Double? {
            guard raw.indices.contains(i) else { return nil }
            if raw[i].hasSuffix("%") { return Double(raw[i].dropLast()).map { $0 / 100 } }
            return Double(raw[i].replacingOccurrences(of: "deg", with: "")).map { $0 / whole }
        }
        guard raw.count >= 3, let a = number(0, kind.hasPrefix("rgb") ? 255 : 360), let b = number(1, kind.hasPrefix("rgb") ? 255 : 100), let c = number(2, kind.hasPrefix("rgb") ? 255 : 100) else { return nil }
        let alpha = clamp(number(3, 1) ?? 1, 0, 1)
        if kind.hasPrefix("rgb") { return CSSColor(r: clamp(a, 0, 1), g: clamp(b, 0, 1), b: clamp(c, 0, 1), a: alpha) }
        guard kind.hasPrefix("hsl") else { return nil }
        let hue = a - a.rounded(.down), v = c + b * min(c, 1 - c)
        var made = CSSColor(h: hue, s: v == 0 ? 0 : 2 * (1 - c / v), v: v)
        made.a = alpha
        return made
    }
}
