import AppKit
import AVFoundation
import ScreenCaptureKit
import ImageIO
import MatineeCore
import UniformTypeIdentifiers

/// Checks that draw into files instead of a window. `Matinee --lab looks <page.png> <folder>`. Not part of the app's own work.
enum Lab {
    static func save(_ image: CGImage?, _ path: String) {
        guard let image, let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil) else { print("nothing to save for \(path)"); return }
        CGImageDestinationAddImage(d, image, nil)
        CGImageDestinationFinalize(d)
    }

    static func load(_ path: String) -> CGImage? {
        CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// Many pictures in one.
    static func sheet(_ images: [CGImage], columns: Int) -> CGImage? {
        guard let first = images.first else { return nil }
        let w = first.width, h = first.height, rows = (images.count + columns - 1) / columns
        let c = CGContext(data: nil, width: w * columns, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (i, m) in images.enumerated() { c.draw(m, in: CGRect(x: i % columns * w, y: (rows - 1 - i / columns) * h, width: m.width, height: m.height)) }
        return c.makeImage()
    }

    static func plan() -> FilmPlan {
        FilmPlan(name: "Halflight", line: "halflight.app", opening: ["Catch the", "last light."], post: "", takes: [
            Take(id: 1, file: "", length: 6, name: "Find a sunset", title: ["Pick any", "evening."], steps: [Step(kind: .click, box: Box(x: 360, y: 370, w: 90, h: 60), at: 2, done: 3)], changes: [Change(at: 2.1, box: Box(x: 300, y: 200, w: 400, h: 300), amount: 0.2)]),
            Take(id: 2, file: "", length: 6, name: "Share", title: ["Send it", "around."], steps: [Step(kind: .click, box: Box(x: 900, y: 60, w: 160, h: 44), at: 2, done: 3)], changes: []),
        ], width: 1200, height: 750, corner: 12)
    }

    /// `--lab make <address or app> <folder> [wide|all]`: a whole film without a window.
    @MainActor static func make(_ a: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let out = URL(fileURLWithPath: a[2])
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        Task { @MainActor in
            let s = Studio.shared, start = Date()
            var said = ""
            print("brain:", AIHub.shared.brainName)
            s.make(a[1], askedBy: nil)
            while s.worker != nil, s.trouble == nil, Date().timeIntervalSince(start) < 600 {
                try? await Task.sleep(for: .milliseconds(100))
                if s.saying != said { said = s.saying; print(String(format: "%6.1f", Date().timeIntervalSince(start)), said) }
            }
            if let t = s.trouble { print("trouble:", t) }
            if let t = s.toast { print("said:", t.text) }
            print(StudioTools.state())
            save(await s.contact(12), out.appendingPathComponent("contact.png").path)
            if a.count > 3, s.film != nil {
                let t0 = Date()
                do { for f in try await s.save(a[3] == "all" ? Shape.allCases : [.wide]) { print(f.path) } } catch { print("save:", error) }
                print("saved in", String(format: "%.1f", Date().timeIntervalSince(t0)))
            }
            exit(0)
        }
        app.run()
    }

    /// `--lab film <folder of a saved film> <folder>`: cuts a film again from its takes.
    @MainActor static func film(_ a: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let saved = try JSONDecoder().decode(SavedFilm.self, from: Data(contentsOf: URL(fileURLWithPath: a[1] + "/film.json")))
                let look = saved.looks.first { $0.id == saved.look } ?? .glass, program = try LookProgram(look), cut = Director.cut(saved.plan, style: .init(shutter: program.shutter))
                let reel = try await Reel(cut, folder: URL(fileURLWithPath: a[1])), scene = Scene(film: cut, program: program, icon: load(a[1] + "/icon.png"), iconID: "lab", tint: saved.tint.flatMap(CSSColor.parse)), r = FilmRenderer()
                print(cut.time, cut.shots.map { "\($0.name) \(String(format: "%.1f", $0.at))" })
                // `from-to` seconds as a third word: only that part. Then in all three shapes.
                let part = a.count > 3 ? a[3].split(separator: "-").compactMap { Double($0) } : [], from = part.first ?? 0, to = part.count > 1 ? part[1] : cut.time
                for s in Shape.allCases {
                    let w = [480, 300, 270][s.rawValue], h = [270, 300, 480][s.rawValue], columns = [4, 6, 8][s.rawValue], n = [16, 24, 24][s.rawValue]
                    var out: [CGImage] = []
                    for i in 0..<n { if let m = await reel.still(scene, at: from + (to - from) * (Double(i) + 0.5) / Double(n), shape: Double(s.rawValue), width: w, height: h, renderer: r) { out.append(m) } }
                    save(sheet(out, columns: columns), a[2] + "/film-\(s.title.lowercased()).png")
                }
            } catch { print("film:", error) }
            exit(0)
        }
        app.run()
    }

    /// `--lab wish <folder of a saved film> <wish> …`: says each wish and prints what came of it.
    @MainActor static func wish(_ a: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let s = Studio.shared, t0 = Date.now
            print("brain:", AIHub.shared.brainName)
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: a[1] + "/film.json")), let saved = try? JSONDecoder().decode(SavedFilm.self, from: data) else { print("no film there"); exit(1) }
            s.open(saved)
            while s.phase != .film, s.trouble == nil { try? await Task.sleep(for: .milliseconds(50)) }
            for w in a.dropFirst(2) {
                s.toast = nil; s.wish(w)
                while s.worker != nil { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .milliseconds(300))
                print(String(format: "\n%5.1f “%@” → %@", Date.now.timeIntervalSince(t0), w, s.toast?.text ?? "(nothing said)"))
                if let f = s.film, let time = s.scene?.film.time { print("  ", String(format: "%.1f s", time), f.plan.words ? "words" : "no words", "look:", f.looks.first { $0.id == f.look }?.name ?? "?", f.looks.first { $0.id == f.look }?.id ?? "", "opening:", f.plan.opening.joined(separator: " / "), "shots:", f.plan.takes.filter(\.used).map { "\($0.name)“\($0.title.joined(separator: " / "))”" }.joined(separator: ", ")) }
            }
            exit(0)
        }
        app.run()
    }

    /// `--lab camera <address> <folder>`: what the screen's own camera sees of a website that nobody sees.
    @MainActor static func camera(_ a: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            print("screen off:", Recorder.screenIsOff)
            for way in ["now"] {
                do {
                    let s = WebStage(URL(string: a[1])!)
                    try await s.open()
                    let r = Recorder(page: s.page)
                    _ = try await s.film(with: r)
                    try? await Task.sleep(for: .seconds(1))
                    let n0 = r.frames
                    Studio.shared.lend(r)
                    save(Studio.shared.photo(width: 700), a[2] + "/\(way)-1.png")
                    func report(_ what: String, _ t0: Double) { let c = r.changes(since: t0); print(what, "frames:", r.frames - n0, "changes since:", c.count, "all:", r.changes(since: 0).count, "newest is", String(format: "%.3f s old", Recorder.now() - (r.changes(since: 0).last?.at ?? 0)), "biggest", c.map(\.amount).max() ?? 0) }
                    var t0 = Recorder.now()
                    _ = try await s.view.callAsyncJavaScript("for (let i = 0; i < 60; i++) { scrollBy(0, 12); await new Promise(requestAnimationFrame) } return scrollY", arguments: [:], in: nil, contentWorld: .page)
                    report("script scroll", t0)
                    t0 = Recorder.now()
                    for _ in 0..<30 { s.wheel(14, at: CGPoint(x: 600, y: 400)); try? await Task.sleep(for: .milliseconds(16)) }
                    try? await Task.sleep(for: .seconds(0.8))
                    report("wheel", t0); print("scrollY", (try? await s.view.callAsyncJavaScript("return scrollY", arguments: [:], in: nil, contentWorld: .page)) ?? "?")
                    if let u = try? await s.look(), let t = u.things.first(where: { !$0.isWords && $0.box.y > 100 && $0.box.y < 600 }) {
                        t0 = Recorder.now()
                        try? await s.press(t, at: CGPoint(x: t.box.x + t.box.w / 2, y: t.box.y + t.box.h / 2))
                        try? await Task.sleep(for: .seconds(2.5))
                        report("click \(t.name)", t0)
                    }
                    save(Studio.shared.photo(width: 700), a[2] + "/\(way)-2.png")
                    await r.stop(); s.close()
                } catch { print(way, error) }
            }
            exit(0)
        }
        app.run()
    }

    /// `--lab rate <address of a page that moves> [screen]`: how many pictures a second the page draws, and how many the camera gets.
    @MainActor static func rate(_ a: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let s = WebStage(URL(string: a[1])!)
                try await s.open()
                let r = Recorder(page: s.page)
                if a.contains("screen") {
                    // The way apps are filmed, tried on a window of our own that lies under the wallpaper.
                    s.window.alphaValue = 1
                    try await Task.sleep(for: .milliseconds(300))
                    guard let w = try await SCShareableContent.currentProcess.windows.first(where: { $0.windowID == CGWindowID(s.window.windowNumber) }) else { throw StageError("no window") }
                    try await r.start((SCContentFilter(desktopIndependentWindow: w), nil, CGSize(width: 2400, height: 1500)))
                } else { _ = try await s.film(with: r) }
                try FileManager.default.createDirectory(at: AppInfo.home, withIntermediateDirectories: true)
                _ = try r.roll(to: AppInfo.home.appendingPathComponent("rate-\(getpid()).mov"))
                func drawn() async -> Int { ((try? await s.view.callAsyncJavaScript("return window.n()", arguments: [:], in: nil, contentWorld: .page)) as? Int) ?? 0 }
                for _ in 0..<3 {
                    let n = await drawn(), f = r.frames, t = Recorder.now()
                    try await Task.sleep(for: .seconds(2))
                    let d = Recorder.now() - t
                    if ProcessInfo.processInfo.environment["QUIET"] == nil { print(a.dropFirst(2).joined(separator: " "), "level", s.window.level.rawValue, String(format: "page %.0f, camera %.0f a second", Double(await drawn() - n) / d, Double(r.frames - f) / d), "seen", s.window.occlusionState.contains(.visible)) }
                }
            } catch { print(error) }
            exit(0)
        }
        app.run()
    }

    /// `--lab save <folder of a saved film>`: writes its files and listens to them.
    @MainActor static func write(_ a: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let s = Studio.shared
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: a[1] + "/film.json")), let saved = try? JSONDecoder().decode(SavedFilm.self, from: data) else { print("no film there"); exit(1) }
            s.open(saved)
            while s.phase != .film, s.trouble == nil { try? await Task.sleep(for: .milliseconds(50)) }
            guard let film = s.scene?.film else { print(s.trouble ?? "?"); exit(1) }
            do {
                let t0 = Date(), url = try await s.save([.wide])[0]
                print(url.path, "in", String(format: "%.1f s", Date().timeIntervalSince(t0)))
                let file = AVURLAsset(url: url)
                for t in try await file.load(.tracks) { print(t.mediaType.rawValue, String(format: "%.3f s", try await t.load(.timeRange).duration.seconds), "\(try await t.load(.nominalFrameRate)) a second", Int(try await t.load(.estimatedDataRate) / 1000), "kbit/s") }
                print("film", String(format: "%.3f s, %.2f beats a minute, beat %.4f", film.time, film.plan.song?.bpm ?? 0, film.plan.beat))
                let ear = try await BeatFinder(url), heard = ear.fit(said: film.plan.song?.bpm, near: 8), off = (heard.start / film.plan.beat).rounded() * film.plan.beat - heard.start
                print(String(format: "heard in the file: %.2f beats a minute; its beats lie %.0f ms beside the cuts", heard.bpm, off * 1000))
                print("cuts at beats:", film.shots.map { String(format: "%.2f", $0.at / film.plan.beat) }.joined(separator: " "))
                print("loud and quiet:", stride(from: 0, to: 160, by: 8).map { String(format: "%.1f", ear.peaks[$0]) }.joined(separator: " "), "last", ear.peaks.suffix(3))
            } catch { print("save:", error) }
            exit(0)
        }
        app.run()
    }

    /// `--lab tools <folder of a saved film> <tool> <json> …`: what an agent would do with the film, without a window. `undo` and `posted` work too.
    @MainActor static func tools(_ a: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let s = Studio.shared
            setvbuf(stdout, nil, _IONBF, 0)
            let caller: ToolCaller = a[1] == "new" ? .connection("Lab", UUID()) : .assistant
            // `new` instead of a folder: an agent from outside that begins with film_start. Pictures go into MATINEE_HOME.
            if a[1] != "new" {
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: a[1] + "/film.json")), let saved = try? JSONDecoder().decode(SavedFilm.self, from: data) else { print("no film there"); exit(1) }
                s.open(saved)
                while s.phase != .film, s.trouble == nil { try? await Task.sleep(for: .milliseconds(50)) }
            }
            if let t = s.trouble { print("trouble:", t) }
            @MainActor func now() { print("   now:", s.film?.plan.song.map { String(format: "%@ by “%@”, %.2f beats, from %.3f of %.1f, gain %.2f", $0.title, $0.artist, $0.bpm, $0.start, $0.length, $0.gain) } ?? "no song", String(format: "| film %.2f s", s.scene?.film.time ?? 0), "| credited", s.film?.plan.credited ?? false) }
            now()
            var i = 2
            while i < a.count {
                let name = a[i]; i += 1
                if name == "undo" { s.undo(); try? await Task.sleep(for: .seconds(1.5)); print("undo"); now(); continue }
                if name == "pause" { try? await Task.sleep(for: .seconds(2)); continue }
                if name == "posted" { print("posted: «\(s.film?.plan.posted ?? "")»"); continue }
                guard i < a.count, let tool = (StudioTools.forAgents + StudioTools.starting).first(where: { $0.name == name }), let input = try? JSONDecoder().decode(JSONValue.self, from: Data(a[i].utf8)) else { print("no such tool or bad input:", name); continue }
                let t0 = Date(), out = await tool.run(input, caller)
                if let png = out.png, let home = AppInfo.testHome { try? png.write(to: URL(fileURLWithPath: home + "/picture-\(i / 2).png")) }
                print(String(format: "%@ %@ (%.1f s)%@:", name, a[i], Date().timeIntervalSince(t0), out.isError ? " ERROR" : ""), out.text.prefix(700)); i += 1
                if name.hasPrefix("film") { now() }
            }
            exit(0)
        }
        app.run()
    }

    /// `--lab hands <app> <folder>`: films an app and uses it, and says what came of it. Needs the permissions of the real app: start it with `open`.
    @MainActor static func hands(_ a: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        setvbuf(stdout, nil, _IONBF, 0)
        Task { @MainActor in
            print("may see", Permission.canSee, "may touch", Permission.canTouch)
            let s = AppStage(app: URL(fileURLWithPath: a[1])), out = a[2]
            do {
                try await s.open(beside: nil)
                func pause(_ t: Double) async { try? await Task.sleep(for: .seconds(t)) }
                await pause(1)
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                if let name = a.last, name.hasPrefix("badge-"), let w = content.windows.filter({ $0.owningApplication?.applicationName == s.name && $0.frame.width > 300 }).max(by: { $0.frame.width < $1.frame.width }), let d = content.displays.first(where: { $0.frame.intersects(w.frame) }) {
                    let at = w.frame.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY), size = CGSize(width: w.frame.width * 2, height: w.frame.height * 2)
                    let filter: SCContentFilter = switch name { case "badge-including": SCContentFilter(display: d, including: [w]); case "badge-app": SCContentFilter(display: d, including: [w.owningApplication!], exceptingWindows: []); case "badge-display": SCContentFilter(display: d, excludingWindows: []); case "badge-only": SCContentFilter(display: d, excludingApplications: content.applications.filter { $0.processID != w.owningApplication!.processID }, exceptingWindows: []); default: SCContentFilter(desktopIndependentWindow: w) }
                    let lid = NSWindow(contentRect: CGRect(x: w.frame.minX + 60, y: NSScreen.screens[0].frame.maxY - w.frame.minY - 200, width: 260, height: 180), styleMask: [.borderless], backing: .buffered, defer: false)
                    lid.level = .floating; lid.backgroundColor = .systemPink; lid.orderFrontRegardless()
                    if name == "badge-shot" {
                        var last: CGImage?, n = 0
                        let c = SCStreamConfiguration(); c.width = Int(size.width); c.height = Int(size.height); c.showsCursor = false
                        let t0 = Date(); while Date().timeIntervalSince(t0) < 2.5 { last = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c); n += 1 }
                        print(name, "pictures a second", Double(n) / 2.5); save(last, out + "/\(name).png")
                    } else {
                        let r = Recorder(page: s.page)
                        try await r.start((filter, name == "badge-window" ? nil : at, size)); await pause(2.2)
                        Studio.shared.lend(r); save(Studio.shared.photo(width: 2200), out + "/\(name).png"); print(name, "pictures", r.frames, "corner", r.cornerPixels() ?? -1); if let b = r.latest?.buffer { CVPixelBufferLockBaseAddress(b, .readOnly); print("alpha at the corner", CVPixelBufferGetBaseAddress(b)!.load(fromByteOffset: 3, as: UInt8.self)); CVPixelBufferUnlockBaseAddress(b, .readOnly) }; await r.stop()
                    }
                    s.close(); exit(0)
                }
                if a.contains("camera") {
                    let r = Recorder(page: s.page), t0 = Recorder.now()
                    _ = try await s.film(with: r)
                    print("first picture after", Recorder.now() - t0)
                    _ = try r.roll(to: URL(fileURLWithPath: out + "/take.mov"))
                    var times: [Int] = []
                    for _ in 0..<3 { let n = r.frames; for _ in 0..<60 { s.wheel(12, at: CGPoint(x: 260, y: 420)); await pause(1.0 / 60) }; times.append(r.frames - n) }
                    let c = r.changes(since: t0).map(\.at), gaps = zip(c.dropFirst(), c).map { $0 - $1 }.sorted()
                    print("pictures in about a second:", times, "changed", c.count, "gaps ms", gaps.isEmpty ? 0 : Int(gaps[gaps.count / 2] * 1000), Int((gaps.last ?? 0) * 1000), "corner", r.cornerPixels() ?? -1, r.problem ?? "fine")
                    print("take", try await r.cut(keep: true))
                    Studio.shared.lend(r); save(Studio.shared.photo(width: 2200), out + "/camera.png"); await r.stop()
                }
                let seen = try await s.look()
                for t in seen.things where !t.isWords { print("  ", t.ref, t.role, t.name.prefix(50), Int(t.box.x), Int(t.box.y), Int(t.box.w), Int(t.box.h)) }
                func mark(_ t: String) { if let f = fopen(CommandLine.arguments.last!, "a") { fputs("== \(t)\n", f); fclose(f) } }
                let way = 0
                do {
                    mark("way \(way) wheel"); for _ in 0..<6 { s.wheel(30, at: CGPoint(x: 260, y: 420)); await pause(0.016) }; await pause(0.5)
                    mark("way \(way) drag"); try await s.drag((0...20).map { i in let k = Double(i) / 20 * 2 * .pi; return CGPoint(x: 900 + 120 * cos(k), y: 420 + 120 * sin(k)) }, for: 0.4); await pause(0.4)
                }
                print("== keys"); try s.keys("cmd+k")
                for w in [0.05, 0.2, 0.5] { await pause(w); let h = await s.holder(); print("holder after", w, h?.role ?? "nothing", h?.name ?? "", "| beside:", h?.beside ?? "") }
                for c in "wood hut" { try s.insert(String(c)); await pause(0.05) }
                await pause(0.4)
                print("enter:", s.risk(of: Keys.parse("enter")!), RiskRules.assess(.pressEnter, on: await s.holder() ?? ElementFacts()))
            } catch { print("stopped:", error) }
            s.close()
            exit(0)
        }
        app.run()
    }

    /// `--lab songs <title> …`: loads free songs and says what is heard in them.
    @MainActor static func songs(_ a: [String]) {
        Task { @MainActor in
            await MusicDesk.shared.open()
            print("songs:", MusicDesk.shared.list.entries.count, MusicDesk.shared.trouble ?? "")
            for t in a.dropFirst() {
                guard let e = MusicDesk.shared.list.named(t) else { print("no", t); continue }
                let t0 = Date()
                do {
                    let s = try await MusicDesk.shared.fetch(e), ear = try await MusicDesk.shared.sound(of: s), alone = ear.fit(), later = ear.fit(said: e.bpm, near: s.length * 0.5)
                    print(String(format: "%@: listed %.0f, heard %.2f from %.3f | without the list %.2f from %.3f | middle %.2f from %.3f | gain %.2f | %.1f s", t, e.bpm, s.bpm, s.start, alone.bpm, alone.start, later.bpm, later.start, s.gain, Date().timeIntervalSince(t0)))
                } catch { print(t, error.localizedDescription) }
            }
            exit(0)
        }
        RunLoop.main.run()
    }

    /// `--lab connect <address> <second address>`: connects a provider of the maker's own, with a made-up key.
    @MainActor static func connect(_ a: [String]) {
        Task { @MainActor in
            let hub = AIHub.shared
            print("wrong key:", await hub.connect(.custom, key: "wrong", address: a[1]), hub.problems[.custom] ?? "-")
            print("right key:", await hub.connect(.custom, key: "made-up-key", address: a[1]), hub.problems[.custom] ?? "-", "model:", hub.provider(.custom)?.model ?? "-", "of", hub.provider(.custom)?.models.count ?? 0)
            if let first = hub.provider(.custom)?.models.first { hub.setModel(first.id, for: .custom) }
            print("try it:", await hub.test(.custom) ?? "it answers")
            print("other server, saved key:", await hub.connect(.custom, key: nil, address: a[2]), hub.problems[.custom] ?? "-")
            print("no server there:", await hub.connect(.local, key: "", address: "http://localhost:18999/v1"), hub.problems[.local] ?? "-")
            hub.remove(.custom); hub.remove(.local)
            print("left after removing:", hub.provider(.custom) == nil && hub.provider(.local) == nil)
            exit(0)
        }
        RunLoop.main.run()
    }

    /// `--lab icon <folder>`: the two layers of the app icon. The curtains part, and the play mark stands in the light.
    @MainActor static func icon(_ folder: String) {
        let side = 1024
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        func smooth(_ a: Double, _ b: Double, _ v: Double) -> Double { let t = min(1, max(0, (v - a) / (b - a))); return t * t * (3 - 2 * t) }
        func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> { a + (b - a) * t }
        for py in 0..<side {
            let y = (Double(py) + 0.5) / Double(side), gap = 0.10 + 0.24 * pow(smooth(-0.12, 1.12, y), 1.25)
            for px in 0..<side {
                let x = (Double(px) + 0.5) / Double(side), d = abs(x - 0.5), edge = d - gap
                // Behind the curtains: warm light on a dark stage.
                let far = hypot((x - 0.5) * 1.25, y - 0.5), light = exp(-far * far * 13)
                var c = mix(SIMD3(0.12, 0.01, 0.04), SIMD3(1.0, 0.36, 0.30), light * 0.8)
                c *= 1 - 0.55 * exp(-max(0, -edge) * 22)
                // The cloth: folds run from the rail to the hem and gather towards the opening.
                let u = min(1, max(0, edge / (0.5 - gap))), sway = 0.05 * sin(y * 3.1 + (x < 0.5 ? 0 : 0.25)), f = (pow(u, 0.86) * 3.1 + sway + 0.12) * 2 * .pi
                let height = 0.5 + 0.5 * cos(f), slope = -sin(f) * (0.75 + 0.25 * u)
                var shade = 0.30 + 0.50 * height + 0.17 * slope
                shade *= 0.80 + 0.28 * (1 - smooth(0, 1, abs(y - 0.42) * 1.5)); shade += 0.16 * exp(-u * 9) * height
                let deep = SIMD3(0.27, 0.012, 0.045), red = SIMD3(0.86, 0.09, 0.12), warm = SIMD3(1.0, 0.36, 0.27)
                let cloth = shade < 0.62 ? mix(deep, red, smooth(0.02, 0.62, shade)) : mix(red, warm, smooth(0.62, 1.15, shade))
                c = mix(c, cloth, smooth(-0.0012, 0.0012, edge))
                let n = (py * side + px) * 4
                for k in 0..<3 { bytes[n + k] = UInt8(min(255, max(0, c[k] * 255 + Double((px &* 31 &+ py &* 17) % 7) / 7 - 0.5))) }
            }
        }
        let c = CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        save(c.makeImage(), folder + "/curtain.png")
        let d = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CSSColor.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // A play mark with round corners, a little to the right so that it looks centred.
        let r = 112.0, mid = CGPoint(x: 512 + 18, y: 500), tri = (0..<3).map { i -> CGPoint in let a = Double(i) * 2 * .pi / 3; return CGPoint(x: mid.x + cos(a) * r, y: mid.y + sin(a) * r) }
        let path = CGMutablePath(); path.addLines(between: tri); path.closeSubpath()
        d.setFillColor(CGColor(gray: 1, alpha: 1)); d.setStrokeColor(CGColor(gray: 1, alpha: 1)); d.setLineWidth(76); d.setLineJoin(.round)
        d.addPath(path); d.drawPath(using: .fillStroke)
        save(d.makeImage(), folder + "/play.png")
    }

    @MainActor static func run(_ a: [String]) {
        setvbuf(stdout, nil, _IOLBF, 0)
        if a.first == "make", a.count >= 3 { return make(a) }
        if a.first == "film", a.count >= 3 { return film(a) }
        if a.first == "ui", a.count >= 3 { return ui(a) }
        if a.first == "window", a.count >= 3 { return window(a) }
        if a.first == "wish", a.count >= 3 { return wish(a) }
        if a.first == "update", a.count >= 2 { return update(a) }
        if a.first == "songs" { return songs(a) }
        if a.first == "hands", a.count >= 3 { return hands(a) }
        if a.first == "tools", a.count >= 3 { return tools(a) }
        if a.first == "save", a.count >= 2 { return write(a) }
        if a.first == "rate", a.count >= 2 { return rate(a) }
        if a.first == "camera", a.count >= 3 { return camera(a) }
        if a.first == "connect", a.count >= 3 { return connect(a) }
        if a.first == "icon", a.count >= 2 { return icon(a[1]) }
        guard a.count >= 3, let image = load(a[1]), let page = PageTextures.texture(image) else { print("use: --lab looks page.png folder"); return }
        let out = a[2], r = FilmRenderer()
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let leaf = Look.made(of: .init(name: "Leaf", why: "Fresh", pointer: "leaf.fill", click: .petals, ring: .marker, main: "#0b8f4d", second: "#ffd60a", ground: "#0c4a2f", ink: "#f4ffe9", family: "serif", weight: 700, enter: "pop"), id: "leaf")
        let icon = NSWorkspace.shared.icon(forFile: "/System/Applications/Weather.app").cgImage(forProposedRect: nil, context: nil, hints: nil)
        for look in Look.builtIn + [leaf] {
            let p = try! LookProgram(look), film = Director.cut(plan(), style: .init(shutter: p.shutter))
            let click = film.shots[1].at + Film.beat * 4 + 0.14
            let times = [1.0, 2.5, film.shots[1].at + 0.9, click + 0.35, click + 1.1, click + 1.62, click + 1.8, film.time - 1]
            var pics: [CGImage] = []
            let start = Date()
            for t in times {
                var pic = Picture(pose: film.pose(at: t), page: page, program: p, rect: CGRect(x: 0, y: 0, width: 960, height: 540))
                pic.before = film.pose(at: t - 0.01); pic.marks = film.marks; pic.icon = icon; pic.tint = CSSColor.parse("#2563ff")!.deep; pic.drift = 1 + 0.011 * (t - film.born(t))
                if let m = r.image(pic, width: 960, height: 540) { pics.append(m) }
            }
            print(look.name, film.time, "ms a picture:", Int(Date().timeIntervalSince(start) * 1000) / times.count, p.failure ?? "")
            save(sheet(pics, columns: 2), "\(out)/\(look.id).png")
        }
    }
}
