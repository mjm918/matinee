import AppKit
import ApplicationServices
import MatineeCore
import ScreenCaptureKit

/// The permissions macOS asks for before an app may be filmed and used. Websites need none of this.
enum Permission {
    static var canSee: Bool { CGPreflightScreenCaptureAccess() }
    static var canTouch: Bool { AXIsProcessTrusted() }
    static var all: Bool { canSee && canTouch }
    static func askToSee() { if !CGRequestScreenCaptureAccess() { open("Privacy_ScreenCapture") } }
    static func askToTouch() {
        let ask = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(ask) { open("Privacy_Accessibility") }
    }
    private static func open(_ pane: String) { if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) } }
}

/// One thing of another app, as macOS describes it to screen readers.
private struct Part: @unchecked Sendable {
    let element: AXUIElement
    init(_ e: AXUIElement) { element = e; AXUIElementSetMessagingTimeout(e, 1.2) }

    func value(_ name: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(element, name as CFString, &v) == .success ? v : nil }
    func text(_ name: String) -> String { (value(name) as? String ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }
    func part(_ name: String) -> Part? { value(name).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? Part($0 as! AXUIElement) : nil } }
    func parts(_ name: String) -> [Part] { (value(name) as? [AXUIElement] ?? []).map(Part.init) }
    func set(_ name: String, _ v: CFTypeRef) -> Bool { AXUIElementSetAttributeValue(element, name as CFString, v) == .success }
    func can(_ name: String) -> Bool { var b: DarwinBoolean = false; return AXUIElementIsAttributeSettable(element, name as CFString, &b) == .success && b.boolValue }
    var actions: [String] { var a: CFArray?; return AXUIElementCopyActionNames(element, &a) == .success ? a as? [String] ?? [] : [] }
    @discardableResult func perform(_ action: String) -> AXError { AXUIElementPerformAction(element, action as CFString) }

    var frame: CGRect? {
        guard let p = value("AXPosition"), let s = value("AXSize"), CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var at = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &at), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: at, size: size)
    }
    func move(to p: CGPoint) { var p = p; if let v = AXValueCreate(.cgPoint, &p) { _ = set("AXPosition", v) } }
    func resize(to s: CGSize) { var s = s; if let v = AXValueCreate(.cgSize, &s) { _ = set("AXSize", v) } }

    /// The number the window server knows a window by.
    /// The deepest thing at a place on the screen.
    func under(_ p: CGPoint) -> Part? { var e: AXUIElement?; return AXUIElementCopyElementAtPosition(element, Float(p.x), Float(p.y), &e) == .success ? e.map(Part.init) : nil }

    var windowID: CGWindowID? {
        typealias Get = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        var id: CGWindowID = 0
        return unsafeBitCast(f, to: Get.self)(element, &id) == .success && id != 0 ? id : nil
    }
}

/// A Mac app, filmed where it runs. In a browser only the page is filmed, not the tabs and the address.
@MainActor final class AppStage: Stage {
    let kind: StageKind
    private(set) var name: String
    private(set) var line = "For Mac"
    private(set) var page = CGSize(width: 1200, height: 750)
    var corner = 16.0
    private let url: URL
    private let link: URL?
    /// The app is a web browser: the user is signed in to things there.
    let isBrowser: Bool
    private var app: NSRunningApplication?
    private var root: Part?, window: Part?
    private var before: CGRect?
    /// The filmed part on the screen, in points from the top left of the first screen.
    private var frame = CGRect.zero
    private var scale = 1.0
    private var known: [String: (part: Part, thing: Thing, web: Bool)] = [:]
    private var next = 0

    /// `link`: opened in this app, which is a browser then.
    init(app url: URL, link: URL? = nil) {
        self.url = url
        self.link = link
        kind = link == nil ? .app : .browser
        isBrowser = link != nil || PrivateApps.isBrowser(url)
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        if let link { line = (link.host() ?? "").replacingOccurrences(of: "www.", with: ""); name = WebStage.name(title: "", site: "", host: link.host() ?? "") }
    }

    /// Finds an app by the name people call it.
    static func find(_ name: String) -> URL? {
        let wanted = name.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return nil }
        if name.hasPrefix("/"), name.hasSuffix(".app"), FileManager.default.fileExists(atPath: name) { return URL(fileURLWithPath: name) }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) { return url }
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.lowercased() == wanted && $0.activationPolicy == .regular }) { return running.bundleURL }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var near: URL?
        for folder in ["/Applications", "\(home)/Applications", "/System/Applications", "/Applications/Utilities", "/System/Applications/Utilities"] {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                let path = "\(folder)/\(file)"
                if file.hasSuffix(".app") {
                    let own = file.dropLast(4).lowercased(), shown = FileManager.default.displayName(atPath: path).lowercased().replacingOccurrences(of: ".app", with: "")
                    if own == wanted || shown == wanted { return URL(fileURLWithPath: path) }
                    if near == nil, own.hasPrefix(wanted) || shown.hasPrefix(wanted) { near = URL(fileURLWithPath: path) }
                }
            }
        }
        return near
    }

    static func defaultBrowser() -> URL? { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) }

    var icon: CGImage? {
        get async {
            if kind == .browser { return nil }
            var box = CGRect(x: 0, y: 0, width: 512, height: 512)
            return NSWorkspace.shared.icon(forFile: url.path).cgImage(forProposedRect: &box, context: nil, hints: nil)
        }
    }

    var colours: [CSSColor] { get async { await icon.map(IconColours.of) ?? [] } }

    // MARK: Opening

    func open(beside own: NSWindow?) async throws {
        if Recorder.screenIsOff { throw StageError("The screen is off or locked. An app can only be filmed while its window can be seen.") }
        guard Permission.all else { throw StageError("macOS has to allow Matinee to see and use apps first.") }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        c.addsToRecentItems = false
        app = if let link { try await NSWorkspace.shared.open([link], withApplicationAt: url, configuration: c) } else { try await NSWorkspace.shared.openApplication(at: url, configuration: c) }
        guard let app else { throw StageError("\(name) did not open.") }
        let root = Part(AXUIElementCreateApplication(app.processIdentifier))
        self.root = root
        // Apps built on a web engine only describe themselves when asked to.
        _ = root.set("AXManualAccessibility", kCFBooleanTrue)
        if kind == .browser { _ = root.set("AXEnhancedUserInterface", kCFBooleanTrue) }
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(150))
            let all = root.parts("AXWindows").filter { $0.text("AXSubrole") == "AXStandardWindow" && ($0.frame?.width ?? 0) > 160 }
            if let w = root.part("AXFocusedWindow").flatMap({ f in all.first { CFEqual($0.element, f.element) } }) ?? all.first { window = w; break }
        }
        guard let window else { throw StageError("\(name) shows no window to film.") }
        before = window.frame
        if window.value("AXFullScreen") as? Bool == true { _ = window.set("AXFullScreen", kCFBooleanFalse); try await Task.sleep(for: .seconds(1.2)) }
        place(window, beside: own)
        try await Task.sleep(for: .milliseconds(kind == .browser ? 1800 : 500))
        try measure()
    }

    /// Gives the window the size of a film page, where a little of it stays in sight: a window nobody can see stops drawing.
    private func place(_ window: Part, beside own: NSWindow?) {
        guard let old = window.frame, let screen = (own?.screen ?? NSScreen.main), let first = NSScreen.screens.first else { return }
        let area = CGRect(x: screen.visibleFrame.minX, y: first.frame.maxY - screen.visibleFrame.maxY, width: screen.visibleFrame.width, height: screen.visibleFrame.height)
        if window.can("AXSize") {
            let extra = kind == .browser ? 90.0 : 0
            window.resize(to: CGSize(width: min(max(old.width, 1100), 1200, area.width), height: min(max(old.height, 690), 750 + extra, area.height)))
        }
        guard let now = window.frame, let own else { return }
        let mine = CGRect(x: own.frame.minX, y: first.frame.maxY - own.frame.maxY, width: own.frame.width, height: own.frame.height)
        // To the side where it sticks out the most.
        let x = area.maxX - mine.maxX > mine.minX - area.minX ? area.maxX - now.width : area.minX, y = area.maxY - now.height
        window.move(to: CGPoint(x: x, y: y))
    }

    private func measure() throws {
        guard var f = window?.frame else { throw StageError("The window of \(name) is gone.") }
        if kind == .browser, let window, let web = Self.web(in: window), let w = web.frame { f = w.intersection(f) }
        frame = f
        scale = min(1200 / f.width, 750 / f.height, 1.5)
        page = CGSize(width: f.width * scale, height: f.height * scale)
        if kind == .browser { corner = 14 }
    }

    private nonisolated static func web(in window: Part) -> Part? {
        var line = [window], n = 0
        while !line.isEmpty, n < 900 { let p = line.removeFirst(); n += 1; if p.text("AXRole") == "AXWebArea" { return p }; line += p.parts("AXChildren") }
        return nil
    }

    func film(with camera: Recorder) async throws -> CGSize {
        let c = try await capture()
        try await camera.start(c)
        return c.pixels
    }

    private func capture() async throws -> (filter: SCContentFilter, part: CGRect?, pixels: CGSize) {
        guard let id = window?.windowID, let whole = window?.frame else { throw StageError("The window of \(name) could not be found.") }
        for _ in 0..<20 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            if let w = content.windows.first(where: { $0.windowID == id }) {
                let part = kind == .browser ? CGRect(x: frame.minX - whole.minX, y: frame.minY - whole.minY, width: frame.width, height: frame.height) : nil
                let k = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
                return (SCContentFilter(desktopIndependentWindow: w), part, CGSize(width: frame.width * k, height: frame.height * k))
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw StageError("The window of \(name) could not be filmed.")
    }

    func restart() async throws {
        app?.activate()
        try? keys("escape")
        try await Task.sleep(for: .milliseconds(300))
        if kind == .browser { try measure() }
    }

    /// Nothing is typed or pressed any more once the film is over. Only a button that is still down is let go.
    private var over = false

    func close() { over = true; if let before, let window { window.resize(to: before.size); window.move(to: before.origin) } }

    // MARK: Reading

    private func film(_ r: CGRect) -> Box { Box(x: (r.minX - frame.minX) * scale, y: (r.minY - frame.minY) * scale, w: r.width * scale, h: r.height * scale, radius: min(12, min(r.width, r.height) * scale / 2)) }
    private func screen(_ p: CGPoint) -> CGPoint { CGPoint(x: frame.minX + p.x / scale, y: frame.minY + p.y / scale) }

    private struct Read: @unchecked Sendable { var part: Part, role: String, name: String, value: String, frame: CGRect, words: Bool, type: String, search: Bool, web: Bool }

    private nonisolated static func role(_ ax: String, _ sub: String) -> String? {
        if sub == "AXSearchField" { return "search field" }
        if ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains(sub) { return nil }
        return ["AXButton": "button", "AXMenuButton": "menu", "AXPopUpButton": "menu", "AXCheckBox": sub == "AXSwitch" ? "switch" : "checkbox", "AXRadioButton": sub == "AXTabButton" ? "tab" : "radio", "AXTextField": "field", "AXTextArea": "field",
                "AXComboBox": "field", "AXLink": "link", "AXSlider": "slider", "AXDisclosureTriangle": "button", "AXRow": "row", "AXCell": "cell", "AXIncrementor": "stepper", "AXColorWell": "colour", "AXMenuItem": "menu item", "AXSegmentedControl": "tabs"][ax]
    }

    private nonisolated static func words(in part: Part, _ left: Int = 24) -> String {
        var line = [part], out: [String] = [], n = 0
        while !line.isEmpty, n < left { let p = line.removeFirst(); n += 1; if p.text("AXRole") == "AXStaticText" { let t = p.text("AXValue"); if !t.isEmpty { out.append(t) } }; line = p.parts("AXChildren") + line }
        return out.prefix(4).joined(separator: ", ")
    }

    private nonisolated static func read(_ roots: [Part], in area: CGRect) -> [Read] {
        var out: [Read] = [], line = roots.map { ($0, 0, $0.text("AXRole") == "AXWebArea") }, n = 0
        let end = Date().addingTimeInterval(3.5)
        while !line.isEmpty, n < 2600, out.count < 420, Date() < end {
            let (p, depth, inside) = line.removeFirst()
            n += 1
            let ax = p.text("AXRole"), sub = p.text("AXSubrole"), web = inside || ax == "AXWebArea"
            guard let f = p.frame, f.width > 3, f.height > 3 else { if depth < 40 { line = p.parts("AXChildren").map { ($0, depth + 1, web) } + line }; continue }
            if ax == "AXStaticText" || ax == "AXHeading" {
                let t = p.text("AXValue").isEmpty ? p.text("AXTitle") : p.text("AXValue")
                if !t.isEmpty, area.intersects(f) { out.append(Read(part: p, role: "text", name: String(t.prefix(140)), value: "", frame: f, words: true, type: "", search: false, web: web)) }
                continue
            }
            if let role = role(ax, sub) {
                var name = p.text("AXTitle")
                if name.isEmpty { name = p.text("AXDescription") }
                if name.isEmpty, let label = p.part("AXTitleUIElement") { name = label.text("AXValue") }
                if name.isEmpty { name = p.text("AXPlaceholderValue") }
                if name.isEmpty, role != "field" { name = words(in: p) }
                if name.isEmpty { name = p.text("AXHelp") }
                if name.isEmpty, role == "field" || role == "search field" { name = role }
                let secret = sub == "AXSecureTextField", v = p.value("AXValue")
                let value = secret ? "" : (v as? String).map { String($0.prefix(60)).replacingOccurrences(of: "\n", with: " ") } ?? (v as? NSNumber).map { role == "checkbox" || role == "switch" || role == "radio" || role == "tab" ? ($0.intValue == 1 ? "on" : "off") : $0.stringValue } ?? ""
                if !name.isEmpty, area.intersects(f) { out.append(Read(part: p, role: role, name: String(name.prefix(90)), value: value, frame: f, words: false, type: secret ? "password" : "", search: role == "search field", web: web)) }
                if role != "row", role != "cell", role != "field" || ax != "AXTextArea" { if ["button", "menu", "checkbox", "switch", "radio", "tab"].contains(role) { continue } }
            }
            if depth < 40 { line = p.parts("AXChildren").map { ($0, depth + 1, web) } + line }
        }
        return out
    }

    /// What the menus offer that has a key of its own.
    private nonisolated static func shortcuts(_ root: Part) -> [String] {
        guard let bar = root.part("AXMenuBar") else { return [] }
        var out: [String] = []
        for menu in bar.parts("AXChildren").dropFirst(2).prefix(8) {
            for item in menu.parts("AXChildren").first?.parts("AXChildren").prefix(24) ?? [] {
                let key = item.text("AXMenuItemCmdChar"), name = item.text("AXTitle")
                guard !key.isEmpty, !name.isEmpty, item.value("AXEnabled") as? Bool != false else { continue }
                let m = (item.value("AXMenuItemCmdModifiers") as? NSNumber)?.intValue ?? 0
                out.append("\(menu.text("AXTitle")) › \(name): \(m & 8 == 0 ? "cmd+" : "")\(m & 1 != 0 ? "shift+" : "")\(m & 2 != 0 ? "option+" : "")\(m & 4 != 0 ? "control+" : "")\(key.lowercased())")
                if out.count > 60 { return out }
            }
        }
        return out
    }

    private var menus: [String]?

    func look() async throws -> Seen {
        guard let root, let window else { throw StageError("\(name) is not open.") }
        try measure()
        let area = frame, onlyPage = kind == .browser
        let wantMenus = menus == nil && !onlyPage
        let (read, keys) = await Task.detached { () -> ([Read], [String]?) in
            var roots = onlyPage ? [Self.web(in: window) ?? window] : [window]
            // Sheets and open menus come first.
            if !onlyPage { roots = window.parts("AXSheets") + roots; if let f = root.part("AXFocusedUIElement"), f.text("AXRole") == "AXMenu" { roots.insert(f, at: 0) } }
            return (Self.read(roots, in: area), wantMenus ? Self.shortcuts(root) : nil)
        }.value
        if let keys { menus = keys }
        known = known.filter { $0.value.thing.isWords == false }
        var things: [Thing] = []
        for r in read {
            let same = known.first { CFEqual($0.value.part.element, r.part.element) }?.key
            if same == nil { next += 1 }
            let ref = same ?? "a\(next)"
            let f = ElementFacts(role: r.role, name: r.name, tag: r.role.contains("field") ? "input" : "button", type: r.type, formIsSearch: r.search, editable: r.role.contains("field"), hint: r.role.contains("field") ? r.name : "")
            let t = Thing(ref: ref, role: r.role, name: r.name, value: r.value, box: film(r.frame), facts: f, isWords: r.words)
            if !r.words { known[ref] = (r.part, t, r.web) }
            things.append(t)
        }
        var seen = Seen(title: window.text("AXTitle"), address: "", about: Bundle(url: url).flatMap { $0.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String } ?? "", words: "", things: things, top: 0, height: page.height)
        if let menus, !menus.isEmpty { seen.words = "Keys you can press:\n" + menus.joined(separator: "\n") }
        if onlyPage { seen.address = link?.absoluteString ?? "" }
        return seen
    }

    func find(_ ref: String) async throws -> Thing? {
        guard let k = known[ref], var f = k.part.frame else { return nil }
        try measure()
        if !frame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: f.midX, y: f.midY)) {
            k.part.perform("AXScrollToVisible")
            try await Task.sleep(for: .milliseconds(350))
            f = k.part.frame ?? f
        }
        var t = k.thing
        t.box = film(f)
        // What it is called now, not what it was called when it was last looked at. What cannot be read any more is gone.
        if !t.isWords { guard let now = facts(k.part) else { return nil }; t.facts = now }
        return t
    }

    // MARK: What would happen

    private func facts(_ part: Part) -> ElementFacts? {
        let ax = part.text("AXRole"), sub = part.text("AXSubrole")
        guard let role = Self.role(ax, sub) else { return nil }
        let field = role.contains("field")
        var name = part.text("AXTitle")
        if name.isEmpty { name = part.text("AXDescription") }
        if name.isEmpty, let label = part.part("AXTitleUIElement") { name = label.text("AXValue") }
        if name.isEmpty { name = part.text("AXPlaceholderValue") }
        if name.isEmpty, !field { name = Self.words(in: part) }
        if name.isEmpty { name = part.text("AXHelp") }
        return ElementFacts(role: role, name: String(name.prefix(90)), tag: field ? "input" : role == "link" ? "a" : "button", type: sub == "AXSecureTextField" ? "password" : "", formIsSearch: role == "search field", editable: field,
                            hint: field ? [name, part.text("AXPlaceholderValue"), part.text("AXIdentifier"), part.text("AXHelp")].joined(separator: " ") : "", beside: field ? buttons(beside: part, named: name) : "")
    }

    /// Names of the buttons right beside a field, as they were last read. A page under a search bar that floats over it does not belong to the bar.
    private func buttons(beside field: Part, named name: String) -> String {
        guard let f = field.frame else { return "" }
        let web = known.values.first { CFEqual($0.part.element, field.element) }?.web ?? inWeb(field)
        return RiskRules.beside(film(f), named: name, buttons: known.values.filter { ($0.thing.role == "button" || $0.thing.role == "link") && $0.web == web }.map { ($0.thing.name, $0.thing.box) })
    }
    private func inWeb(_ part: Part) -> Bool {
        var p = part
        for _ in 0..<40 { if p.text("AXRole") == "AXWebArea" { return true }; guard let up = p.part("AXParent") else { return false }; p = up }
        return false
    }

    /// Typed words can become commands for this Mac here.
    var runsCommands: Bool { PrivateApps.runsCommands(app?.bundleIdentifier ?? Bundle(url: url)?.bundleIdentifier ?? "") }

    func at(_ p: CGPoint, meant ref: String?) async throws -> (facts: ElementFacts, same: Bool)? {
        let meant = ref.flatMap { known[$0] }
        // Pressed by its own action, or given the keyboard directly: the place does not matter, but what it is called by now does.
        if let meant, meant.thing.role.contains("field") ? meant.part.can("AXFocused") : meant.part.actions.contains("AXPress") {
            guard let now = facts(meant.part) else { throw StageError("“\(meant.thing.name)” cannot be read any more, so it is not pressed. Use look_around.") }
            // A field only gets the keyboard. Nothing is pressed.
            if meant.thing.role.contains("field"), now.takesText || now.isSecretField { return nil }
            return (now, true)
        }
        guard var part = root?.under(screen(p)) else { return nil }
        var found: ElementFacts?, same = meant == nil
        for _ in 0..<8 {
            if let meant, CFEqual(part.element, meant.part.element) { same = true }
            if found == nil { found = facts(part) }
            guard let up = part.part("AXParent") else { break }
            part = up
        }
        return (found ?? ElementFacts(), same)
    }

    func holder() async -> ElementFacts? {
        let focused = root?.part("AXFocusedUIElement")
        if let focused, let f = facts(focused) { return f }
        // Some apps name only the window or the page, while a field in them has the keyboard and says so itself.
        let own = { (p: Part) in p.value("AXFocused") as? Bool == true }
        if let window, let field = known.values.first(where: { $0.thing.role.contains("field") && own($0.part) })?.part ?? Self.field(in: [window] + (root?.parts("AXWindows") ?? []), where: own) { return facts(field) }
        guard let part = focused else { return nil }
        let ax = part.text("AXRole")
        return ax == "AXWindow" || ax == "AXWebArea" || ax == "AXApplication" ? nil : ElementFacts(role: ax, name: String(part.text("AXTitle").prefix(90)), tag: "part")
    }

    /// The first text field that fits, looked for in what lies on top first.
    private nonisolated static func field(in roots: [Part], where fits: (Part) -> Bool) -> Part? {
        var line = roots, n = 0
        let end = Date().addingTimeInterval(0.4)
        while !line.isEmpty, n < 900, Date() < end {
            let p = line.removeFirst(), ax = p.text("AXRole")
            n += 1
            if role(ax, p.text("AXSubrole"))?.contains("field") == true, fits(p) { return p }
            if ax != "AXWebArea" { line += p.parts("AXChildren").reversed() }
        }
        return nil
    }

    func risk(of key: Keys.Stroke) -> Risk {
        if runsCommands, RiskRules.runs(key: key.text, control: key.flags.contains(.control), command: key.flags.contains(.command)) { return .needsUser("This can run a command on this Mac.") }
        if RiskRules.isEnter(key.text, control: key.flags.contains(.control)) {
            // Enter presses the window's main button, wherever the keyboard is.
            let front = window?.parts("AXSheets").first ?? window
            if let main = front?.part("AXDefaultButton") { return RiskRules.assess(.click, on: ElementFacts(name: main.text("AXTitle"), tag: "button")) }
        }
        guard !key.flags.intersection([.command, .control]).isEmpty, let root, let bar = root.part("AXMenuBar") else { return .none }
        let want = (key.flags.contains(.shift) ? 1 : 0) | (key.flags.contains(.option) ? 2 : 0) | (key.flags.contains(.control) ? 4 : 0) | (key.flags.contains(.command) ? 0 : 8)
        for menu in bar.parts("AXChildren").prefix(14) {
            var line = menu.parts("AXChildren"), n = 0
            while !line.isEmpty, n < 160 {
                let item = line.removeFirst(); n += 1
                if item.text("AXMenuItemCmdChar").lowercased() == key.text.lowercased(), (item.value("AXMenuItemCmdModifiers") as? NSNumber)?.intValue ?? 0 == want {
                    let name = item.text("AXTitle")
                    return runsCommands && RiskRules.runs(name) ? .needsUser("This can run a command on this Mac.") : RiskRules.menu(name)
                }
                line += item.parts("AXChildren")
            }
        }
        return .none
    }

    // MARK: Hands

    /// Brings the app and its window to the front: what is not in front gives its first press away.
    private func front() async {
        if app?.isActive == true, root?.part("AXMainWindow").map({ a in window.map { CFEqual(a.element, $0.element) } ?? false }) ?? true { return }
        app?.activate()
        if let window { window.perform("AXRaise"); _ = window.set("AXMain", kCFBooleanTrue) }
        _ = root?.set("AXFrontmost", kCFBooleanTrue)
        for _ in 0..<12 where app?.isActive == false { try? await Task.sleep(for: .milliseconds(25)) }
    }

    /// Sends an event to the app. Clicks and scrolls carry the window's number and the place inside it: without them the app does
    /// not know which of its windows is meant, and drops them.
    private func post(_ e: CGEvent?) {
        guard let e, let app, !over || e.type == .leftMouseUp else { return }
        if e.type == .keyDown || e.type == .keyUp {
            // Keys go to whichever of its windows has the keyboard.
            if let id = window?.windowID { for field in [91, 92] { if let f = CGEventField(rawValue: UInt32(field)) { e.setIntegerValueField(f, value: Int64(id)) } } }
        } else if let to = window(under: e.location, held: e.type == .leftMouseDragged || e.type == .leftMouseUp) {
            for field in [51, 91, 92] { if let f = CGEventField(rawValue: UInt32(field)) { e.setIntegerValueField(f, value: Int64(to.id)) } }
            Self.setPlace?(e, CGPoint(x: e.location.x - to.frame.minX, y: e.location.y - to.frame.minY))
        }
        e.postToPid(app.processIdentifier)
    }

    /// The app's window at a point: a sheet or a panel can lie over the main one. A drag stays with the window it began in.
    private func window(under p: CGPoint, held: Bool) -> (id: CGWindowID, frame: CGRect)? {
        if let aimed, held || (aimed.frame.contains(p) && CACurrentMediaTime() - aimed.at < 0.4) { return (aimed.id, aimed.frame) }
        guard let app else { return nil }
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in all where (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier && (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0.05 {
            guard let id = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value, let b = w[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: b), f.contains(p) else { continue }
            aimed = (id, f, CACurrentMediaTime())
            return (id, f)
        }
        return window.flatMap { w in w.windowID.flatMap { id in w.frame.map { (id, $0) } } }
    }
    private var aimed: (id: CGWindowID, frame: CGRect, at: Double)?

    private static let setPlace: (@convention(c) (CGEvent, CGPoint) -> Void)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation").map { unsafeBitCast($0, to: (@convention(c) (CGEvent, CGPoint) -> Void).self) }

    private func mouse(_ type: CGEventType, _ p: CGPoint, clicks: Int64 = 1) {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: screen(p), mouseButton: .left)
        e?.setIntegerValueField(.mouseEventClickState, value: clicks)
        post(e)
    }

    func hover(at p: CGPoint) {}

    func press(_ thing: Thing, at p: CGPoint) async throws {
        await front()
        guard let part = known[thing.ref]?.part else { throw StageError("It is gone.") }
        if thing.role.contains("field") {
            if !part.set("AXFocused", kCFBooleanTrue) { mouse(.leftMouseDown, p); try? await Task.sleep(for: .milliseconds(40)); mouse(.leftMouseUp, p) }
            return
        }
        if thing.role == "row" || thing.role == "cell" {
            let row = thing.role == "row" ? part : part.part("AXParent") ?? part
            if row.can("AXSelected"), row.set("AXSelected", kCFBooleanTrue) { return }
        }
        let actions = part.actions
        if actions.contains("AXPress") {
            // A menu answers only once it is closed again: nobody waits for that.
            Task.detached { part.perform("AXPress") }
            return
        }
        mouse(.leftMouseDown, p)
        try? await Task.sleep(for: .milliseconds(50))
        mouse(.leftMouseUp, p)
    }

    func drag(_ path: [CGPoint], for length: Double) async throws {
        guard let first = path.first, let last = path.last else { return }
        await front()
        mouse(.mouseMoved, first)
        mouse(.leftMouseDown, first)
        let start = CACurrentMediaTime()
        while true {
            let t = (CACurrentMediaTime() - start) / length
            if t >= 1 { break }
            mouse(.leftMouseDragged, Motion.along(path, Motion.ease(t)))
            do { if over { throw CancellationError() }; try await Task.sleep(for: .milliseconds(8)) } catch { mouse(.leftMouseUp, Motion.along(path, Motion.ease(t))); throw error }
        }
        mouse(.leftMouseDragged, last)
        mouse(.leftMouseUp, last)
    }

    func insert(_ text: String) throws {
        for type in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: type), units = Array(text.utf16)
            e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            post(e)
        }
    }

    func empty() async throws { try keys("cmd+a"); try? await Task.sleep(for: .milliseconds(60)); try keys("backspace") }

    func keys(_ combination: String) throws {
        guard let k = Keys.parse(combination) else { throw StageError("Unknown key: \(combination)") }
        if app?.isActive == false { app?.activate() }
        var flags: CGEventFlags = []
        if k.flags.contains(.command) { flags.insert(.maskCommand) }
        if k.flags.contains(.shift) { flags.insert(.maskShift) }
        if k.flags.contains(.option) { flags.insert(.maskAlternate) }
        if k.flags.contains(.control) { flags.insert(.maskControl) }
        for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: k.code, keyDown: down); e?.flags = flags; post(e) }
    }

    func readyToScroll() async -> CGPoint? {
        await front()
        guard let window else { return nil }
        let area = frame
        let best = await Task.detached { () -> CGRect? in
            var line = [window], n = 0, best: CGRect?
            let end = Date().addingTimeInterval(0.5)
            while !line.isEmpty, n < 900, Date() < end {
                let p = line.removeFirst(), role = p.text("AXRole")
                n += 1
                if role == "AXScrollArea" || role == "AXWebArea", let f = p.frame?.intersection(area), !f.isNull, f.width > 60, f.height > 60, f.width * f.height > (best.map { $0.width * $0.height } ?? 0) { best = f }
                if role != "AXWebArea" { line += p.parts("AXChildren") }
            }
            return best
        }.value
        return best.map { film($0) }.map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    func wheel(_ dy: Double, at p: CGPoint) {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(clamp((-dy / scale).rounded(), -20_000, 20_000)), wheel2: 0, wheel3: 0)
        e?.location = screen(p)
        post(e)
    }
}

/// The colours an icon is known by, the strongest first.
enum IconColours {
    static func of(_ image: CGImage) -> [CSSColor] {
        let side = 48
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let b = c.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        var bins: [Int: (r: Double, g: Double, b: Double, n: Double)] = [:]
        for i in 0..<side * side where b[i * 4 + 3] > 200 {
            let c = CSSColor(r: Double(b[i * 4]) / 255, g: Double(b[i * 4 + 1]) / 255, b: Double(b[i * 4 + 2]) / 255), h = c.hsb
            guard h.s > 0.25, h.b > 0.25 else { continue }
            let k = Int(h.h * 18) % 18, w = h.s * h.b, o = bins[k] ?? (0, 0, 0, 0)
            bins[k] = (o.r + c.r * w, o.g + c.g * w, o.b + c.b * w, o.n + w)
        }
        return bins.values.sorted { $0.n > $1.n }.prefix(4).map { CSSColor(r: $0.r / $0.n, g: $0.g / $0.n, b: $0.b / $0.n) }
    }
}
