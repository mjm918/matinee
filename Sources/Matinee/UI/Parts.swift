import AppKit
import MatineeCore
import SwiftUI

/// Drawn without a screen, to look at a window while the Mac is locked. Glass cannot be drawn that way, so plain panes stand in for it.
@MainActor enum Drawing {
    static var plain = false
    static var curtain = 9.0
    /// Test windows stay behind all others and do not take the keyboard.
    static var behind = false
}

/// A window that can look as if it were in front, for pictures of it from behind.
final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { Drawing.behind || super.isKeyWindow }
    override var isMainWindow: Bool { Drawing.behind || super.isMainWindow }
}

/// The window itself is glass: the desktop shows through it, blurred.
struct WindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

extension Color {
    static let press = Color(red: 0.04, green: 0.424, blue: 1)
    static let pressDeep = Color(red: 0, green: 0.286, blue: 0.722)
}

/// The colour the window takes from a film, so that the film does not end where the picture ends.
struct Tone: Equatable {
    /// The film's own ground, and the same deep or pale enough to write on.
    var film: CSSColor, page: CSSColor, dark: Bool

    init(_ c: CSSColor) {
        film = c
        func light(_ c: CSSColor) -> Double { func l(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }; return 0.2126 * l(c.r) + 0.7152 * l(c.g) + 0.0722 * l(c.b) }
        dark = light(c) < 0.42
        var p = c
        if dark { while light(p) > 0.035 { p = CSSColor(r: p.r * 0.93, g: p.g * 0.93, b: p.b * 0.93) } }
        else { while light(p) < 0.72 { p = CSSColor(r: mix(p.r, 1, 0.08), g: mix(p.g, 1, 0.08), b: mix(p.b, 1, 0.08)) } }
        page = p
    }

    var color: Color { Color(red: page.r, green: page.g, blue: page.b) }
    /// The same with the lights down.
    var night: Color { Color(red: page.r * 0.42, green: page.g * 0.42, blue: page.b * 0.42) }

    @MainActor private static var kept: [String: Tone] = [:]
    @MainActor static func of(_ film: SavedFilm) -> Tone {
        let key = film.id + film.look
        if let k = kept[key] { return k }
        let look = film.looks.first { $0.id == film.look } ?? .glass
        let c = (try? LookProgram(look))?.ground.map { CSSColor(r: $0.r, g: $0.g, b: $0.b) } ?? film.tint.flatMap(CSSColor.parse) ?? CSSColor(r: 0.1, g: 0.1, b: 0.12)
        let t = Tone(c)
        kept[key] = t
        return t
    }
}

/// The corners. A thing inside another one has the smaller radius, so both bend round the same point.
enum Round {
    static let bar: CGFloat = 20, pane: CGFloat = 22, button: CGFloat = 11, small: CGFloat = 8, card: CGFloat = 14
}

/// A pane of glass behind something. What lies on it stays sharp.
private struct Pane: ViewModifier {
    var radius: CGFloat, thick: Bool, dense: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
            if Drawing.plain {
                shape.fill(scheme == .dark ? Color(white: thick ? 0.2 : 0.17).opacity(0.94) : .white.opacity(thick ? 0.97 : 0.86)).shadow(color: .black.opacity(0.18), radius: 14, y: 8)
            } else if thick, scheme == .light {
                // Glass alone turns grey on a light ground. Paper-white on it, and a shadow, lift it off.
                ZStack { Color.clear.glassEffect(.regular, in: shape); shape.fill(.white.opacity(dense ? 0.86 : 0.72)) }.shadow(color: .black.opacity(0.1), radius: 16, y: 6)
            } else if dense {
                ZStack { Color.clear.glassEffect(.regular, in: shape); shape.fill(Color(white: 0.1).opacity(0.66)) }
            } else {
                // No tint: tinted glass turns black in the window in front and grey in the others.
                ZStack { Color.clear.glassEffect(.regular, in: shape); if thick { shape.fill(.white.opacity(0.03)) } }
            }
        }
    }
}

extension View {
    /// `thick`: for a pane with words on it. `dense`: right over a film, which can be white or black.
    func pane(_ radius: CGFloat, thick: Bool = false, dense: Bool = false) -> some View { modifier(Pane(radius: radius, thick: thick || dense, dense: dense)) }
    /// Moves only when the user has not asked for less motion.
    func move<V: Equatable>(_ animation: Animation, _ value: V) -> some View { modifier(Mover(animation: animation, value: value)) }
    /// A soft ground for a few things that belong together, on a pane.
    func well(_ radius: CGFloat = 12) -> some View { background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.primary.opacity(0.07))) }
}

private struct Mover<V: Equatable>: ViewModifier {
    var animation: Animation, value: V
    @Environment(\.accessibilityReduceMotion) private var calm
    func body(content: Content) -> some View { content.animation(calm ? nil : animation, value: value) }
}

/// The one button that goes on: solid blue.
struct MainButton: ButtonStyle {
    var height: CGFloat = 34
    @Environment(\.isEnabled) private var on
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 15).frame(minHeight: height)
            .background(RoundedRectangle(cornerRadius: Round.button, style: .continuous).fill(over ? Color(red: 0, green: 0.36, blue: 0.88) : .press))
            .opacity(on ? 1 : 0.5).scaleEffect(c.isPressed ? 0.97 : 1)
            .contentShape(Rectangle()).onHover { over = $0 }.animation(.snappy(duration: 0.18), value: c.isPressed)
    }
}

/// Every other button: a soft fill. `bright`: the opposite of the ground, over a film.
struct SoftButton: ButtonStyle {
    var height: CGFloat = 34, radius: CGFloat = Round.button, pad: CGFloat = 13, bright = false
    @Environment(\.isEnabled) private var on
    @Environment(\.colorScheme) private var scheme
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: bright ? .semibold : .medium)).foregroundStyle(bright ? (scheme == .dark ? Color(white: 0.09) : .white) : .primary).lineLimit(1)
            .padding(.horizontal, pad).frame(minHeight: height)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(bright ? (scheme == .dark ? Color.white : Color(white: 0.1)).opacity(over ? 0.86 : 1) : .primary.opacity((scheme == .dark ? 0.13 : 0.08) + (over ? 0.05 : 0))))
            .opacity(on ? 1 : 0.45).scaleEffect(c.isPressed ? 0.97 : 1)
            .contentShape(Rectangle()).onHover { over = $0 }.animation(.snappy(duration: 0.18), value: c.isPressed)
    }
}

/// An icon on a pane: nothing behind it until the pointer comes.
struct IconButton: ButtonStyle {
    var size = CGSize(width: 34, height: 34), on = false
    @Environment(\.isEnabled) private var able
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 14, weight: .medium)).foregroundStyle(.primary)
            .frame(width: size.width, height: size.height)
            .background(RoundedRectangle(cornerRadius: Round.button, style: .continuous).fill(.primary.opacity(on ? 0.16 : over ? 0.09 : 0)))
            .opacity(able ? 1 : 0.4).contentShape(Rectangle()).onHover { over = $0 }.scaleEffect(c.isPressed ? 0.94 : 1).animation(.snappy(duration: 0.18), value: c.isPressed)
    }
}

/// A button of the window's top bar: an island of glass, like every Mac app has them.
struct GlassButton: ButtonStyle {
    var on = false
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 14, weight: .medium)).foregroundStyle(.primary).frame(minWidth: 36, minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.primary.opacity(on ? 0.14 : over ? 0.07 : 0)))
            .pane(13).contentShape(Rectangle()).onHover { over = $0 }.scaleEffect(c.isPressed ? 0.95 : 1).animation(.snappy(duration: 0.18), value: c.isPressed)
    }
}

/// One of a few that belong together. The picked one has a soft fill that glides to the next.
struct PickButton: ButtonStyle {
    var picked: Bool, size: CGSize, home: Namespace.ID
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.foregroundStyle(.primary).opacity(picked || over ? 1 : 0.7).frame(width: size.width, height: size.height)
            .background { if picked { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.17)).matchedGeometryEffect(id: "picked", in: home) } }
            .contentShape(Rectangle()).onHover { over = $0 }.scaleEffect(c.isPressed ? 0.95 : 1).animation(.snappy(duration: 0.18), value: c.isPressed)
    }
}

/// A card that gives way a little when it is pressed.
struct CardPress: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.98 : 1).animation(.snappy(duration: 0.2), value: c.isPressed) } }

/// "1:21"
func clockWords(_ t: Double) -> String { let s = Int(t.rounded()); return "\(s / 60):" + String(format: "%02d", s % 60) }

/// The pictures that are shown again and again: posters, icons and pointers.
@MainActor enum Pictures {
    private static var kept: [String: NSImage] = [:]
    private static var pointers: [String: (look: Look, image: NSImage)] = [:]

    static func file(_ url: URL, _ mark: Date) -> NSImage? {
        let key = url.path + "\(mark.timeIntervalSince1970)"
        if let k = kept[key] { return k }
        guard let i = NSImage(contentsOf: url) else { return nil }
        kept[key] = i
        return i
    }

    /// Puts the thing itself in the middle and makes it as large as the others, so a pencil and an arrow sit the same in their buttons. Light around it stays.
    private static func centred(_ image: CGImage, side: Int) -> CGImage? {
        let w = image.width, h = image.height, space = CGColorSpace(name: CGColorSpace.sRGB)!, info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info), let out = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where data[(y * w + x) * 4 + 3] > 110 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= x0 else { return image }
        let k = Double(side) * 0.4 / Double(max(x1 - x0, y1 - y0) + 1), mx = Double(x0 + x1 + 1) / 2, my = Double(h) - Double(y0 + y1 + 1) / 2
        out.interpolationQuality = .high
        out.draw(image, in: CGRect(x: Double(side) / 2 - mx * k, y: Double(side) / 2 - my * k, width: Double(w) * k, height: Double(h) * k))
        return out.makeImage()
    }

    private static var lengths: [String: Double] = [:]
    private static func key(_ f: SavedFilm) -> String { "\(f.id) \(f.plan.short) \(f.plan.words) \(f.plan.beat) \(f.plan.takes.filter(\.used).map(\.id))" }
    /// How long a saved film runs, when that is known already.
    static func known(_ film: SavedFilm) -> Double? { lengths[key(film)] }
    /// It has to be cut once to know that, away from the screen.
    static func length(_ film: SavedFilm) async -> Double {
        let key = key(film), plan = film.plan
        if let k = lengths[key] { return k }
        let t = await Task.detached(priority: .utility) { Director.cut(plan).time }.value
        lengths[key] = t
        return t
    }

    /// An icon at the size it is shown in. Shrinking a big one while drawing leaves its edge jagged.
    static func icon(_ url: URL, _ mark: Date, _ points: CGFloat) -> NSImage? {
        let key = "\(url.path) \(mark.timeIntervalSince1970) \(points)"
        if let k = kept[key] { return k }
        guard let big = Lab.load(url.path), let i = small(big, points) else { return nil }
        kept[key] = i
        return i
    }

    static func small(_ big: CGImage, _ points: CGFloat) -> NSImage? {
        let side = Int(points * 2)
        // Halved step by step: one big jump would skip most of the picture.
        var now = big
        while now.width > side * 2 { guard let n = scaled(now, now.width / 2) else { break }; now = n }
        return scaled(now, side).map { NSImage(cgImage: $0, size: NSSize(width: points, height: points)) }
    }

    private static func scaled(_ image: CGImage, _ side: Int) -> CGImage? {
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return c.makeImage()
    }

    static func pointer(_ look: Look, icon: CGImage?) -> NSImage? {
        if let k = pointers[look.id], k.look == look { return k.image }
        guard let p = try? LookProgram(look), let big = FilmRenderer.swatch(p, side: 640, icon: icon), let c = centred(big, side: 208) else { return nil }
        let i = NSImage(cgImage: c, size: NSSize(width: 104, height: 104))
        pointers[look.id] = (look, i)
        return i
    }
}
