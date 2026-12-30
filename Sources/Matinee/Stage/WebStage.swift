import AppKit
import MatineeCore
import WebKit

/// A window nobody sees, which believes it is the one in front. The page in it draws and answers as if the user looked at it.
final class HiddenWindow: NSWindow {
    var acts = true
    override var isKeyWindow: Bool { acts || super.isKeyWindow }
    override var isMainWindow: Bool { acts || super.isMainWindow }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// A website, opened in a clean window of Matinee's own. The user's browser, tabs and bookmarks are not in it.
@MainActor final class WebStage: NSObject, Stage, WKNavigationDelegate, WKUIDelegate {
    let kind = StageKind.site
    let page = CGSize(width: 1200, height: 750)
    let corner = 14.0
    private(set) var name = ""
    private(set) var line = ""
    let start: URL
    let window: HiddenWindow
    let view: WKWebView
    private let world = WKContentWorld.world(name: "matinee")
    private var loads: [CheckedContinuation<Void, Error>] = []
    private var loading = false
    /// The address of the page that is really there. While another one is on its way, `view.url` names that one already.
    private var shown: URL?
    /// The page is on this Mac: a maker's own test server. It counts where the page is now, not only where the film began.
    var isOnThisMac: Bool { [start, shown, view.url].allSatisfy { $0.map { AIAddress.isThisMac($0.absoluteString) } ?? false } }
    /// Said to the agent with its next step: a link led away, a file was offered…
    private(set) var note: String?
    private var foundIcon: CGImage?

    init(_ url: URL) {
        start = url
        let c = WKWebViewConfiguration()
        c.websiteDataStore = Self.shelf
        c.applicationNameForUserAgent = "Version/27.0 Safari/605.1.15"
        c.mediaTypesRequiringUserActionForPlayback = []
        c.suppressesIncrementalRendering = false
        view = WKWebView(frame: CGRect(origin: .zero, size: page), configuration: c)
        window = HiddenWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 750), styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.hasShadow = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hide()
        // Drawing goes on while nobody can see the window, and what the page plays stays silent.
        let occlusion = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if view.responds(to: occlusion) { unsafeBitCast(view.method(for: occlusion), to: (@convention(c) (AnyObject, Selector, Bool) -> Void).self)(view, occlusion, false) }
        // Sharp pictures on every screen: the page always draws two dots for one.
        let sharp = NSSelectorFromString("_setOverrideDeviceScaleFactor:")
        if view.responds(to: sharp) { unsafeBitCast(view.method(for: sharp), to: (@convention(c) (AnyObject, Selector, CGFloat) -> Void).self)(view, sharp, 2) }
        let mute = NSSelectorFromString("_setPageMuted:")
        if view.responds(to: mute) { unsafeBitCast(view.method(for: mute), to: (@convention(c) (AnyObject, Selector, UInt) -> Void).self)(view, mute, 1) }
    }

    /// Asked for its picture by the camera, never seen by people: it is see-through, and lies under the wallpaper.
    private func hide() {
        window.acts = true
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        if let screen = NSScreen.main { window.setFrameOrigin(CGPoint(x: screen.frame.midX - 600, y: screen.frame.midY - 375)) }
        window.orderFrontRegardless()
        window.makeFirstResponder(view)
    }

    /// Hands the page to the user, to sign in by themself. `false` takes it back.
    func hand(over: Bool) {
        if over {
            window.acts = false
            window.styleMask = [.titled, .closable]
            window.title = "Sign in, then go back to Matinee"
            window.hasShadow = true
            window.ignoresMouseEvents = false
            window.level = .normal
            window.alphaValue = 1
            window.center()
            window.makeKeyAndOrderFront(nil)
        } else {
            // Wherever the user went by hand is where the film goes on.
            home = view.url ?? home
            window.styleMask = [.borderless]
            window.hasShadow = false
            window.setContentSize(page)
            hide()
        }
    }

    // MARK: Opening

    /// What websites keep: sign-ins, and things made in them. Test copies keep nothing.
    static let shelf: WKWebsiteDataStore = AppInfo.testHome == nil ? .default() : .nonPersistent()

    /// Throws away what a website kept from the last time, so that a film never starts on old drawings and half-done forms.
    static func forget(_ host: String) async {
        let all = WKWebsiteDataStore.allWebsiteDataTypes(), records = await shelf.dataRecords(ofTypes: all)
        await shelf.removeData(ofTypes: all, for: records.filter { host == $0.displayName || host.hasSuffix("." + $0.displayName) })
    }

    /// Whether two addresses belong to one website: "app.linear.app" and "linear.app".
    static func covers(_ kept: String, _ host: String) -> Bool { host == kept || host.hasSuffix("." + kept) || kept.hasSuffix("." + host) }

    /// The website this film is about: where the first page led to. Only the user leaves it.
    private var home: URL?
    /// Matinee itself is on the way to an address, with all the places that one passes on to.
    private var travels = false

    func open() async throws {
        try await go(start)
        home = view.url ?? start
        let seen = try await look()
        name = Self.name(title: seen.title, site: siteName, host: view.url?.host() ?? start.host() ?? "")
        let host = (view.url?.host() ?? start.host() ?? "").replacingOccurrences(of: "www.", with: "")
        let path = start.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        line = AIAddress.isThisMac(start.absoluteString) ? "" : host + (path.isEmpty || path.count > 24 ? "" : "/" + path)
    }

    private var siteName = ""

    /// "Excalidraw" from "Excalidraw — Collaborative whiteboarding made easy".
    static func name(title: String, site: String, host: String) -> String {
        if !site.isEmpty, site.count < 30 { return site }
        let parts = title.components(separatedBy: CharacterSet(charactersIn: "|–—·:•")).flatMap { $0.components(separatedBy: " - ") }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let bare = host.replacingOccurrences(of: "www.", with: "").split(separator: ".").first.map(String.init) ?? host
        if let same = parts.first(where: { $0.lowercased().replacingOccurrences(of: " ", with: "") == bare.lowercased() }) { return same }
        if let short = parts.first, short.count < 22, parts.count > 1 { return short }
        return bare.isEmpty || bare == "localhost" || bare.allSatisfy({ $0.isNumber }) ? (parts.first.map { String($0.prefix(24)) } ?? "My App") : bare.prefix(1).uppercased() + bare.dropFirst()
    }

    func go(_ url: URL) async throws {
        note = nil
        travels = true
        defer { travels = false }
        loading = true
        view.load(URLRequest(url: url, timeoutInterval: 25))
        try await finished(within: 25)
        await prepare()
    }

    /// Waits for a page that is loading. A page that takes too long is used as far as it came.
    private func finished(within seconds: Double) async throws {
        guard loading else { return }
        let end = Date().addingTimeInterval(seconds)
        while loading, Date() < end { try await Task.sleep(for: .milliseconds(40)) }
        if let failed { self.failed = nil; throw StageError(failed) }
    }

    private var failed: String?

    private func prepare() async {
        try? await Task.sleep(for: .milliseconds(350))
        _ = await script("return M.tidy()")
        try? await Task.sleep(for: .milliseconds(250))
        _ = await script("M.tidy(); return M.hide()")
    }

    func restart() async throws { try await go(start) }
    func close() { view.stopLoading(); window.orderOut(nil); window.close() }

    // MARK: Reading

    @discardableResult private func script(_ body: String, _ arguments: [String: Any] = [:]) async -> JSONValue {
        do {
            let v = try await view.callAsyncJavaScript("\(PageScript.source); const M = window.__matinee; \(body)", arguments: arguments, in: nil, contentWorld: world)
            return JSONValue(any: v)
        } catch { return .null }
    }

    private static func box(_ j: JSONValue?) -> Box {
        Box(x: j?["x"]?.doubleValue ?? 0, y: j?["y"]?.doubleValue ?? 0, w: j?["w"]?.doubleValue ?? 0, h: j?["h"]?.doubleValue ?? 0, radius: j?["r"]?.doubleValue ?? 10)
    }

    private static func thing(_ j: JSONValue, words: Bool = false) -> Thing {
        Thing(ref: j["ref"]?.stringValue ?? "", role: j["role"]?.stringValue ?? "", name: j["name"]?.stringValue ?? "", value: j["value"]?.stringValue ?? "", box: box(j["box"]),
              facts: ElementFacts(json: j["facts"] ?? .object([:])), isWords: words)
    }

    func look() async throws -> Seen {
        if loading { try await finished(within: 15); await prepare() }
        let j = await script("return M.look()")
        guard j != .null else { throw StageError("The page could not be read.") }
        siteName = j["site"]?.stringValue ?? ""
        let heads = (j["heads"]?.arrayValue ?? []).map { Self.thing($0, words: true) }
        var seen = Seen(title: j["title"]?.stringValue ?? "", address: j["address"]?.stringValue ?? "", about: j["about"]?.stringValue ?? "", words: j["words"]?.stringValue ?? "",
                        things: heads + (j["things"]?.arrayValue ?? []).map { Self.thing($0) }, top: j["top"]?.doubleValue ?? 0, height: j["height"]?.doubleValue ?? 0)
        seen.check = BotCheckDetector.detect(PageFacts(title: seen.title, bodyText: seen.words, visibleFrames: (j["frames"]?.arrayValue ?? []).compactMap(\.stringValue), hasCheckWidget: j["widget"]?.boolValue ?? false))
        return seen
    }

    func find(_ ref: String) async throws -> Thing? {
        let j = await script("return M.find(r)", ["r": ref])
        return j == .null ? nil : Self.thing(j)
    }

    /// How far the wheel has to turn until the thing is well in view.
    func way(to ref: String) async -> Double { await script("return M.way(r)", ["r": ref]).doubleValue ?? 0 }
    func jump(to ref: String) async { await script("M.jump(r)", ["r": ref]) }
    /// What has the keyboard.
    func holder() async -> ElementFacts? { let j = await script("return M.holds()"); return j == .null ? nil : ElementFacts(json: j) }
    func at(_ p: CGPoint, meant ref: String?) async throws -> (facts: ElementFacts, same: Bool)? {
        let j = await script("return M.at(x, y, r) || 0", ["x": p.x, "y": p.y, "r": ref ?? ""])
        guard j != .null else { throw StageError("The page cannot be read right now, so nothing is pressed. Use look_around.") }
        guard let f = j["facts"] else { return nil }
        return (ElementFacts(json: f), j["same"]?.boolValue ?? false)
    }
    func risk(of key: Keys.Stroke) -> Risk { .none }
    func takeNote() -> String? { defer { note = nil }; return note }
    func tidy() async { await script("M.tidy(); return M.hide()") }

    var colours: [CSSColor] { get async { (await script("return M.colours()").arrayValue ?? []).compactMap { $0.stringValue.flatMap(CSSColor.parse) } } }

    var icon: CGImage? {
        get async {
            if let foundIcon { return foundIcon }
            var list = (await script("return M.icons()").arrayValue ?? []).compactMap { $0.stringValue.flatMap(URL.init(string:)) }
            if let base = view.url { list += ["/apple-touch-icon.png", "/favicon.ico"].compactMap { URL(string: $0, relativeTo: base)?.absoluteURL } }
            var best: CGImage?
            for url in list.prefix(6) where ["http", "https", "data"].contains(url.scheme ?? "") {
                guard let (data, answer) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 6)), (answer as? HTTPURLResponse)?.statusCode ?? 200 == 200, data.count < 3_000_000, let image = NSImage(data: data) else { continue }
                var box = CGRect(x: 0, y: 0, width: 512, height: 512)
                // A drawing (SVG) is made as large as needed, a picture is taken as large as it is.
                let vector = image.representations.contains { !($0 is NSBitmapImageRep) }, size = image.representations.map(\.pixelsWide).max() ?? 0
                if !vector { box.size = CGSize(width: size, height: size) }
                guard let made = image.cgImage(forProposedRect: &box, context: nil, hints: vector ? [.interpolation: NSImageInterpolation.high.rawValue] : nil) else { continue }
                if vector || made.width >= 120 { best = made; break }
                if made.width > (best?.width ?? 0) { best = made }
            }
            foundIcon = best.flatMap(IconShape.rounded)
            return foundIcon
        }
    }

    // MARK: Filming

    func film(with camera: Recorder) async throws -> CGSize {
        let pixels = CGSize(width: page.width * 2, height: page.height * 2)
        try await camera.start(view, pixels: pixels)
        return pixels
    }

    // MARK: Hands

    private func event(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 0) -> NSEvent? {
        let local = view.isFlipped ? p : CGPoint(x: p.x, y: view.bounds.height - p.y)
        return NSEvent.mouseEvent(with: type, location: view.convert(local, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                  context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseDown || type == .leftMouseDragged ? 1 : 0)
    }

    func hover(at p: CGPoint) {
        guard let e = event(.mouseMoved, p) else { return }
        // The page hears of a moving pointer from whoever watches the view for it, not from the view itself.
        let move = #selector(NSResponder.mouseMoved(with:)), watchers = view.trackingAreas.compactMap { $0.owner as? NSObject }.filter { $0 !== view && $0.responds(to: move) }
        if let one = watchers.first { one.perform(move, with: e) } else { view.mouseMoved(with: e) }
    }

    func press(_ thing: Thing, at p: CGPoint) async throws {
        window.makeFirstResponder(view)
        guard let down = event(.leftMouseDown, p, clicks: 1), let up = event(.leftMouseUp, p, clicks: 1) else { return }
        view.mouseDown(with: down)
        try? await Task.sleep(for: .milliseconds(50))
        view.mouseUp(with: up)
    }

    func drag(_ path: [CGPoint], for length: Double) async throws {
        guard let first = path.first, let last = path.last, let down = event(.leftMouseDown, first, clicks: 1) else { return }
        window.makeFirstResponder(view)
        view.mouseDown(with: down)
        let start = CACurrentMediaTime()
        while true {
            let t = (CACurrentMediaTime() - start) / length
            if t >= 1 { break }
            if let e = event(.leftMouseDragged, Motion.along(path, Motion.ease(t)), clicks: 1) { view.mouseDragged(with: e) }
            // Stopped half-way: the button is let go where it is, and nothing more happens.
            do { try await Task.sleep(for: .milliseconds(8)) } catch { if let up = event(.leftMouseUp, Motion.along(path, Motion.ease(t)), clicks: 1) { view.mouseUp(with: up) }; throw error }
        }
        if let e = event(.leftMouseDragged, last, clicks: 1) { view.mouseDragged(with: e) }
        if let up = event(.leftMouseUp, last, clicks: 1) { view.mouseUp(with: up) }
    }

    func insert(_ text: String) throws {
        guard let client = view as? NSTextInputClient else { throw StageError("This page cannot take typed text.") }
        window.makeFirstResponder(view)
        client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func empty() async throws { if await script("return M.empty()").boolValue == true { try keys("backspace") } }

    func keys(_ combination: String) throws {
        guard let k = Keys.parse(combination) else { throw StageError("Unknown key: \(combination)") }
        window.makeFirstResponder(view)
        var flags = k.flags
        if k.text.unicodeScalars.first.map({ $0.value >= 0xF700 }) == true { flags.formUnion([.function, .numericPad]) }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                           characters: k.text, charactersIgnoringModifiers: k.text, isARepeat: false, keyCode: k.code) else { continue }
            if type == .keyDown { if k.flags.contains(.command), view.performKeyEquivalent(with: e) { continue }; view.keyDown(with: e) } else { view.keyUp(with: e) }
        }
    }

    func readyToScroll() async -> CGPoint? { nil }

    func wheel(_ dy: Double, at p: CGPoint) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(clamp((-dy).rounded(), -20_000, 20_000)), wheel2: 0, wheel3: 0) else { return }
        // The place is taken from the event on the screen, counted from the top of the first screen.
        let onScreen = window.convertPoint(toScreen: view.convert(view.isFlipped ? p : CGPoint(x: p.x, y: view.bounds.height - p.y), to: nil)), top = NSScreen.screens.first?.frame.maxY ?? 0
        e.location = CGPoint(x: onScreen.x, y: top - onScreen.y)
        if let made = NSEvent(cgEvent: e) { view.scrollWheel(with: made) }
    }

    // MARK: Where the page may go

    private func sameSite(_ a: URL?, _ b: URL?) -> Bool {
        guard let x = a?.host()?.lowercased(), let y = b?.host()?.lowercased() else { return a?.scheme == b?.scheme }
        if x == y { return true }
        func end(_ h: String) -> String { let p = h.split(separator: "."); let n = p.count > 2 && p[p.count - 2].count <= 3 && p[p.count - 1].count == 2 ? 3 : 2; return p.suffix(n).joined(separator: ".") }
        return end(x) == end(y)
    }

    /// Set while the user signs in by themself: sign-in pages of other companies are fine then.
    var roams = false

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, action.targetFrame?.isMainFrame ?? true else { return .allow }
        if action.shouldPerformDownload { note = "That would download a file. It was not followed."; return .cancel }
        guard ["http", "https", "about", "blob", "data", "file"].contains(url.scheme ?? "") else { note = "That link opens another app. It was not followed."; return .cancel }
        // Links, forms and the page's own scripts alike. Compared with the site it began with, so it cannot walk away in small steps.
        if !roams, !travels, let home, ["http", "https", "file"].contains(url.scheme ?? ""), !sameSite(url, home) {
            note = "That link leads to another site (\(url.host() ?? "")). It was not followed: the film stays with this one."
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.canShowMIMEType { return .allow }
        note = "That is a file to download. It was not opened."
        return .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { loading = true; failed = nil }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { shown = webView.url }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loading = false }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { end(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { end(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { loading = false; failed = "The page stopped working." }

    private func end(_ error: any Error) {
        loading = false
        let e = error as NSError
        // Left for another page, or stopped by the rules above: nothing is wrong.
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        failed = e.code == NSURLErrorCannotFindHost ? "No site answers at \(start.host() ?? start.absoluteString)." : e.localizedDescription
    }

    /// A new window: opened in the same one, when it belongs to the site.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { if roams || sameSite(url, home ?? view.url) { view.load(action.request) } else { note = "That link leads to another site (\(url.host() ?? "")). It was not followed." } }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async { note = "The page said: \(message.prefix(160))" }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool { note = "The page asked: \(message.prefix(160)). It was told no."; return false }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? { nil }
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
}

/// Website icons are often bare squares. On the last card they get the shape of an app's icon.
enum IconShape {
    static func rounded(_ image: CGImage) -> CGImage? {
        let side = 512, c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        let all = CGRect(x: 0, y: 0, width: side, height: side)
        // A picture with see-through corners has a shape of its own.
        c.draw(image, in: all)
        guard let bytes = c.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        let row = c.bytesPerRow, clear = [0, (side - 1) * 4, row * (side - 1), row * (side - 1) + (side - 1) * 4].allSatisfy { bytes[$0 + 3] < 40 }
        if clear { return c.makeImage() }
        guard let whole = c.makeImage() else { return image }
        c.clear(all)
        c.addPath(CGPath(roundedRect: all, cornerWidth: 115, cornerHeight: 115, transform: nil)); c.clip()
        c.draw(whole, in: all)
        return c.makeImage()
    }
}
