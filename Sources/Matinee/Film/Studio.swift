import AppKit
import MatineeCore
import Observation
import OSLog

/// Where films are made. Everything that happens to a film happens here, whoever asks for it: Matinee's own agent,
/// an agent from outside, or the user in the window.
@MainActor @Observable final class Studio {
    static let shared = Studio()

    enum Phase { case start, work, film }
    struct Card: Identifiable, Equatable {
        enum State { case planned, now, got }
        var id: Int
        var name: String
        var state: State
        var image: CGImage?
        /// How long it is in the film.
        var seconds = 1.0
    }
    struct Idea: Equatable { var say: String, opening: [String] }
    struct Question: Equatable { var ideas: [Idea], filled = 0.0 }
    /// What is being opened, until its first picture is there.
    struct Opening: Equatable { var name: String, app: URL? }
    struct Toast: Equatable { var text: String, id = UUID() }

    private(set) var phase = Phase.start
    private(set) var name = ""
    private(set) var line = ""
    private(set) var saying = ""
    private(set) var cards: [Card] = []
    private(set) var opening: Opening?
    /// The colour of what is being filmed, as soon as it is known. The window takes it on.
    private(set) var colour: CSSColor?
    private(set) var question: Question?
    private(set) var paused = false
    /// The user signs in or finishes something by themself; the agent waits.
    private(set) var handedOver: String?
    /// Who works on the film now. Nil: nobody.
    private(set) var worker: ToolCaller?
    /// A line under the first question: what went wrong the last time.
    var trouble: String?
    var toast: Toast?
    /// Goes up when a shot was just filmed, for the picture that flies into its place.
    private(set) var landed: (card: Int, image: CGImage)?
    var needsPermission = false

    // The film.
    private(set) var film: SavedFilm?
    private(set) var scene: Scene?
    @ObservationIgnored private(set) var reel: Reel?
    @ObservationIgnored let player = ReelPlayer()
    var shape = Shape.wide
    private(set) var playing = false
    /// Goes up at every new cut.
    private(set) var edition = 0
    /// 0…1 while files are written.
    private(set) var saving: Double?
    private(set) var savedFiles: [URL] = []
    @ObservationIgnored private var past: [SavedFilm] = []

    /// Keeps the Mac and its screen awake while a film is made.
    @ObservationIgnored private var awake: (any NSObjectProtocol)?

    // The set.
    @ObservationIgnored private(set) var live: Live?
    @ObservationIgnored private(set) var stage: (any Stage)?
    @ObservationIgnored private var recorder: Recorder?
    @ObservationIgnored private var source = ""
    /// Who wanted the film that Matinee's own agent is making. Nil: the user.
    @ObservationIgnored private var askedBy: ToolCaller?
    /// Apps the user picked themself for this film, and whether that is what the film began with.
    @ObservationIgnored private var handed: Set<String> = []
    @ObservationIgnored private var byUser = false
    @ObservationIgnored private var folder = Store.films
    @ObservationIgnored private var id = ""
    @ObservationIgnored private var icon: CGImage?
    @ObservationIgnored private var tint: CSSColor?
    @ObservationIgnored private var plan = FilmPlan(name: "", line: "", opening: [], post: "", takes: [], width: 1200, height: 750, corner: 14)
    @ObservationIgnored private(set) var looks: [Look] = []
    @ObservationIgnored private(set) var seen = Seen()
    @ObservationIgnored private var rolling: (id: Int, name: String, title: [String], began: Double, steps: [Step], file: String)?
    @ObservationIgnored private var filmed = false
    /// The song Matinee looks for by itself while the film is made, and whether somebody said there shall be none.
    @ObservationIgnored private var tune: Task<Song?, Never>?
    @ObservationIgnored private var quiet = false
    @ObservationIgnored private var job: Task<Void, Never>?
    /// Goes up when a film is started or left. Work that began for another one ends.
    @ObservationIgnored private var run = 0
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private let artist = FilmRenderer()

    private var store: Store { .shared }

    // MARK: Little things

    func say(_ text: String) { if !text.isEmpty { saying = text } }
    func show(_ text: String) { toast = Toast(text: text) }

    /// Before every step: waits while the user has paused, and ends when the film was left.
    private func turn(_ mine: Int) async throws {
        while paused || handedOver != nil, mine == run { try await Task.sleep(for: .milliseconds(80)) }
        try Task.checkCancellation()
        guard mine == run else { throw CancellationError() }
    }

    private func sleep(_ seconds: Double) async throws { if seconds > 0 { try await Task.sleep(for: .seconds(seconds)) } }

    func toggle() {
        switch phase {
        case .start: break
        case .work: paused.toggle(); live?.frozen = paused
        case .film: if player.playing { player.pause() } else { player.play() }; playing = player.playing
        }
    }

    /// The picture of the screen that is drawn next. Called by the window for every one.
    func filmTime(at host: CFTimeInterval) -> Double {
        let t = player.time(at: host)
        if playing != player.playing { playing = player.playing }
        return t
    }

    func seek(_ t: Double) { player.pause(); playing = false; player.seek(t) }

    // MARK: Beginning

    enum Source { case link(URL), app(URL) }

    /// What the user means: a web address, or the name or place of an app.
    static func source(_ text: String) throws -> Source {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw StageError("Paste a link, or drop an app.") }
        if let s = t.range(of: "://"), !["http", "https"].contains(t[..<s.lowerBound].lowercased()) { throw StageError("Matinee opens web addresses that start with http or https.") }
        if t.hasPrefix("/") { if let app = AppStage.find(t) { return .app(app) }; throw StageError("There is no app at \(t).") }
        let lower = t.lowercased(), hasScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        // "linear.app" is a website. An app is named without the ending, or by its place on the disk.
        if !hasScheme, !t.contains("."), !t.contains("/"), !t.contains(":"), let app = AppStage.find(t) { return .app(app) }
        if hasScheme || (!t.contains(" ") && (t.contains(".") || lower.hasPrefix("localhost"))) {
            let host = lower.split(separator: "/").first.map(String.init) ?? lower, bare = host.split(separator: ":").first.map(String.init) ?? host
            guard let url = URL(string: hasScheme ? t : (PrivateHosts.isPrivate(bare) ? "http://" : "https://") + t), let h = url.host(), !h.isEmpty else { throw StageError("“\(t)” is not a web address.") }
            return .link(url)
        }
        throw StageError("There is no app called “\(t)” on this Mac.")
    }

    /// Whether an app may be filmed. `byHand`: the user picked it themself. An agent that names one waits for the user's yes, once for each app.
    private func mayFilm(_ url: URL, byHand: Bool) async throws {
        let id = Bundle(url: url)?.bundleIdentifier ?? url.path, title = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        if PrivateApps.never(id) || id == AppInfo.bundleID { throw StageError("Matinee does not film \(title): it holds private things.") }
        if byHand { handed.insert(url.path); return }
        // Matinee's own agent may go back to what the user picked for this very film. An agent from outside asks, or is told no.
        if handed.contains(url.path), worker == .assistant, askedBy == nil { return }
        if PrivateApps.onlyByHand(id) { throw StageError("Matinee films \(title) only when the user picks it themself: other people's messages, or commands for this Mac, are in it.") }
        if PrivateApps.isBrowser(url) {
            // The user is signed in to all kinds of things there, so this yes is for one film only.
            if granted.contains(id) { return }
            let mine = run
            guard await Gate.shared.ask("\(asker) wants to film \(title)", "\(title) is a web browser. Your tabs and the pages you are signed in to can end up in the film. It cannot pay, send or delete. This yes is for this film only.", patience: 90) else { throw StageError("The user did not allow that. To film one page, use open_link with where: browser.") }
            guard mine == run else { throw CancellationError() }
            granted.insert(id)
            return
        }
        try await yes(for: id, "\(asker) wants to film \(title)", "It will see what is in the app and press things in it. It cannot pay, send or delete. Matinee asks this once for each app.")
    }

    /// Who is named in a question to the user: the agent that wanted the film, also when Matinee's own agent makes it.
    private var asker: String { (worker == .assistant ? askedBy ?? .assistant : worker ?? .assistant).asker }

    /// Browsers the user let an agent film, until this film is done.
    @ObservationIgnored private var granted: Set<String> = []

    /// The user's yes for an app, kept for the next time.
    private func yes(for id: String, _ title: String, _ words: String) async throws {
        if store.settings.allowed.contains(id) { return }
        let mine = run
        guard await Gate.shared.ask(title, words, patience: 90) else { throw StageError("The user did not allow that. Go on without it.") }
        guard mine == run else { throw CancellationError() }
        if !store.settings.allowed.contains(id) { store.settings.allowed.append(id) }
    }

    /// The user presses Make a Film (`askedBy` is nil), or an agent from outside has Matinee make one. What an agent names is not picked by the user.
    func make(_ text: String, wishes: String = "", askedBy caller: ToolCaller?) {
        trouble = nil
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines), wishes = wishes
        // "linear.app show the board": the words behind an address say what the film should be like.
        if let gap = text.firstIndex(of: " "), text[..<gap].contains("."), !text.hasPrefix("/") { wishes = (text[gap...].trimmingCharacters(in: .whitespaces) + "\n" + wishes).trimmingCharacters(in: .whitespacesAndNewlines); text = String(text[..<gap]) }
        do {
            let from = try Self.source(text)
            if case .app = from, !Permission.all { needsPermission = true; return }
            begin(by: .assistant)
            askedBy = caller
            let mine = run
            job = Task { [weak self] in
                do {
                    try await self?.open(from, byHand: caller == nil)
                    try await FilmAgent.make(wishes: wishes)
                } catch is CancellationError {} catch { self?.fail(error, mine) }
            }
        } catch { trouble = error.localizedDescription }
    }

    private func fail(_ error: any Error, _ mine: Int) {
        guard mine == run else { return }
        Logger(subsystem: AppInfo.bundleID, category: "film").error("\(String(reflecting: error), privacy: .public)")
        if CommandLine.arguments.contains("--lab") { print(String(reflecting: error)) }
        if film != nil || (plan.takes.isEmpty && rolling == nil) {
            if film != nil { show(error.localizedDescription); worker = nil } else { leave(); trouble = error.localizedDescription }
            return
        }
        // What was filmed before it went wrong is not lost: it becomes the film.
        Task {
            do { _ = try await finish(post: nil); show("Cut from what there was. \(error.localizedDescription)") } catch { if mine == run { leave(); trouble = error.localizedDescription } }
            if mine == run { worker = nil }
        }
    }

    /// Clears the table for a new film.
    private func begin(by caller: ToolCaller) {
        job?.cancel()
        clear()
        sweep()
        run += 1
        worker = caller
        id = UUID().uuidString.lowercased()
        folder = Store.films.appendingPathComponent(id)
        plan = FilmPlan(name: "", line: "", opening: [], post: "", takes: [], width: 1200, height: 750, corner: 14)
        looks = []; past = []; film = nil; scene = nil; reel = nil
        name = ""; line = ""; cards = []; savedFiles = []; shape = .wide; filmed = false; icon = nil; tint = nil; colour = nil
        tune?.cancel(); tune = nil; quiet = false
        forgetConsent()
        saying = "Opening"
        player.unload(); playing = false
    }

    /// A yes, and what the user picked by hand, hold for one film. The next one begins with none.
    private func forgetConsent() { granted = []; handed = []; byUser = false; askedBy = nil; source = "" }

    private func clear() {
        live = nil; opening = nil
        rolling = nil; question = nil; paused = false; handedOver = nil; landed = nil
        if let recorder { Task { await recorder.stop() } }
        recorder = nil
        stage?.close(); stage = nil
        window?.level = .normal
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
    }

    /// Takes of a film that never got finished are thrown away. A folder with a film in it is never touched here, whatever is on the screen.
    private func sweep() {
        guard film == nil, !id.isEmpty, FileManager.default.fileExists(atPath: folder.path), !FileManager.default.fileExists(atPath: folder.appendingPathComponent("film.json").path) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Asks before a film that is being made is dropped. True: go on.
    func mayLeave() -> Bool {
        guard phase == .work, !plan.takes.isEmpty || rolling != nil, !Drawing.plain else { return true }
        let q = NSAlert()
        q.messageText = "Stop this film?"; q.informativeText = "It is not finished. What was filmed so far is lost."
        q.addButton(withTitle: "Keep Filming"); q.addButton(withTitle: "Stop")
        return q.runModal() != .alertFirstButtonReturn
    }

    /// Back to the start. A film that is not finished is thrown away.
    func leave() {
        job?.cancel(); job = nil
        run += 1
        clear()
        sweep()
        tune?.cancel(); tune = nil
        player.unload(); playing = false
        film = nil; scene = nil; reel = nil; worker = nil; id = ""
        forgetConsent()
        phase = .start
    }

    private func openStage(_ from: Source, browser: Bool, byHand: Bool) async throws -> any Stage {
        switch from {
        case .link(let url) where browser:
            guard let app = AppStage.defaultBrowser() else { throw StageError("There is no web browser on this Mac.") }
            if !byHand { try await yes(for: "browser", "\(asker) wants to open a page in your browser", "You are signed in there, so your own things can be in the picture. It cannot pay, send or delete. Matinee asks this once.") }
            let s = AppStage(app: app, link: url)
            try await s.open(beside: window)
            return s
        case .link(let url):
            if plan.takes.isEmpty, let host = url.host()?.lowercased(), !store.settings.signedIn.contains(where: { WebStage.covers($0, host) }) { await WebStage.forget(host) }
            let s = WebStage(url)
            do { try await s.open() } catch { s.close(); throw error }
            return s
        case .app(let url):
            try await mayFilm(url, byHand: byHand)
            let s = AppStage(app: url)
            try await s.open(beside: window)
            return s
        }
    }

    /// Puts a website or an app on the stage and points the camera at it.
    private func open(_ from: Source, browser: Bool = false, byHand: Bool = false) async throws {
        let mine = run
        if case .link(let u) = from { say("Opening \(u.host() ?? "the page")") } else if case .app(let u) = from { say("Opening \(FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""))") }
        switch from { case .link(let u): opening = Opening(name: u.host() ?? "Website", app: nil); case .app(let u): opening = Opening(name: FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""), app: u) }
        defer { if mine == run { opening = nil } }
        // A finished film that goes on keeps its design.
        if live == nil { live = Live(page: CGSize(width: 1200, height: 750), program: try scene?.program ?? LookProgram(.glass)) }
        if phase != .work { phase = .work }
        if awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .userInitiated], reason: "Making a film") }
        let next = try await openStage(from, browser: browser, byHand: byHand)
        guard mine == run else { next.close(); throw CancellationError() }
        let camera = Recorder(page: next.page)
        let pixels: CGSize
        do { pixels = try await next.film(with: camera) } catch { await camera.stop(); next.close(); throw error }
        guard mine == run else { await camera.stop(); next.close(); throw CancellationError() }
        if let app = next as? AppStage, app.kind == .app, let px = camera.cornerPixels() { app.corner = max(8, px * app.page.width / pixels.width) }
        let old = (stage, recorder)
        stage = next; recorder = camera
        if let r = old.1 { Task { await r.stop() } }
        old.0?.close()
        window?.level = next.kind == .site ? .normal : .floating
        opening = nil
        live?.renew(page: next.page); live?.recorder = camera; live?.corner = next.corner
        if plan.takes.isEmpty {
            switch from { case .link(let u): source = u.absoluteString; case .app(let u): source = u.path }
            byUser = byHand
            plan.width = next.page.width; plan.height = next.page.height; plan.corner = next.corner
            name = next.name; line = next.line
            plan.name = name; plan.line = line
            icon = await next.icon
            let colours = await next.colours
            tint = (colours.first { $0.hsb.s > 0.3 } ?? icon.flatMap { IconColours.of($0).first })?.deep
            live?.tint = tint
            colour = tint
        }
        seen = try await next.look()
    }

    // MARK: Looking

    func look() async throws -> Seen {
        let mine = run
        try await turn(mine)
        guard let stage else { throw StageError("Nothing is open. Use film_start first.") }
        seen = try await stage.look()
        if case .wall(let who) = seen.check { try await handOver("\(who) asks if a person is there") ; seen = try await stage.look() }
        return seen
    }

    /// The pointer lies on something for a moment while light crosses it. Only for the eye.
    func read(_ thing: Thing) async throws {
        guard let live, rolling == nil else { return }
        let box = thing.box.inside(live.sim.page)
        guard box.w > 4, box.h > 4 else { return }
        live.advance()
        let fly = live.sim.fly(to: box, at: live.sim.now, marks: false)
        live.sim.read(box, at: live.sim.now + fly)
        try await sleep(fly + 0.75)
    }

    /// For checks: another camera's pictures.
    func lend(_ r: Recorder) { recorder = r }

    /// The page as it is now, as a picture for a model.
    func photo(width: Int = 1000) -> CGImage? {
        guard let buffer = recorder?.latest?.buffer else { return nil }
        var image: CGImage?
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        if let base = CVPixelBufferGetBaseAddress(buffer), let c = CGContext(data: base, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CSSColor.space,
                                                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) { image = c.makeImage() }
        guard let image else { return nil }
        let k = min(1, Double(width) / Double(image.width)), w = Int(Double(image.width) * k), h = Int(Double(image.height) * k)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        c.interpolationQuality = .high
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }

    // MARK: Hands

    private func refuse(_ action: AgentAction, _ thing: ElementFacts) throws {
        if (stage as? AppStage)?.runsCommands == true, !thing.takesText, RiskRules.runs(thing.name) { throw StageError("Not done: “\(thing.name)”. This can run a command on this Mac. That is never done while filming.") }
        switch RiskRules.assess(action, on: thing) {
        case .none: return
        case .userOnly(let why): throw StageError("Not done. \(why)")
        case .needsUser(let why):
            // A maker's own test server is theirs to send and post on. Money and deleting stay out of it even there.
            if let web = stage as? WebStage, web.isOnThisMac, why.hasPrefix("This sends or posts") || why.hasPrefix("This changes an account") { return }
            throw StageError("Not done: “\(thing.name)”. \(why) That is never done while filming. Pick another step.")
        }
    }

    /// What a press at this place would really hit is judged too, not only what was meant: something may have opened on top.
    private func judge(_ p: CGPoint, meant thing: Thing? = nil) async throws {
        guard let under = try await stage?.at(p, meant: thing?.ref) else { return }
        if let thing, !under.same { throw StageError("Something else lies on top of “\(thing.name)” now\(under.facts.name.isEmpty ? "" : ": “\(under.facts.name.prefix(60))”"). Use look_around.") }
        if under.facts.showsAnotherPage { throw StageError("Not done: that part of the page belongs to another site, and Matinee cannot see what a press does there.") }
        try refuse(.click, under.facts)
    }

    /// Enter, space, delete and shortcuts, by what has the keyboard right now.
    private func judge(_ k: Keys.Stroke) async throws {
        guard let stage else { return }
        let holder = await stage.holder(), writes = holder?.takesText ?? false, plain = k.flags.intersection([.command, .control, .option]).isEmpty
        switch k.text {
        case _ where RiskRules.isEnter(k.text, control: k.flags.contains(.control)): try refuse(.pressEnter, holder ?? ElementFacts())
        case " " where !writes: try refuse(.pressSpace, holder ?? ElementFacts())
        case "\u{7F}" where !writes: throw StageError("Not done. With no text field in use this key could delete something.")
        case "\t", "\u{1B}": break
        default:
            guard k.text.unicodeScalars.first.map({ $0.value < 0xF700 }) ?? false else { break }
            if holder?.isSecretField == true { throw StageError("Passwords and codes are typed by the user.") }
            if plain, !writes, isSignedIn { throw StageError("Not done. The user is signed in here, and a single key could do something to what is theirs. Press a button instead.") }
        }
        if case .needsUser(let why) = stage.risk(of: k) { throw StageError("Not done: \(k.signs.joined()). \(why) That is never done while filming.") }
    }

    /// The page or app may hold the user's own things.
    private var isSignedIn: Bool {
        if stage?.kind == .browser || (stage as? AppStage)?.isBrowser == true { return true }
        guard let host = (stage as? WebStage)?.view.url?.host()?.lowercased() else { return false }
        return store.settings.signedIn.contains { WebStage.covers($0, host) }
    }

    private func clock() -> Double { rolling.map { Recorder.now() - $0.began } ?? 0 }
    private func note(_ step: Step) { rolling?.steps.append(step) }

    /// The moment the page was still again, on the take's clock.
    private func still(since at: Double, atMost: Double = 3.2) async throws -> Double {
        guard let recorder else { return at + 0.1 }
        try await sleep(0.05)
        if let web = stage as? WebStage { _ = try await web.look() }
        await recorder.settle(atMost: atMost)
        guard let r = rolling else { return at + 0.1 }
        let last = recorder.changes(since: r.began + at).last { $0.amount > Recorder.least }.map { $0.at - r.began }
        return max(at + 0.1, last ?? 0)
    }

    /// Turns the wheel by `dy` film points, softly.
    @discardableResult private func wheel(_ dy: Double, at p: CGPoint? = nil) async throws -> Bool {
        guard let stage, abs(dy) > 3 else { return false }
        let place = p ?? CGPoint(x: stage.page.width * 0.5, y: stage.page.height * 0.55), length = clamp(abs(dy) / 1100, 0.4, 1.7), at = clock(), turned = Recorder.now(), start = CACurrentMediaTime()
        live?.advance(); live?.sim.melt()
        var gone = 0.0
        while true {
            let t = min(1, (CACurrentMediaTime() - start) / length), now = (dy * Motion.ease(t)).rounded()
            if now != gone { stage.wheel(now - gone, at: place); gone = now }
            if t >= 1 { break }
            try await Task.sleep(for: .milliseconds(8))
        }
        let until = clock(), done = try await still(since: until, atMost: 1.5)
        // A page that ends here does not move: that is no step.
        if let recorder, !recorder.changes(since: turned).contains(where: { $0.amount > Recorder.least }) { return false }
        note(Step(kind: .scroll, at: at, until: until, done: done))
        return true
    }

    /// Brings a thing into view and says where it is.
    private func reach(_ ref: String) async throws -> Thing {
        guard let stage else { throw StageError("Nothing is open. Use film_start first.") }
        guard var thing = try await stage.find(ref) else { throw StageError("[\(ref)] is not on the page any more. Use look_around for the new refs.") }
        if let web = stage as? WebStage {
            let dy = await web.way(to: ref)
            if abs(dy) > 6 {
                try await wheel(dy)
                thing = try await stage.find(ref) ?? thing
                if thing.box.midY < 4 || thing.box.midY > stage.page.height - 4 { await web.jump(to: ref); try await sleep(0.3); thing = try await stage.find(ref) ?? thing }
            }
        }
        guard thing.box.midX > 0, thing.box.midY > 0, thing.box.midX < stage.page.width, thing.box.midY < stage.page.height else { throw StageError("[\(ref)] cannot be brought into view.") }
        return thing
    }

    /// Flies to a thing. With `press`, waits until the very moment of the press.
    private func fly(to box: Box, tip: CGPoint, press: Bool, hold: Bool = false) async throws {
        guard let stage, let live else { throw CancellationError() }
        let mine = run
        live.advance()
        let sim = live.sim, from = CGPoint(x: sim.pose.x, y: sim.pose.y), shown = box.inside(stage.page), ring = press ? (rolling == nil ? 0.28 : 0.5) : 0
        let length = sim.fly(to: shown, at: sim.now, tip: tip, marks: press)
        if press { sim.close(at: sim.now + length, for: ring); sim.press(shown, at: sim.now + length + ring, hold: hold, shutter: live.program.shutter) }
        let start = CACurrentMediaTime(), end = length + ring + (press ? Sim.down : 0)
        while true {
            let t = CACurrentMediaTime() - start
            if t >= end { break }
            // The page sees the pointer come: things light up as they do for a hand.
            stage.hover(at: Motion.way(from: from, to: tip, at: Motion.ease(min(1, t / length))))
            try await Task.sleep(for: .milliseconds(16))
        }
        guard mine == run else { throw CancellationError() }
    }

    /// How much of the picture the last step changed, 0…1. For judging whether it is worth showing.
    @ObservationIgnored private(set) var stir = 0.0
    private func feel(since: Double) {
        guard let recorder, let page = stage?.page else { return stir = 0 }
        let seen = recorder.changes(since: since).filter { $0.amount > Recorder.least }
        stir = seen.reduce(nil as Box?) { $0?.joined($1.box) ?? $1.box }.map { $0.inside(page).area / (page.width * page.height) } ?? 0
    }

    /// The words that came, without the ones that stayed at the start and the end.
    nonisolated static func added(_ old: String, _ new: String) -> String {
        guard old != new else { return "" }
        let a = old.split(separator: " "), b = new.split(separator: " ")
        var i = 0, j = 0
        while i < a.count, i < b.count, a[i] == b[i] { i += 1 }
        while j < a.count - i, j < b.count - i, a[a.count - 1 - j] == b[b.count - 1 - j] { j += 1 }
        let mid = b[i..<(b.count - j)].joined(separator: " ")
        return mid.count > 400 ? mid.prefix(400) + "…" : mid
    }

    /// What is different after a step, in words.
    private func news(_ before: Seen, _ did: String) async throws -> String {
        guard let stage else { return did }
        seen = try await stage.look()
        if case .wall(let who) = seen.check { try await handOver("\(who) asks if a person is there"); seen = try await stage.look() }
        var out = did
        if let n = (stage as? WebStage)?.takeNote() { out += "\n" + n }
        if seen.address != before.address, !seen.address.isEmpty { out += "\nThe address is now \(seen.address)" }
        if seen.title != before.title { out += "\nThe title is now “\(seen.title)”" }
        let old = Set(before.things.map { $0.role + $0.name + $0.value }), fresh = seen.things.filter { !old.contains($0.role + $0.name + $0.value) }
        let words = Self.added(before.words, seen.words)
        if !words.isEmpty { out += "\nNew words on it: \(words)" }
        if fresh.isEmpty, words.isEmpty { out += "\nNothing new showed up. It may have changed something only a picture shows: use look_around." }
        else if !fresh.isEmpty {
            out += "\nNew on it:"
            for t in fresh.prefix(30) { out += t.isWords ? "\n  \(t.role): \(t.name)" : "\n  [\(t.ref)] \(t.role) \"\(t.name)\"\(t.value.isEmpty ? "" : " = \"\(t.value)\"") \(Int(t.box.x)),\(Int(t.box.y)),\(Int(t.box.w)),\(Int(t.box.h))" }
            if fresh.count > 30 { out += "\n  … and \(fresh.count - 30) more" }
        }
        if let p = rolling, let r = recorder, r.changes(since: p.began + (p.steps.last?.at ?? 0)).allSatisfy({ $0.amount <= Recorder.least }) { out += "\nNobody will see a difference on the film: nothing moved in the picture." }
        return out
    }

    func click(_ ref: String, why: String = "") async throws -> String {
        try await turn(run)
        let thing = try await reach(ref), before = seen
        guard let stage else { throw CancellationError() }
        try refuse(.click, thing.facts)
        say(why.isEmpty ? "\(rolling == nil ? "Trying" : "Clicking") “\(thing.name.prefix(40))”" : why)
        live?.tag = String(thing.name.prefix(32))
        let tip = Motion.landing(on: thing.box)
        try await judge(tip, meant: thing)
        try await fly(to: thing.box, tip: tip, press: true)
        // Once more at the very moment: the page had time to change while the pointer flew.
        try await judge(tip, meant: thing)
        let at = clock(), pressed = Recorder.now()
        try await stage.press(thing, at: tip)
        let done = try await still(since: at)
        feel(since: pressed)
        note(Step(kind: .click, box: thing.box.inside(stage.page), label: thing.name, at: at, done: done))
        live?.advance(); live?.sim.melt()
        return try await news(before, "Clicked “\(thing.name)”.")
    }

    func hover(_ ref: String) async throws -> String {
        try await turn(run)
        let thing = try await reach(ref), before = seen
        guard let stage else { throw CancellationError() }
        say("Pointing at “\(thing.name.prefix(40))”")
        let tip = Motion.landing(on: thing.box)
        try await fly(to: thing.box, tip: tip, press: false)
        let at = clock(), done = try await still(since: at, atMost: 1.6)
        note(Step(kind: .hover, box: thing.box.inside(stage.page), label: thing.name, at: at, done: done))
        return try await news(before, "The pointer is on “\(thing.name)”.")
    }

    func type(_ text: String, into ref: String?, clear: Bool, enter: Bool) async throws -> String {
        try await turn(run)
        guard let stage else { throw StageError("Nothing is open. Use film_start first.") }
        guard !text.isEmpty, text.count <= 400 else { throw StageError("Type 1 to 400 letters.") }
        guard RiskRules.isPlainText(text) else { throw StageError("Only letters and new lines can be typed. For Tab, Escape and the like use press_keys.") }
        let mine = run, before = seen, sends = enter || text.contains(where: \.isNewline)
        guard ref != nil || !clear else { throw StageError("To clear a field, say which one with ref.") }
        var box: Box?, at = clock(), label = ""
        if let ref {
            let thing = try await reach(ref)
            guard thing.facts.takesText || thing.facts.isSecretField else { throw StageError("[\(ref)] “\(thing.name)” takes no text. Use click for it.") }
            try refuse(.type(submit: sends), thing.facts)
            guard !thing.facts.isSecretField else { throw StageError("Passwords and codes are typed by the user. Use ask_user_to_sign_in.") }
            say("Typing “\(text.prefix(32))\(text.count > 32 ? "…" : "")”")
            live?.tag = String(thing.name.prefix(32))
            let tip = Motion.landing(on: thing.box)
            try await judge(tip, meant: thing)
            try await fly(to: thing.box, tip: tip, press: true)
            try await judge(tip, meant: thing)
            at = clock(); label = thing.name; box = thing.box.inside(stage.page)
            try await stage.press(thing, at: tip)
            try await sleep(0.12)
        } else {
            // After a shortcut the field needs a moment to come up and take the keyboard.
            var holder = await stage.holder()
            for _ in 0..<8 where holder.map({ !$0.takesText && !$0.isSecretField }) ?? true { try await sleep(0.1); holder = await stage.holder() }
            guard let holder, holder.takesText || holder.isSecretField else {
                seen = try await stage.look()
                let fields = seen.things.filter { $0.facts.takesText && !$0.facts.isSecretField }.prefix(6).map { "[\($0.ref)] “\($0.name.prefix(50))”" }
                throw StageError(fields.isEmpty ? "No text field is in use, and there is none on it. Open one first." : "No text field is in use. Say with ref which one to type into: \(fields.joined(separator: ", ")).")
            }
            try refuse(.type(submit: sends), holder)
            say("Typing “\(text.prefix(32))\(text.count > 32 ? "…" : "")”")
        }
        // The keyboard may have gone somewhere else than meant.
        if let holder = await stage.holder() {
            if holder.isSecretField { throw StageError("Passwords and codes are typed by the user.") }
            if clear, !holder.takesText { throw StageError("The field did not take the keyboard. Use look_around.") }
        }
        // Better to know before the first letter than after the last one that Enter is not pressed here.
        if sends, let k = Keys.parse("enter") { try await judge(k) }
        if clear { try await stage.empty() }
        // A quick, even hand. Long texts go faster, so nobody has to wait for them.
        let pace = clamp(2.6 / Double(text.count), 0.018, 0.075)
        var typed = "", refused: String?
        // A "Send" button may only have come with the letters. Then the text stays and Enter is left out, and the answer says so.
        func enterKey() async throws {
            guard let k = Keys.parse("enter") else { return }
            // What an app shows beside the field is read anew: it may have changed with the letters.
            if stage is AppStage { _ = try? await stage.look() }
            do { try await judge(k) } catch let e as StageError { refused = e.text; return }
            try await turn(mine)
            try stage.keys("enter")
        }
        for (i, c) in text.enumerated() {
            try await turn(mine)
            if c.isNewline { try await enterKey(); if refused != nil { break } } else { try stage.insert(String(c)); typed.append(c) }
            try await sleep(pace * (c == " " ? 1.5 : 0.75 + 0.5 * abs(sin(Double(i) * 12.9898))))
        }
        if enter, refused == nil { try await sleep(0.25); try await enterKey() }
        let until = clock(), done = try await still(since: until)
        note(Step(kind: box == nil ? .watch : .type, box: box, label: label, text: typed, at: at, until: until, done: done))
        live?.advance(); live?.sim.melt()
        if let refused { return try await news(before, "Typed “\(typed.prefix(60))”, but Enter was not pressed. \(refused)") }
        return try await news(before, "Typed “\(text.prefix(60))”\(enter ? " and pressed Enter" : "").")
    }

    func press(_ combination: String) async throws -> String {
        try await turn(run)
        guard let stage else { throw StageError("Nothing is open. Use film_start first.") }
        guard let k = Keys.parse(combination) else { throw StageError("“\(combination)” is not a key. Write it like cmd+k, escape or right.") }
        guard !Keys.isUnsafe(k) else { throw StageError("\(combination) could close or quit it. It is not pressed while filming.") }
        try await judge(k)
        let mine = run, before = seen
        say("Pressing \(k.signs.joined())")
        try await sleep(rolling == nil ? 0.1 : 0.6)
        try await turn(mine)
        try await judge(k)
        let at = clock()
        try stage.keys(combination)
        let done = try await still(since: at)
        note(Step(kind: .keys, text: k.signs.joined(separator: " "), at: at, done: done))
        return try await news(before, "Pressed \(k.signs.joined(separator: " ")).")
    }

    func scroll(to ref: String?, by pages: Double?) async throws -> String {
        try await turn(run)
        guard let stage else { throw StageError("Nothing is open. Use film_start first.") }
        let before = seen
        say("Moving down the page")
        if let ref {
            guard let web = stage as? WebStage else { _ = try await reach(ref); return try await news(before, "It is in view now.") }
            guard let thing = try await stage.find(ref) else { throw StageError("[\(ref)] is not on the page any more.") }
            try await wheel(thing.box.y - 110)
            _ = await web.way(to: ref)
        } else {
            // Over the middle of the largest thing that can hold a list.
            let way = clamp(pages ?? 0.8, -8, 8) * stage.page.height
            let place = await stage.readyToScroll()
            if try await !wheel(way, at: place) { return try await news(before, "Nothing moved: it is at its end already, or this part does not scroll.") }
        }
        return try await news(before, "Scrolled.")
    }

    func drag(_ path: [CGPoint], seconds: Double) async throws -> String {
        try await turn(run)
        guard let stage else { throw StageError("Nothing is open. Use film_start first.") }
        guard path.count >= 2, path.count <= 60, path.allSatisfy({ $0.x >= 0 && $0.y >= 0 && $0.x <= stage.page.width && $0.y <= stage.page.height }) else { throw StageError("A drag needs 2 to 60 points on the page, x up to \(Int(stage.page.width)) and y up to \(Int(stage.page.height)).") }
        // Letting go where it began is a click, and things can be dropped on a bin. So both ends are judged.
        try await judge(path[0]); try await judge(path[path.count - 1])
        let before = seen, first = path[0], length = clamp(seconds, 0.3, 4), box = Box(x: first.x - 22, y: first.y - 22, w: 44, h: 44, radius: 22)
        say("Dragging")
        live?.tag = ""
        try await fly(to: box, tip: first, press: true, hold: true)
        try await judge(first)
        let at = clock()
        if let live { live.advance(); live.sim.pull(path, at: live.sim.now, for: length); live.sim.lift(at: live.sim.now + length) }
        try await stage.drag(path, for: length)
        let until = clock(), done = try await still(since: until, atMost: 2)
        note(Step(kind: .drag, box: box.inside(stage.page), at: at, until: until, done: done, path: path))
        live?.advance(); live?.sim.melt()
        return try await news(before, "Dragged.")
    }

    func wait(_ seconds: Double) async throws -> String {
        try await turn(run)
        let before = seen, at = clock()
        try await sleep(clamp(seconds, 0.1, 15))
        await recorder?.settle(atMost: 1)
        note(Step(kind: .watch, at: at, until: clock(), done: clock()))
        return try await news(before, "Waited.")
    }

    /// The user does something only they may do.
    func handOver(_ why: String) async throws {
        let mine = run
        handedOver = why
        say(why)
        (stage as? WebStage)?.roams = true
        (stage as? WebStage)?.hand(over: true)
        NSApp.requestUserAttention(.informationalRequest)
        while handedOver != nil, mine == run { try await Task.sleep(for: .milliseconds(100)) }
        guard mine == run else { throw CancellationError() }
        if let w = stage as? WebStage {
            w.hand(over: false)
            // What the user did there by hand is kept for the next film.
            if let host = (w.view.url ?? w.start).host()?.lowercased(), !store.settings.signedIn.contains(where: { WebStage.covers($0, host) }) { store.settings.signedIn.append(host) }
        }
        (stage as? WebStage)?.roams = false
        window?.makeKeyAndOrderFront(nil)
        try await sleep(0.4)
    }

    func handBack() { handedOver = nil }

    // MARK: Planning

    /// Asks the one question. Nobody has to answer it: after a few seconds the first idea is taken.
    func propose(name: String?, line: String?, ideas: [Idea], post: String, shots: [String]) async throws -> Int {
        let mine = run
        try await turn(mine)
        if let name, !name.isEmpty { plan.name = String(name.prefix(40)); self.name = plan.name }
        if let line { plan.line = String(line.prefix(60)); self.line = plan.line }
        plan.post = String(post.prefix(600))
        if cards.isEmpty { cards = shots.prefix(6).enumerated().map { Card(id: -$0.offset - 1, name: $0.element, state: .planned) } }
        lookForMusic()
        guard !ideas.isEmpty else { return 0 }
        say("One question for you")
        question = Question(ideas: ideas)
        picked = nil
        var held = 0.0, last = CACurrentMediaTime()
        while picked == nil {
            try await Task.sleep(for: .milliseconds(33))
            guard mine == run else { throw CancellationError() }
            let now = CACurrentMediaTime()
            if !hesitating, !paused { held += now - last }
            last = now
            question?.filled = clamp((held - 0.5) / 6, 0, 1)
            if held > 6.6 { picked = 0 }
        }
        let choice = min(picked ?? 0, ideas.count - 1)
        question = nil
        plan.opening = ideas[choice].opening
        return choice
    }

    /// The user is thinking about it: the pointer is over the question.
    @ObservationIgnored var hesitating = false
    @ObservationIgnored private var picked: Int?
    func pick(_ i: Int) { picked = i }

    // MARK: The music

    /// Starts looking while the film is still being made, so that nobody has to wait for it at the end.
    private func lookForMusic() {
        guard store.settings.music, !quiet, plan.song == nil, film == nil, tune == nil else { return }
        let about = [plan.name, plan.post, seen.title, seen.about, seen.words.prefix(500).description].joined(separator: " ")
        tune = Task { try? await MusicDesk.shared.pick(for: about) }
    }

    /// Another song, or none. Works while the film is made and when it is finished.
    func use(_ song: Song?, credit: Bool? = nil, say words: String? = nil) async throws {
        if phase == .film {
            try await change(words ?? song.map { "Music: \($0.title)" } ?? "No music", at: 0) { f in
                // What the user said about the credit was said about the song before.
                if f.plan.song?.file != song?.file { f.plan.credit = nil }
                f.plan.song = song
                if let credit { f.plan.credit = credit }
            }
        } else {
            guard phase == .work else { throw StageError("Nothing is open. Use film_start first.") }
            plan.song = song; plan.credit = credit; quiet = song == nil
        }
    }

    /// From the window: loads a song, puts it under the film and says what went wrong.
    @discardableResult func take(song make: @escaping @MainActor () async throws -> Song) -> Task<Song?, Never> {
        let mine = run
        tune?.cancel()
        let t = Task { [weak self] () -> Song? in
            do {
                let song = try await make()
                guard let self, mine == self.run, !Task.isCancelled else { return nil }
                try await self.use(song)
                return song
            } catch is CancellationError {} catch { if let self, mine == self.run { self.show(error.localizedDescription) } }
            return nil
        }
        tune = t
        return t
    }

    // MARK: The look

    /// Tries a look and says how it came out. The answer holds pictures, or what is wrong with it.
    func design(_ look: Look) async throws -> CGImage? {
        try await turn(run)
        say("Designing the pointer: \(look.name)")
        let program = try LookProgram(look)
        if let wrong = program.check() { throw StageError("The drawing stops with: \(wrong)") }
        looks.removeAll { $0.id == look.id }
        looks.append(look)
        if phase == .film {
            var next = film
            next?.looks.removeAll { $0.id == look.id }; next?.looks.insert(look, at: 0); next?.look = look.id
            if let next { try await adopt(next, at: scene?.film.shots.dropFirst().first?.at) }
        } else if let live {
            live.program = program
            // Shown off once: a small dance and a press.
            live.advance()
            let c = CGPoint(x: live.sim.page.width / 2, y: live.sim.page.height / 2), box = Box(x: c.x - 90, y: c.y - 30, w: 180, h: 60, radius: 16)
            let fly = live.sim.fly(to: box, at: live.sim.now)
            live.sim.close(at: live.sim.now + fly, for: 0.4)
            live.sim.press(box, at: live.sim.now + fly + 0.4)
        }
        return await sheet(program)
    }

    /// Four pictures of a look in use: words, on the way, the press, the last card.
    func sheet(_ program: LookProgram) async -> CGImage? {
        let page: MTLTexture?, size: CGSize, box: Box
        // Nobody may be looking at the window right now, and then the page was not drawn yet.
        if let live { _ = live.picture(shape: 0, rect: CGRect(x: 0, y: 0, width: 640, height: 360)) }
        if let live, let texture = live.page {
            page = texture; size = live.sim.page
            box = (seen.things.first { !$0.isWords && $0.box.w > 60 && $0.box.w < 420 && $0.box.h > 24 && $0.box.h < 160 && $0.box.y > 40 && $0.box.y + $0.box.h < size.height - 40 }?.box ?? Box(x: size.width * 0.4, y: size.height * 0.5, w: 200, h: 56, radius: 14)).inside(size)
        } else if let scene, let reel, let take = scene.film.plan.takes.first(where: { $0.used }) {
            size = take.size ?? scene.film.plan.page; page = await reel.page(at: scene.film.shots.dropFirst().first?.at ?? 0)
            box = take.steps.compactMap(\.box).first ?? Box(x: 400, y: 340, w: 200, h: 56)
        } else { return nil }
        var p = plan
        p.width = size.width; p.height = size.height; p.words = true; p.short = false
        if p.opening.isEmpty { p.opening = ["Say it", "in few words."] }
        p.takes = [Take(id: 1, file: "", length: 6, name: "", steps: [Step(kind: .click, box: box, at: 2.6, done: 3.4)], size: size)]
        let made = Director.cut(p, style: .init(shutter: program.shutter)), show = Scene(film: made, program: program, icon: icon, iconID: id, tint: tint)
        let cut = made.cuts.first { $0.from + $0.span >= 2.6 - 1e-6 && $0.span > 0.03 }, press = cut.map { $0.at + (2.6 - $0.from) / $0.span * $0.length } ?? 5
        var pictures: [CGImage] = []
        for t in [1.5, press - 0.14, press + 0.16, made.time - 0.4] { if let m = artist.image(show.picture(at: t, page: page, shape: 0, rect: CGRect(x: 0, y: 0, width: 640, height: 360)), width: 640, height: 360) { pictures.append(m) } }
        return Lab.sheet(pictures, columns: 2)
    }

    // MARK: Filming

    func beginShot(name: String, title: [String]) async throws {
        let mine = run
        try await turn(mine)
        if rolling != nil { _ = try await endShot(keep: true) }
        if stage == nil { try await reopen() }
        guard let stage, let recorder else { throw StageError("Nothing is open. Use film_start first.") }
        try await recorder.mend()
        // Never the number of a take that was undone: its file is still there.
        var number = (plan.takes.map(\.id).max() ?? 0) + 1
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent("take-\(number).mov").path) { number += 1 }
        let file = "take-\(number).mov"
        if !filmed {
            // From the beginning, as somebody would see it who has never been there.
            say("Setting the scene")
            try await stage.restart()
            await recorder.settle(quiet: 0.5, atMost: 3)
            seen = try await stage.look()
            filmed = true
        }
        if let i = cards.firstIndex(where: { $0.state == .planned }) { cards[i] = Card(id: number, name: name, state: .now) } else { cards.append(Card(id: number, name: name, state: .now)) }
        say("Filming: \(name)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let began = try recorder.roll(to: folder.appendingPathComponent(file))
        rolling = (number, name, title, began, [], file)
        try await sleep(0.35)
    }

    /// Ends a take. The answer says what is on it.
    func endShot(keep: Bool) async throws -> String {
        guard let shot = rolling, let recorder, let stage else { throw StageError("No shot is being filmed.") }
        try await sleep(0.7)
        let useful = keep && !shot.steps.isEmpty
        if useful, let problem = recorder.problem { _ = try? await recorder.cut(keep: false); rolling = nil; cards.removeAll { $0.id == shot.id }; throw StageError("\(problem) Film this shot again.") }
        let length = try await recorder.cut(keep: useful)
        rolling = nil
        guard useful else {
            cards.removeAll { $0.id == shot.id }
            return keep ? "Nothing was done in this shot, so it was left out." : "The shot was left out."
        }
        let changes = recorder.changes(since: shot.began).map { Change(at: $0.at - shot.began, box: $0.box, amount: $0.amount) }.filter { $0.at < length }
        plan.takes.append(Take(id: shot.id, file: shot.file, length: length, name: shot.name, title: shot.title, steps: shot.steps, changes: changes, size: stage.page, corner: stage.corner))
        if let image = photo(width: 420), let i = cards.firstIndex(where: { $0.id == shot.id }) {
            cards[i].image = image; cards[i].state = .got
            landed = (shot.id, image)
        }
        let moved = changes.filter { $0.amount > Recorder.least }.count
        return "Kept “\(shot.name)”: \(shot.steps.count) step\(shot.steps.count == 1 ? "" : "s"), \(String(format: "%.1f", length)) seconds\(moved == 0 ? ". But nothing moved in the picture: people will see no difference. Film something else instead." : ".")"
    }

    /// The same website or app again, for one more shot in a film that is finished already.
    private func reopen() async throws {
        guard let film else { throw StageError("Nothing is open. Use film_start first.") }
        goOn(film)
        guard let link = film.kind == .app ? URL(fileURLWithPath: film.source) : URL(string: film.source) else { throw StageError("The address of this film is not known any more.") }
        // No question only when the user picked this app themself and Matinee's own agent goes on for them. Earlier yeses count as always.
        try await open(film.kind == .app ? .app(link) : .link(link), browser: film.kind == .browser, byHand: film.kind == .app && film.picked == true && worker == .assistant)
        filmed = true
    }

    /// From the finished film back to the set.
    private func goOn(_ film: SavedFilm) {
        player.pause(); playing = false
        phase = .work
        worker = worker ?? .assistant
        cards = film.plan.takes.filter(\.used).map { t in Card(id: t.id, name: t.name, state: .got, image: cards.first { $0.id == t.id }?.image) }
    }

    /// Another website or app joins the film.
    func bring(_ from: Source, browser: Bool) async throws -> Seen {
        try await turn(run)
        if rolling != nil { _ = try await endShot(keep: true) }
        if browser || { if case .app = from { true } else { false } }(), !Permission.all { needsPermission = true; throw StageError("macOS has to allow Matinee to see and use other apps first. Matinee has asked the user. Try again when they have said yes, or work with a website inside Matinee.") }
        // A page of the site that is open already: it just goes there.
        if !browser, case .link(let url) = from, let web = stage as? WebStage, web.start.host() == url.host() {
            say("Opening \(url.path().isEmpty || url.path() == "/" ? url.host() ?? "" : url.path())")
            try await web.go(url)
            await recorder?.settle(atMost: 2)
            seen = try await web.look()
            return seen
        }
        let was = saying
        let finished = stage == nil && phase == .film
        if finished, let film { goOn(film) }
        do { try await open(from, browser: browser) } catch {
            if saying.hasPrefix("Opening") { say(was) }
            // It did not open: the finished film stays what is shown.
            if finished, stage == nil, phase == .work { phase = .film }
            throw error
        }
        return seen
    }

    // MARK: Cutting

    @MainActor private final class Waiting { var song: Song?, done = false }

    /// Puts the film together and lets the lights go down.
    func finish(post: String?) async throws -> SavedFilm {
        let mine = run
        try await turn(mine)
        if rolling != nil { _ = try await endShot(keep: true) }
        guard !plan.takes.isEmpty else { throw StageError("Nothing was filmed yet. Use shot_begin, a step or two, and shot_end.") }
        if film == nil, plan.song == nil, !quiet, store.settings.music {
            say("Choosing the music")
            lookForMusic()
            let waiting = Waiting()
            Task { waiting.song = await tune?.value; waiting.done = true }
            // A slow line is no reason to wait for long: music can be added later as well.
            for _ in 0..<250 where !waiting.done { try await Task.sleep(for: .milliseconds(100)) }
            guard mine == run else { throw CancellationError() }
            if plan.song == nil, !quiet { plan.song = waiting.song }
            tune = nil
        }
        say("Cutting on the beat")
        if let post, !post.isEmpty { plan.post = String(post.prefix(600)) }
        if looks.isEmpty { looks = [.glass] }
        let mine_ = looks.last!
        let all = [mine_] + looks.dropLast().reversed() + Look.builtIn.filter { b in !looks.contains { $0.id == b.id } }
        if let film { plan.short = film.plan.short; plan.words = film.plan.words }
        let kind = film?.kind ?? stage?.kind ?? .site
        let next = SavedFilm(id: id, made: film?.made ?? Date(), source: source, kind: kind, plan: plan, looks: all, look: live?.program.look.id ?? film?.look ?? mine_.id, tint: tint?.hex, picked: film == nil ? byUser : film?.picked)
        if let icon { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); Lab.save(icon, next.iconFile.path) }
        // On the disk first: whatever happens next, the takes are not lost.
        store.put(next)
        try await adopt(next, at: 0, remember: film != nil)
        guard mine == run else { throw CancellationError() }
        clear()
        phase = .film
        player.play(); playing = true
        say("\(Int((scene?.film.time ?? 0).rounded())) seconds, ready to post")
        if let poster = await still(at: (scene?.film.shots.dropFirst().first?.at ?? 1) + 1.2, width: 960, height: 540) { Lab.save(poster, next.poster.path) }
        store.reload()
        return next
    }

    /// Makes a plan the film that is shown: cuts it, puts the takes in order and saves it.
    private func adopt(_ next: SavedFilm, at t: Double?, remember: Bool = true) async throws {
        let look = next.looks.first { $0.id == next.look } ?? .glass
        let program = try LookProgram(look), cut = Director.cut(next.plan, style: .init(shutter: program.shutter))
        guard cut.time > 0.5 else { throw StageError("At least one shot has to stay.") }
        var silent: String?
        if let song = next.plan.song { do { try await MusicDesk.shared.bring(song) } catch { silent = error.localizedDescription } }
        let made = try await Reel(cut, folder: next.folder)
        if let silent { show(silent) }
        if remember, let film { past.append(film); if past.count > 60 { past.removeFirst() } }
        let place = t ?? player.time(at: CACurrentMediaTime()), was = player.playing || t != nil
        film = next; plan = next.plan; looks = next.looks.reversed(); reel = made
        name = next.plan.name; line = next.plan.line
        scene = Scene(film: cut, program: program, icon: icon, iconID: next.id, tint: tint)
        player.load(made, length: cut.time, at: min(place, cut.time - 0.1), play: was)
        playing = was
        store.put(next)
        edition += 1
        savedFiles = []
        reelCards()
    }

    /// The shots of the finished film in the deck, as wide as they are long.
    private func reelCards() {
        guard let scene, let reel else { return }
        let old = cards, mine = edition
        cards = scene.film.shots.enumerated().map { n, s in Card(id: s.take ?? -100 - n, name: s.name, state: .got, image: old.first { $0.id == s.take ?? -100 - n }?.image, seconds: s.end - s.at) }
        Task {
            for (n, s) in scene.film.shots.enumerated() {
                let t = n == 0 ? min(1.5, s.end * 0.6) : s.take == nil ? s.at + 1.6 : mix(s.at, s.end, 0.62)
                guard let image = await reel.still(scene, at: t, width: 320, height: 180, renderer: artist), mine == edition, cards.indices.contains(n) else { return }
                cards[n].image = image
            }
        }
    }

    func still(at t: Double, shape: Shape = .wide, width: Int, height: Int) async -> CGImage? {
        guard let scene, let reel else { return nil }
        return await reel.still(scene, at: t, shape: Double(shape.rawValue), width: width, height: height, renderer: artist)
    }

    /// Pictures across the whole film, for whoever judges it.
    func contact(_ count: Int = 9) async -> CGImage? {
        guard let time = scene?.film.time else { return nil }
        var out: [CGImage] = []
        for i in 0..<count { if let m = await still(at: time * (Double(i) + 0.55) / Double(count), width: 426, height: 240) { out.append(m) } }
        return Lab.sheet(out, columns: 3)
    }

    // MARK: Changing it

    /// Changes the finished film. `words`: what is said about it.
    func change(_ words: String? = nil, at t: Double? = nil, _ edit: (inout SavedFilm) throws -> Void) async throws {
        guard var next = film else { throw StageError("There is no finished film yet.") }
        try edit(&next)
        guard next.plan != film?.plan || next.look != film?.look || next.looks != film?.looks else { if words != nil { show("It is like that already") }; return }
        try await adopt(next, at: t)
        if worker == nil { say("\(Int((scene?.film.time ?? 0).rounded())) seconds, ready to post") }
        if let words { show(words) }
    }

    /// From a button in the window.
    func tweak(_ words: String?, at t: Double? = nil, _ edit: @escaping (inout SavedFilm) throws -> Void) {
        Task { do { try await change(words, at: t, edit) } catch { show(error.localizedDescription) } }
    }

    var canUndo: Bool { phase == .film && !past.isEmpty }
    func undo() {
        guard let last = past.popLast() else { return }
        Task { try? await adopt(last, at: nil, remember: false); show("Back to how it was") }
    }

    func use(look id: String) {
        guard let film, film.look != id, let look = film.looks.first(where: { $0.id == id }) else { return }
        let first = scene?.film.shots.dropFirst().first?.at
        tweak("New pointer: \(look.name)", at: first) { $0.look = id }
    }

    /// "Change anything, in your own words."
    func wish(_ text: String) {
        guard phase == .film, worker == nil else { return }
        worker = .assistant; askedBy = nil
        say("Thinking about it")
        let mine = run
        job = Task { [weak self] in
            do { try await FilmAgent.change(text) } catch is CancellationError {} catch { self?.show(error.localizedDescription) }
            guard let self, mine == self.run else { return }
            self.worker = nil
            if self.phase == .film { self.say("\(Int((self.scene?.film.time ?? 0).rounded())) seconds, ready to post") }
        }
    }

    func rest() { worker = nil }

    // MARK: Old films, and files

    func open(_ saved: SavedFilm) {
        leave()
        run += 1
        let mine = run
        id = saved.id; folder = saved.folder; source = saved.source
        icon = Lab.load(saved.iconFile.path); tint = saved.tint.flatMap(CSSColor.parse)
        cards = []; shape = .wide; past = []
        Task {
            do {
                try await adopt(saved, at: 0, remember: false)
                guard mine == run else { return }
                phase = .film
                say("\(Int((scene?.film.time ?? 0).rounded())) seconds, ready to post")
            } catch { leave(); trouble = "This film could not be opened. \(error.localizedDescription)" }
        }
    }

    /// Writes the film in the shapes asked for. Says where the files are.
    func save(_ shapes: [Shape], quality: Exporter.Quality? = nil) async throws -> [URL] {
        guard let scene, let reel, let film else { throw StageError("There is no finished film yet.") }
        guard saving == nil else { throw StageError("The film is being saved already.") }
        saving = 0
        defer { saving = nil }
        let clean = film.plan.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .")), name = clean.isEmpty ? "Film" : clean
        // A film keeps its own folder. Another one with the same name gets the next free one, so nothing is written over.
        let home: String
        if let own = film.place, own == name || own.hasPrefix(name + " ") { home = own } else {
            var n = 1
            func free(_ s: String) -> Bool { !FileManager.default.fileExists(atPath: AppInfo.movies.appendingPathComponent(s).path) }
            while !free(n == 1 ? name : "\(name) \(n)") { n += 1 }
            home = n == 1 ? name : "\(name) \(n)"
            var kept = film; kept.place = home
            self.film?.place = home; store.put(kept)
        }
        let place = AppInfo.movies.appendingPathComponent(home)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        var out: [URL] = []
        for (n, shape) in shapes.enumerated() {
            let url = place.appendingPathComponent("\(name) \(["Wide", "Square", "Tall"][shape.rawValue]).mp4")
            try await Exporter.write(scene, reel: reel, shape: shape, quality: quality ?? store.settings.quality, to: url) { [weak self] p in self?.saving = (Double(n) + p) / Double(shapes.count) }
            out.append(url)
        }
        savedFiles = out
        return out
    }

    /// An agent from outside takes the studio. Nil: it has it. Otherwise why not.
    func take(_ caller: ToolCaller, new: Bool) -> String? {
        if let worker, worker != caller { return "\(worker.displayName) is making a film right now. Try again when it is done." }
        if new { begin(by: caller) } else { worker = caller }
        return nil
    }

    /// The agent that had the studio is gone.
    func gone(_ identity: String) {
        guard let worker, worker.identity == identity else { return }
        if phase == .work, !plan.takes.isEmpty || rolling != nil { Task { _ = try? await finish(post: nil); self.worker = nil } } else if phase == .work { leave(); trouble = "The agent left before anything was filmed." } else { self.worker = nil }
    }

    /// For a tool: opens what the agent named.
    func open(for caller: ToolCaller, _ text: String, browser: Bool) async throws -> Seen {
        let from = try Self.source(text)
        let needs = browser || { if case .app = from { true } else { false } }()
        if needs, !Permission.all { needsPermission = true; throw StageError("macOS has to allow Matinee to see and use other apps first. Matinee has asked the user. Try again when they have said yes. Websites can be filmed without it.") }
        if let no = take(caller, new: true) { throw StageError(no) }
        let mine = run
        do { try await open(from, browser: browser) } catch { if mine == run { leave() }; throw error }
        return seen
    }

    var isRolling: Bool { rolling != nil }
    var planned: FilmPlan { plan }
    var wayHome: String { source }
    var iconImage: CGImage? { icon }
    var tintColour: CSSColor? { tint }
}
