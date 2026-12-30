import AppKit
import MatineeCore
import Security

/// Keeps Matinee up to date from its releases on GitHub, the way Kea does.
///
/// It looks a little after the start and then every six hours, never while a film is being made. With "Install updates by
/// themselves" on, a new version is fetched and checked in the background and put in place when Matinee quits.
/// Only a copy signed by the same developer as the running one is taken. A changed or look-alike one is refused, and macOS keeps
/// the yes for Screen Recording and Accessibility.
@MainActor @Observable final class Updater {
    static let shared = Updater()

    enum Phase: Equatable { case idle, checking, upToDate, available(ReleaseInfo), downloading(ReleaseInfo, Double), ready(ReleaseInfo, URL), failed(String) }

    private(set) var phase = Phase.idle
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var reopen = false
    /// The version the user was told about, so they hear of it once.
    @ObservationIgnored private var told = ""

    private static let folder = AppInfo.home.appendingPathComponent("Updates")

    private static func stamp(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
    /// A test copy can be pointed at a stand-in for GitHub.
    private static let testFeed = AppInfo.testHome == nil ? nil : ProcessInfo.processInfo.environment["MATINEE_UPDATE_URL"].flatMap(URL.init(string:))
    private static var feed: URL? { testFeed ?? stamp("MatineeReleases").flatMap { URL(string: "https://api.github.com/repos/\($0)/releases/latest") } }

    /// Only released copies update themselves. One built on this Mac is being worked on, and a release must not replace it.
    let enabled = stamp("MatineeUpdates") == "on" || testFeed != nil

    // MARK: Looking

    func start() {
        guard enabled, watch == nil else { return }
        try? FileManager.default.removeItem(at: Self.folder)
        watch = Task {
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                while Studio.shared.worker != nil || Studio.shared.saving != nil { try? await Task.sleep(for: .seconds(60)) }
                await check()
                tell()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    private var busy: Bool { switch phase { case .checking, .downloading: true; default: false } }

    /// Asks GitHub for the newest version, and fetches it when updates install by themselves.
    func check() async {
        guard enabled, !busy, let feed = Self.feed else { return }
        let before = phase
        phase = .checking
        do {
            let (data, response) = try await URLSession.shared.data(for: request(feed, wait: 30))
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw UpdateError(code == 404 ? "There is no released version yet." : code == 403 || code == 429 ? "GitHub is busy. Try again in an hour." : "GitHub answered \(code).") }
            let info = try ReleaseInfo.parse(data)
            Store.shared.settings.updateChecked = Date()
            guard ReleaseInfo.isNewer(info.version, than: AppInfo.version) else { phase = .upToDate; return }
            if case .ready(let r, _) = before, r.version == info.version { phase = before; return }
            phase = .available(info)
            if Store.shared.settings.autoUpdate { await download(info) }
        } catch {
            // What is already here and checked stays good without a line to GitHub.
            if case .ready = before { phase = before } else { phase = .failed(error.localizedDescription) }
        }
    }

    /// A short word in the window, once for each version.
    private func tell() {
        switch phase {
        case .ready(let i, _) where told != i.version: told = i.version; Studio.shared.show(Store.shared.settings.autoUpdate ? "Matinee \(i.version) is ready. It goes in place when you quit." : "Matinee \(i.version) is ready to install.")
        case .available(let i) where told != i.version: told = i.version; Studio.shared.show("Matinee \(i.version) is out. Get it in Settings › Updates.")
        default: break
        }
    }

    private func request(_ url: URL, wait: Double) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: wait)
        r.setValue("Matinee/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        return r
    }

    // MARK: Fetching

    func download(_ info: ReleaseInfo) async {
        guard !busy else { return }
        phase = .downloading(info, 0)
        do {
            if let why = Self.stuck { throw UpdateError(why) }
            guard let zip = info.zip else { throw UpdateError("Matinee \(info.version) has no file for this Mac yet.") }
            let files = FileManager.default, place = Self.folder.appendingPathComponent(info.version)
            try? files.removeItem(at: Self.folder)
            try files.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = place.appendingPathComponent("Matinee.zip")
            try files.moveItem(at: try await fetch(zip) { [weak self] in self?.phase = .downloading(info, $0) }, to: file)
            try await Self.unpack(file, to: place)
            try? files.removeItem(at: file)
            let app = place.appendingPathComponent("Matinee.app")
            try await Task.detached { try Self.verify(app, version: info.version) }.value
            phase = .ready(info, app)
        } catch {
            try? FileManager.default.removeItem(at: Self.folder)
            phase = .failed(error.localizedDescription)
        }
    }

    private final class Load: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        var task: URLSessionTask?
        func urlSession(_ s: URLSession, didCreateTask t: URLSessionTask) { task = t }
    }

    private func fetch(_ url: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let load = Load(), most: Int64 = 500_000_000
        let look = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let t = load.task else { continue }
                // Matinee is a few megabytes. Anything far bigger is not Matinee.
                if t.countOfBytesReceived > most { t.cancel() }
                progress(t.progress.fractionCompleted)
            }
        }
        defer { look.cancel() }
        let (file, response) = try await URLSession.shared.download(for: request(url, wait: 60), delegate: load)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { try? FileManager.default.removeItem(at: file); throw UpdateError("The download did not start (\((response as? HTTPURLResponse)?.statusCode ?? 0)).") }
        return file
    }

    nonisolated private static func unpack(_ zip: URL, to place: URL) async throws {
        try await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-x", "-k", zip.path, place.path]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            if p.terminationStatus != 0 { throw UpdateError("The download is damaged.") }
        }.value
    }

    // MARK: Checking what came

    /// It must be Matinee, of the version the release names, made for this macOS, and signed by the same developer as this copy.
    nonisolated static func verify(_ app: URL, version: String) throws {
        guard let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")), plist["CFBundleIdentifier"] as? String == AppInfo.bundleID else { throw UpdateError("The download is not Matinee.") }
        guard plist["CFBundleShortVersionString"] as? String == version else { throw UpdateError("The download is not Matinee \(version).") }
        if let least = plist["LSMinimumSystemVersion"] as? String {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            guard !ReleaseInfo.isNewer(least, than: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)") else { throw UpdateError("Matinee \(version) needs macOS \(least).") }
        }
        var me: SecCode?, mine: SecStaticCode?, about: CFDictionary?, rule: SecRequirement?
        // The rule names this app and its developer's team. A copy signed for one Mac only has no team, and cannot tell who made the other one.
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopySigningInformation(mine, SecCSFlags(rawValue: kSecCSSigningInformation), &about) == errSecSuccess,
              (about as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] is String,
              SecCodeCopyDesignatedRequirement(mine, [], &rule) == errSecSuccess, let rule
        else { throw UpdateError("This copy cannot check updates. Download Matinee again.") }
        var code: SecStaticCode?
        let all = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code, SecStaticCodeCheckValidity(code, all, rule) == errSecSuccess
        else { throw UpdateError("The download is not signed by Matinee’s maker, so it was thrown away.") }
    }

    /// Why this copy cannot be replaced, if it cannot.
    private static var stuck: String? {
        let app = Bundle.main.bundleURL
        if app.path.hasPrefix("/Volumes/"), !FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) { return "Matinee runs from its disk image. Drag it to Applications first." }
        if app.path.contains("/AppTranslocation/") { return "Move Matinee to Applications and open it again. Then it can update itself." }
        if !FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) { return "You may not change the folder Matinee is in. Ask who looks after this Mac to update it." }
        return nil
    }

    // MARK: Putting it in place

    /// Quits, puts the new version in place and opens it. If quitting is called off, nothing has changed.
    func restart() {
        guard case .ready = phase else { return }
        reopen = true
        NSApp.terminate(nil)
        reopen = false
    }

    func installAndRestart(_ info: ReleaseInfo) async {
        await download(info)
        restart()
    }

    /// Called when Matinee is really quitting. The programs in use stay whole until they end: only the names of the two copies change places.
    func finish() {
        guard case .ready(let info, let new) = phase, reopen || Store.shared.settings.autoUpdate else { return }
        let old = Bundle.main.bundleURL
        do {
            // It has been lying on the disk since it was checked.
            try Self.verify(new, version: info.version)
            try Self.swap(new, into: old)
            Store.shared.settings.updateTrouble = nil
        } catch { Store.shared.settings.updateTrouble = "Matinee \(info.version) could not be put in place: \(error.localizedDescription)" }
        try? FileManager.default.removeItem(at: Self.folder)
        if reopen { Self.openAgain(old) }
    }

    /// At no moment is there no Matinee: the two change places in one step.
    nonisolated static func swap(_ new: URL, into old: URL) throws {
        let files = FileManager.default
        let beside = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: old, create: true)
        defer { try? files.removeItem(at: beside) }
        let fresh = beside.appendingPathComponent(old.lastPathComponent)
        try files.moveItem(at: new, to: fresh)
        if renamex_np(fresh.path, old.path, UInt32(RENAME_SWAP)) == 0 { return }
        guard errno == ENOTSUP || errno == EINVAL else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        // A disk that cannot do that in one step.
        _ = try files.replaceItemAt(old, withItemAt: fresh)
    }

    /// A small helper waits for this copy to end, then opens the new one.
    private static func openAgain(_ app: URL) {
        var open = ["/usr/bin/open", app.path]
        if let home = AppInfo.testHome {
            open = ["/usr/bin/open", "-n", "-g", "--env", "MATINEE_HOME=\(home)", "--env", "MATINEE_UPDATE_URL=\(testFeed?.absoluteString ?? "")", app.path, "--args"] + CommandLine.arguments.dropFirst()
        }
        let wait = #"pid="$1"; shift; for _ in $(seq 1 300); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done; "$@" || { sleep 1; "$@"; }"#
        spawn(["/bin/bash", "-c", wait, "matinee-open", String(ProcessInfo.processInfo.processIdentifier)] + open)
    }

    /// Starts a program in a group of its own, so it goes on after Matinee has quit.
    private static func spawn(_ words: [String]) {
        var how: posix_spawnattr_t?, files: posix_spawn_file_actions_t?
        posix_spawnattr_init(&how); posix_spawn_file_actions_init(&files)
        defer { posix_spawnattr_destroy(&how); posix_spawn_file_actions_destroy(&files) }
        posix_spawnattr_setflags(&how, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&how, 0)
        for fd: Int32 in 0...2 { posix_spawn_file_actions_addopen(&files, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0) }
        var argv = words.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let said = posix_spawn(&pid, words[0], &files, &how, &argv, environ)
        if said != 0 { NSLog("Matinee: could not open again: \(String(cString: strerror(said)))") }
    }
}
