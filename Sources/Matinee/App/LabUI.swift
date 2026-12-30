import AppKit
import MatineeCore
import SwiftUI

/// Looks at the real window without a screen: `--lab ui <address, app or saved film's folder> <folder> [dark] [WxH]`.
@MainActor extension Lab {
    static func stage(in v: NSView) -> StageNSView? { (v as? StageNSView) ?? v.subviews.lazy.compactMap { stage(in: $0) }.first }

    static func previews(in v: NSView) -> [PreviewNSView] { ((v as? PreviewNSView).map { [$0] } ?? []) + v.subviews.flatMap { previews(in: $0) } }

    static func shoot(_ host: NSView, _ file: String) {
        host.layoutSubtreeIfNeeded()
        previews(in: host).forEach { $0.freeze() }
        stage(in: host)?.freeze()
        CATransaction.flush()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2), pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
        print("picture", file)
    }

    static func ui(_ a: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Drawing.plain = true
        let out = a[2], dark = a.contains("dark"), size = a.compactMap { s -> CGSize? in let p = s.split(separator: "x").compactMap { Double($0) }; return p.count == 2 ? CGSize(width: p[0], height: p[1]) : nil }.first ?? CGSize(width: 1240, height: 780)
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: StudioView())
        host.sizingOptions = []; host.safeAreaRegions = []
        w.contentView = host; w.alphaValue = 0; w.orderFrontRegardless()
        let s = Studio.shared
        func wait(_ t: Double) async { try? await Task.sleep(for: .seconds(t)) }
        Task { @MainActor in
            await wait(1.6); shoot(host, out + "/1-start.png")
            if let data = try? Data(contentsOf: URL(fileURLWithPath: a[1] + "/film.json")), let f = try? JSONDecoder().decode(SavedFilm.self, from: data) {
                s.open(f)
                while s.phase != .film { await wait(0.05) }
            } else {
                s.make(a[1], askedBy: nil)
                var asked = false, filmed = 0, looked = false
                while s.worker != nil, s.trouble == nil {
                    await wait(0.1)
                    if s.saying.hasPrefix("Looking"), !looked { looked = true; await wait(1.2); shoot(host, out + "/2-look.png") }
                    if s.question != nil, !asked { asked = true; await wait(2.5); shoot(host, out + "/3-question.png") }
                    if s.saying.hasPrefix("Clicking"), filmed < 2 { filmed += 1; await wait(0.7); shoot(host, out + "/4-film\(filmed).png") }
                }
            }
            if s.phase == .film {
                Drawing.curtain = 0.9; shoot(host, out + "/5-curtain.png"); Drawing.curtain = 9
                await wait(2.2); shoot(host, out + "/6-film.png")
                if let t = s.scene?.film.time { s.seek(t * 0.36) }
                s.toast = .init(text: "New pointer: Sun"); await wait(0.9); shoot(host, out + "/7-paused.png")
                s.shape = .tall; WindowState.shared.sharing = true; await wait(1.6); shoot(host, out + "/8-share.png")
                s.shape = .wide; WindowState.shared.music = true; await wait(3); shoot(host, out + "/8-music.png")
                WindowState.shared.music = false; s.leave(); await wait(0.8)
            }
            s.needsPermission = true; await wait(0.6); shoot(host, out + "/9-permission.png"); s.needsPermission = false
            let asked = Task { await Gate.shared.ask("\(ToolCaller.outside("Claude Code")) wants to film Kea", "Kea is a web browser. Your tabs and the pages you are signed in to can end up in the film. It cannot pay, send or delete. This yes is for this film only.") }
            await wait(0.8); shoot(host, out + "/9-gate.png"); Gate.shared.answer(false); _ = await asked.value
            print("trouble:", s.trouble ?? "none")
            for p in SettingsWindow.Page.allCases {
                let v = NSHostingView(rootView: SettingsWindow.view(p).frame(width: 600, height: 560).background(dark ? Color(white: 0.15) : Color(white: 0.96)))
                let w2 = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 560), styleMask: [.borderless], backing: .buffered, defer: false)
                w2.contentView = v; w2.alphaValue = 0; w2.orderFrontRegardless()
                await wait(0.9); shoot(v, out + "/settings-\(p.title).png"); w2.orderOut(nil)
            }
            exit(0)
        }
        app.run()
    }

    /// The real window with its real glass, behind all others and without taking the keyboard: `--lab window <saved film's folder or -> <folder> [dark|light] [WxH]`.
    /// Only for a home of its own. `only=home,film,share,music,tall,cards,settings,work` takes just those. Work films the address in `on=`.
    static func window(_ a: [String]) {
        guard AppInfo.testHome != nil else { print("needs MATINEE_HOME"); exit(1) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Drawing.behind = true
        let out = a[2], size = a.compactMap { s -> CGSize? in let p = s.split(separator: "x").compactMap { Double($0) }; return p.count == 2 ? CGSize(width: p[0], height: p[1]) : nil }.first ?? CGSize(width: 1240, height: 800)
        if a.contains("dark") { app.appearance = NSAppearance(named: .darkAqua) } else if a.contains("light") { app.appearance = NSAppearance(named: .aqua) }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        MainWindow.show()
        let s = Studio.shared, w = WindowState.shared
        func wait(_ t: Double) async { try? await Task.sleep(for: .seconds(t)) }
        func shot(_ name: String, _ window: NSWindow? = nil) {
            guard let n = (window ?? s.window)?.windowNumber else { return }
            let file = out + "/" + name + ".png"
            try? FileManager.default.removeItem(atPath: file)
            // The window server refuses now and then.
            for _ in 0..<4 where !FileManager.default.fileExists(atPath: file) {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-o", "-l\(n)", file]; p.standardError = FileHandle.nullDevice
                try? p.run(); p.waitUntilExit()
            }
            print("picture", name)
        }
        Task { @MainActor in
            s.window?.setFrame(NSRect(origin: NSPoint(x: 60, y: 60), size: size), display: true)
            let only = a.first { $0.hasPrefix("only=") }.map { Set($0.dropFirst(5).split(separator: ",").map(String.init)) }, address = a.first { $0.hasPrefix("on=") }.map { String($0.dropFirst(3)) }
            func on(_ k: String) -> Bool { only?.contains(k) ?? (k != "work") }
            if on("home") {
                await wait(4.5); shot("1-home")
                if let app = MacApps.shared.all.dropFirst().first { Maker.shared.pick(app); await wait(0.8); shot("1-home-app"); Maker.shared.app = nil }
                w.picking = true; await wait(1.2); shot("1-home-picker", NSApp.windows.first { $0 !== s.window && $0.isVisible && $0.className.contains("Popover") }); w.picking = false; await wait(0.4)
                s.trouble = "This page did not open. Look at the address and try again."; await wait(3.4); shot("1-home-trouble"); s.trouble = nil
            }
            if !(only ?? ["film"]).isDisjoint(with: ["film", "share", "music", "tall"]), let data = try? Data(contentsOf: URL(fileURLWithPath: a[1] + "/film.json")), let f = try? JSONDecoder().decode(SavedFilm.self, from: data) {
                s.open(f)
                while s.phase != .film { await wait(0.02) }
                await wait(2.6)
                if on("film") { s.toast = .init(text: "New pointer: Sun"); await wait(0.6); shot("2-film") }
                if let t = s.scene?.film.time { s.seek(t * 0.36) }
                if on("share") { w.sharing = true; await wait(1.8); shot("3-share"); w.sharing = false }
                if on("music") {
                    w.music = true; await wait(4); shot("4-music")
                    if let e = MusicDesk.shared.list.find("", mood: .bright, most: 9).first { _ = await s.take { try await MusicDesk.shared.fetch(e) }.value; await wait(1.2); shot("4-music-song"); w.music = false; await wait(1); shot("4-options-song"); w.sharing = true; await wait(1.6); shot("4-share-song"); w.sharing = false }
                    w.music = false
                }
                if on("tall") { s.shape = .tall; w.side = false; await wait(1.4); shot("5-tall"); s.shape = .wide; w.side = nil }
                s.leave(); await wait(0.9)
            }
            if on("work"), let address {
                s.make(address, askedBy: nil)
                var asked = false, filmed = 0, n = 0
                while s.worker != nil, s.trouble == nil, n < 700 {
                    await wait(0.1); n += 1
                    if n % 20 == 0 { print(n / 10, s.saying) }
                    if n == 12 { shot("9-work-begins") }
                    if s.question != nil, !asked { asked = true; await wait(1.5); shot("9-work-question") }
                    if s.saying.hasPrefix("Clicking"), filmed < 1 { filmed += 1; await wait(0.8); shot("9-work-filming") }
                }
                print("trouble:", s.trouble ?? "none")
                if s.phase == .film { await wait(1); shot("9-work-curtain"); await wait(2.5); shot("9-work-done"); s.leave(); await wait(1.5); shot("9-home-after") }
            }
            if on("cards") {
                s.needsPermission = true; await wait(0.9); shot("6-permission"); s.needsPermission = false
                let asked = Task { await Gate.shared.ask("\(ToolCaller.outside("Claude Code")) wants to film Kea", "Kea is a web browser. Your tabs and the pages you are signed in to can end up in the film. It cannot pay, send or delete. This yes is for this film only.") }
                await wait(0.9); shot("7-gate"); Gate.shared.answer(false); _ = await asked.value
            }
            if only?.contains("updates") == true {
                // With a stand-in for GitHub: found, on its way, ready, and gone wrong.
                let u = Updater.shared
                @MainActor func page(_ name: String) async { SettingsWindow.open(.updates); await wait(1.2); shot("8-updates-\(name)", SettingsWindow.window) }
                await page("before")
                Store.shared.settings.autoUpdate = false; await u.check(); await page("found")
                if case .available(let i) = u.phase { let t = Task { await u.download(i) }; await wait(0.3); shot("8-updates-coming", SettingsWindow.window); await t.value; Store.shared.settings.autoUpdate = true; await page("ready") } else { await page("trouble") }
            }
            if on("settings") { for p in SettingsWindow.Page.allCases { SettingsWindow.open(p); await wait(1.2); shot("8-settings-\(p)", SettingsWindow.window) } }
            exit(0)
        }
        app.run()
    }
}
