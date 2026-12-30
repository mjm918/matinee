import AppKit
import MatineeCore
import SwiftUI

private final class RootHost: NSHostingView<StudioView> {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The one window.
@MainActor final class MainWindow: NSObject, NSWindowDelegate {
    private static var one: MainWindow?
    let window: NSWindow
    private var keys: Any?

    static func show() {
        if one == nil { one = MainWindow() }
        if Drawing.behind { one?.window.orderBack(nil); return }
        one?.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    override init() {
        window = FrontWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "Matinee"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.isOpaque = false
        window.backgroundColor = .clear
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = NSSize(width: 820, height: 560)
        window.delegate = self
        // An empty toolbar gives the title bar its height, with the window buttons in the middle of it.
        let bar = NSToolbar(identifier: "matinee.main")
        window.toolbar = bar
        window.toolbarStyle = .unified
        let host = RootHost(rootView: StudioView())
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        window.center()
        window.setFrameAutosaveName("matinee.main")
        Studio.shared.window = window
        dress()
        watch()
        // Space plays and pauses, unless somebody is writing.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window, !(self.window.firstResponder is NSText), e.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return e }
            let s = Studio.shared
            switch e.keyCode {
            case 49 where s.phase != .start: s.toggle(); return nil
            case 53 where WindowState.shared.page != .options: WindowState.shared.page = .options; return nil
            case 123 where s.phase == .film: s.seek(max(0, FilmClock.shared.time - 1)); return nil
            case 124 where s.phase == .film: s.seek(min((s.scene?.film.time ?? 1) - 0.02, FilmClock.shared.time + 1)); return nil
            default: return e
            }
        }
    }

    /// The window is dark while a film plays, and on the start page it follows the newest film: its own buttons and every pane of glass go with it.
    private func dress() {
        let dark: Bool? = Studio.shared.phase == .film ? true : WindowState.tone?.dark
        window.appearance = dark.map { NSAppearance(named: $0 ? .darkAqua : .aqua)! }
    }

    private func watch() {
        withObservationTracking { _ = Studio.shared.phase; _ = WindowState.tone } onChange: { Task { @MainActor in
            self.dress()
            if Studio.shared.phase != .start { self.window.makeFirstResponder(nil) }
            self.watch()
        } }
    }

    // In full screen macOS draws the empty toolbar as a solid bar over the top. It is only there for the window buttons.
    func windowWillEnterFullScreen(_ n: Notification) { window.toolbar?.isVisible = false; WindowState.shared.isFull = true }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { window.toolbar?.isVisible = true; WindowState.shared.isFull = false }
    func windowWillExitFullScreen(_ n: Notification) { WindowState.shared.isFull = false }
    func windowDidExitFullScreen(_ n: Notification) { window.toolbar?.isVisible = true }
}
