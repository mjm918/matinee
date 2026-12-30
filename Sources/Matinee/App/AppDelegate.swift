import AppKit
import MatineeCore
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var studio: Studio { .shared }

    func applicationWillFinishLaunching(_ n: Notification) { NSApp.mainMenu = menu() }

    func applicationDidFinishLaunching(_ n: Notification) {
        Door.shared.sync()
        AgentSetupModel.shared.refreshGuides()
        MusicDesk.shared.sweep()
        MainWindow.show()
        Updater.shared.start()
    }

    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { MainWindow.show(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { false }
    func applicationSupportsSecureRestorableState(_ a: NSApplication) -> Bool { true }

    /// An app dropped on the icon in the Dock. Any program can ask for this too, so it only goes into the box: the user starts the film.
    func application(_ a: NSApplication, open urls: [URL]) {
        guard let u = urls.first else { return }
        MainWindow.show()
        guard studio.worker == nil else { return studio.show("One film at a time. This one is not done yet.") }
        guard studio.mayLeave() else { return }
        Maker.shared.place(u)
    }

    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard studio.phase == .work || studio.saving != nil else { return .terminateNow }
        let q = NSAlert()
        q.messageText = studio.saving != nil ? "The film is still being saved" : "The film is not finished"
        q.informativeText = "If you quit now, it is lost."
        q.addButton(withTitle: "Keep Going"); q.addButton(withTitle: "Quit")
        return q.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ n: Notification) { if studio.phase == .work { studio.leave() }; Door.shared.server.stop(); Updater.shared.finish() }

    // MARK: The menu

    private func item(_ title: String, _ action: Selector?, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command, symbol: String? = nil, tag: Int = 0, to target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = flags; i.tag = tag; i.target = target
        if let symbol { i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return i
    }

    private func menu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) -> NSMenu { let m = NSMenu(title: title); items.forEach(m.addItem); let i = NSMenuItem(); i.submenu = m; main.addItem(i); return m }
        let line = { NSMenuItem.separator() }
        _ = add("Matinee", [item("About Matinee", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), symbol: "info.circle"), item("Check for Updates…", #selector(updates), symbol: "arrow.down.circle.fill", to: self), line(), item("Settings…", #selector(settings), ",", symbol: "gearshape.fill", to: self), line(),
                            item("Hide Matinee", #selector(NSApplication.hide(_:)), "h"), item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), item("Show All", #selector(NSApplication.unhideAllApplications(_:))), line(), item("Quit Matinee", #selector(NSApplication.terminate(_:)), "q")])
        _ = add("File", [item("New Film", #selector(newFilm), "n", symbol: "plus", to: self), item("Film an App…", #selector(filmApp), "o", symbol: "square.grid.2x2.fill", to: self), line(), item("Share…", #selector(share), "s", symbol: "square.and.arrow.up.fill", to: self), item("Save All Three", #selector(saveAll), "s", [.command, .shift], symbol: "square.and.arrow.down.fill", to: self), line(), item("Close", #selector(NSWindow.performClose(_:)), "w")])
        _ = add("Edit", [item("Undo", #selector(undoFilm), "z", symbol: "arrow.uturn.backward", to: self), line(), item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")])
        _ = add("Film", [item("Play or Pause", #selector(toggle), "p", symbol: "playpause.fill", to: self), item("Change It in Your Words", #selector(wish), "k", symbol: "text.cursor", to: self), line(),
                         item("Wide", #selector(shape(_:)), "1", tag: 0, to: self), item("Square", #selector(shape(_:)), "2", tag: 1, to: self), item("Tall", #selector(shape(_:)), "3", tag: 2, to: self), line(),
                         item("Music", #selector(music), "m", [.command, .shift], symbol: "music.note", to: self), item("Next Look", #selector(nextLook), "l", symbol: "cursorarrow", to: self), item("Look, Music and More", #selector(side), "i", [.command, .option], symbol: "slider.horizontal.3", to: self), line(), item("Shorter", #selector(shorter), "e", to: self), item("No Words", #selector(noWords), "e", [.command, .shift], to: self)])
        let w = add("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:))), item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]), line(), item("Matinee", #selector(showMain), "0", to: self)])
        NSApp.windowsMenu = w
        return main
    }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        let film = studio.phase == .film
        switch i.action {
        case #selector(shape(_:)): i.state = film && studio.shape.rawValue == i.tag ? .on : .off; return film
        case #selector(shorter): i.state = film && studio.film?.plan.short == true ? .on : .off; return film
        case #selector(noWords): i.state = film && studio.film?.plan.words == false ? .on : .off; return film
        case #selector(toggle): return studio.phase != .start
        case #selector(side): i.state = film && WindowState.shared.sideOpen ? .on : .off; return film
        case #selector(share), #selector(nextLook), #selector(music): return film
        case #selector(wish): return film && studio.worker == nil
        case #selector(saveAll): return film && studio.saving == nil
        case #selector(undoFilm): return NSApp.keyWindow?.firstResponder is NSText || studio.canUndo
        case #selector(filmApp): return studio.worker == nil
        case #selector(updates): i.title = Updater.shared.menuTitle; return true
        default: return true
        }
    }

    @objc private func settings() { SettingsWindow.open() }
    /// The page shows what is found. With a new version ready, this is the restart.
    @objc private func updates() {
        if case .ready = Updater.shared.phase { return Updater.shared.restart() }
        SettingsWindow.open(.updates)
        Task { await Updater.shared.check() }
    }
    @objc private func showMain() { MainWindow.show() }
    @objc private func newFilm() {
        MainWindow.show()
        guard studio.mayLeave() else { return }
        studio.leave(); WindowState.shared.ask += 1
    }
    @objc private func filmApp() { MainWindow.show(); if studio.phase == .start { WindowState.shared.picking = true } else { AppChooser.open() } }
    @objc private func share() { WindowState.shared.sharing.toggle() }
    @objc private func music() { WindowState.shared.music.toggle() }
    @objc private func side() { WindowState.shared.toggleSide() }
    @objc private func saveAll() { Files.save() }
    @objc private func toggle() { studio.toggle() }
    @objc private func wish() { WindowState.shared.wish += 1 }
    @objc private func shape(_ i: NSMenuItem) { if let s = Shape(rawValue: i.tag) { studio.shape = s } }
    @objc private func shorter() { studio.tweak(nil, at: 0) { $0.plan.short.toggle() } }
    @objc private func noWords() { studio.tweak(nil) { $0.plan.words.toggle() } }
    @objc private func nextLook() {
        guard let f = studio.film, let i = f.looks.firstIndex(where: { $0.id == f.look }) else { return }
        studio.use(look: f.looks[(i + 1) % f.looks.count].id)
    }
    /// The text field's own undo first, then the film's.
    @objc private func undoFilm() {
        if let t = NSApp.keyWindow?.firstResponder as? NSText, let u = t.undoManager, u.canUndo { u.undo() } else { studio.undo() }
    }
}
