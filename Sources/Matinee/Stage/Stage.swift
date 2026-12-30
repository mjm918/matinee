import AppKit
import MatineeCore

/// One thing on the page that can be used.
struct Thing: Identifiable {
    var ref: String
    var role: String
    var name: String
    var value = ""
    /// In film points. It may lie below or above what shows.
    var box: Box
    var facts: ElementFacts
    /// A heading or a line of text worth reading, which cannot be pressed.
    var isWords = false
    var id: String { ref }
}

/// What is on the page right now.
struct Seen {
    var title = ""
    var address = ""
    var about = ""
    var words = ""
    var things: [Thing] = []
    /// How far down the page it is, and how much there is, in film points.
    var top = 0.0, height = 0.0
    /// The page asks whether the visitor is human.
    var check = BotCheck.none

    /// As text, for a model.
    func text(most: Int = 160) -> String {
        var out = "Title: \(title)\n"
        if !address.isEmpty { out += "Address: \(address)\n" }
        if !about.isEmpty { out += "About: \(about)\n" }
        let page = 750.0
        if height > page * 1.2 { out += "Showing \(Int(top))–\(Int(top + page)) of \(Int(height)) down the page.\n" }
        out += "\nThings (x,y,w,h on a page 1200 wide):\n"
        for t in things.prefix(most) {
            let b = t.box, out_ = b.y > page - 8 ? " (below)" : b.y + b.h < 8 ? " (above)" : ""
            out += t.isWords ? "  \(t.role): \(t.name)\n" : "  [\(t.ref)] \(t.role) \"\(t.name)\"\(t.value.isEmpty ? "" : " = \"\(t.value)\"")\(t.facts.isSecretField ? " (for the user only)" : "") \(Int(b.x)),\(Int(b.y)),\(Int(b.w)),\(Int(b.h))\(out_)\n"
        }
        if things.count > most { out += "  … and \(things.count - most) more\n" }
        if !words.isEmpty { out += "\nWords on it:\n\(words)" }
        return out
    }
}

struct StageError: LocalizedError {
    var text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

/// What is being filmed: a website in Matinee's own hidden window, or the window of an app.
/// All places are film points: the page is 1200 by 750, or as much of that as the window fills.
@MainActor protocol Stage: AnyObject {
    var kind: StageKind { get }
    var name: String { get }
    /// The address, or "For Mac".
    var line: String { get }
    var icon: CGImage? { get async }
    var page: CGSize { get }
    var corner: Double { get }
    /// Colours of the page's own buttons and logo, the strongest first.
    var colours: [CSSColor] { get async }

    /// What to record, and at what size in pixels.
    /// Points the camera at it. The answer is the size of the pictures.
    func film(with camera: Recorder) async throws -> CGSize
    func look() async throws -> Seen
    /// Where a thing is now, scrolled to if it can be. Nil: it is gone.
    func find(_ ref: String) async throws -> Thing?
    /// What a press at this place would really hit, read anew. Nil: a field that only gets the keyboard, or nothing at all is there.
    /// Throws when it cannot be read: then nothing is pressed.
    func at(_ p: CGPoint, meant ref: String?) async throws -> (facts: ElementFacts, same: Bool)?
    /// What has the keyboard.
    func holder() async -> ElementFacts?
    /// What a key does that is not seen on what has the keyboard: a menu's shortcut, a window's main button.
    func risk(of key: Keys.Stroke) -> Risk
    func hover(at p: CGPoint)
    /// Presses a thing at this place. `down` is called at the very moment.
    func press(_ thing: Thing, at p: CGPoint) async throws
    /// Presses, moves and lets go.
    func drag(_ path: [CGPoint], for length: Double) async throws
    func insert(_ text: String) throws
    func empty() async throws
    func keys(_ combination: String) throws
    /// One turn of the wheel, in film points, with the pointer at a place.
    func wheel(_ dy: Double, at p: CGPoint)
    /// Makes the thing ready for scrolling and gives the middle of the largest part that scrolls. Nil: the middle of the page will do.
    func readyToScroll() async -> CGPoint?
    /// Back to where it began, before the camera runs.
    func restart() async throws
    func close()
}

enum StageKind: String, Codable { case site, app, browser }

/// Names of keys, as people and models write them.
enum Keys {
    static let codes: [String: (code: UInt16, text: String, sign: String)] = [
        "enter": (36, "\r", "⏎"), "return": (36, "\r", "⏎"), "tab": (48, "\t", "⇥"), "escape": (53, "\u{1B}", "esc"), "esc": (53, "\u{1B}", "esc"),
        "backspace": (51, "\u{7F}", "⌫"), "delete": (51, "\u{7F}", "⌫"), "space": (49, " ", "space"),
        "up": (126, "\u{F700}", "↑"), "down": (125, "\u{F701}", "↓"), "left": (123, "\u{F702}", "←"), "right": (124, "\u{F703}", "→"),
        "arrowup": (126, "\u{F700}", "↑"), "arrowdown": (125, "\u{F701}", "↓"), "arrowleft": (123, "\u{F702}", "←"), "arrowright": (124, "\u{F703}", "→"),
    ]
    static let letters: [Character: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
                                               "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
                                               "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50]

    struct Stroke { var code: UInt16, text: String, flags: NSEvent.ModifierFlags, signs: [String] }

    /// "cmd+shift+n" or "⌘ N".
    static func parse(_ s: String) -> Stroke? {
        var flags: NSEvent.ModifierFlags = [], signs: [String] = [], key: String?
        var text = s.lowercased()
        for (sign, word) in [("⌘", "cmd+"), ("⇧", "shift+"), ("⌥", "option+"), ("⌃", "control+")] { text = text.replacingOccurrences(of: sign, with: word) }
        for part in text.split(whereSeparator: { $0 == "+" || $0 == " " }).map(String.init) {
            switch part {
            case "cmd", "command", "meta": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "option", "alt", "opt": flags.insert(.option)
            case "control", "ctrl": flags.insert(.control)
            default: key = part
            }
        }
        if text.hasSuffix("+") && key == nil { key = "=" }
        if flags.contains(.control) { signs.append("⌃") }
        if flags.contains(.option) { signs.append("⌥") }
        if flags.contains(.shift) { signs.append("⇧") }
        if flags.contains(.command) { signs.append("⌘") }
        guard let key else { return nil }
        if let known = codes[key] { return Stroke(code: known.code, text: known.text, flags: flags, signs: signs + [known.sign]) }
        guard key.count == 1, let c = key.first, let code = letters[c] else { return nil }
        return Stroke(code: code, text: key, flags: flags, signs: signs + [key.uppercased()])
    }

    /// Combinations that quit, close or throw away. They are never pressed for a film.
    static func isUnsafe(_ s: Stroke) -> Bool {
        guard s.flags.contains(.command) else { return false }
        return ["q", "w", "\u{7F}", "h", "m", "p"].contains(s.text) || (s.flags.contains(.option) && s.code == 53)
    }
}
