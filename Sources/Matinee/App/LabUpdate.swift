import AppKit
import MatineeCore

/// `--lab update <file> [quit]`: a whole update in a copy with a home of its own and a stand-in for GitHub (MATINEE_UPDATE_URL).
/// It writes what happens into the file. After its restart it runs once more, and says which version it is then.
@MainActor extension Lab {
    static func update(_ a: [String]) {
        guard AppInfo.testHome != nil else { print("needs MATINEE_HOME"); exit(1) }
        let app = NSApplication.shared, delegate = AppDelegate(), file = a[1]
        Drawing.behind = true
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        func say(_ t: String) {
            if !FileManager.default.fileExists(atPath: file) { FileManager.default.createFile(atPath: file, contents: nil) }
            guard let h = FileHandle(forWritingAtPath: file) else { return }
            h.seekToEndOfFile(); h.write(Data((t + "\n").utf8)); try? h.close()
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            say("this is \(AppInfo.version)" + (Store.shared.settings.updateTrouble.map { ", trouble: \($0)" } ?? ""))
            await Updater.shared.check()
            say(Updater.shared.title + " | " + Updater.shared.detail)
            guard case .ready = Updater.shared.phase else { exit(0) }
            if a.contains("quit") { NSApp.terminate(nil) } else { Updater.shared.restart() }
            say("did not quit"); exit(1)
        }
        withExtendedLifetime(delegate) { app.run() }
    }
}
