import AppKit
import AVFoundation
import MatineeCore
import Observation
import UniformTypeIdentifiers

/// Where the songs are kept: free ones from a website, loaded once, and the user's own.
@MainActor @Observable final class MusicDesk {
    static let shared = MusicDesk()
    nonisolated static let folder = AppInfo.home.appendingPathComponent("Music")
    private nonisolated static let listFile = folder.appendingPathComponent("songs.json"), yoursFile = folder.appendingPathComponent("yours.json")
    private nonisolated static let web: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12; c.timeoutIntervalForResource = 90
        c.httpAdditionalHeaders = ["User-Agent": "VideoMaker/1.0 (Macintosh)"]
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private(set) var list = SongList()
    private(set) var yours: [Song] = []
    /// The song that is on its way, by its id or file, and how much of it is there.
    private(set) var loading: String?
    private(set) var part = 0.0
    private(set) var trouble: String?
    @ObservationIgnored private var heard: [String: BeatFinder] = [:]
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var rests: [String: Task<Bool, Never>] = [:]

    private init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: Self.yoursFile), let y = try? JSONDecoder().decode([Song].self, from: d) { yours = y.filter { FileManager.default.fileExists(atPath: Self.place(of: $0).path) } }
    }

    /// Only the last part of the name counts, so a film's file can never point out of the folder.
    nonisolated static func place(of song: Song) -> URL {
        let whole = whole(song), head = head(of: whole)
        return !FileManager.default.fileExists(atPath: whole.path) && FileManager.default.fileExists(atPath: head.path) ? head : whole
    }
    /// Always inside the music folder, whatever a saved film says.
    private nonisolated static func whole(_ song: Song) -> URL { folder.appendingPathComponent(URL(fileURLWithPath: song.file).lastPathComponent) }
    /// The first minute or so of a song. It is enough for a film, and there long before the rest.
    private nonisolated static func head(of whole: URL) -> URL { whole.deletingLastPathComponent().appendingPathComponent("head-" + whole.lastPathComponent) }
    /// All of the song is on this Mac.
    func isWhole(_ song: Song) -> Bool { FileManager.default.fileExists(atPath: Self.whole(song).path) }

    // MARK: The list

    /// Reads the list of free songs: the kept one at once, a new one when that is a week old.
    func open() async {
        if let r = reading { return await r.value }
        let task = Task {
            let age = (try? FileManager.default.attributesOfItem(atPath: Self.listFile.path)[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? .infinity
            if list.entries.isEmpty, let kept = await Self.read(nil) { list = kept }
            if age > 7 * 86400 || list.entries.isEmpty {
                if let new = await Self.read(SongList.home) { list = new; trouble = nil }
                else if list.entries.isEmpty { trouble = "The free songs could not be loaded. Is the Mac online?" }
            }
        }
        reading = task
        await task.value
        reading = nil
    }

    private nonisolated static func read(_ from: URL?) async -> SongList? {
        guard let from else { return (try? Data(contentsOf: listFile)).flatMap { try? SongList(json: $0) } }
        guard let (data, answer) = try? await web.data(from: from), (answer as? HTTPURLResponse)?.statusCode == 200, data.count < 20_000_000, let new = try? SongList(json: data), new.entries.count > 20 else { return nil }
        try? data.write(to: listFile, options: .atomic)
        return new
    }

    // MARK: Songs

    /// Loads a free song, listens to it and finds the place where a film begins.
    func fetch(_ e: SongList.Entry) async throws -> Song {
        loading = e.id; part = 0
        defer { if loading == e.id { loading = nil } }
        var song = Song(title: e.title, artist: SongList.artist, file: Self.name(for: e.link), link: e.link.absoluteString, licence: SongList.licence, licenceLink: SongList.licenceLink, bpm: e.bpm > 0 ? BeatFinder.fold(e.bpm) : 112, length: e.length)
        try await bring(song)
        try await fit(&song, said: e.bpm > 0 ? e.bpm : nil, near: nil)
        return song
    }

    private static func name(for link: URL) -> String {
        "free-" + String((link.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? "song").map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }.prefix(70)) + ".mp3"
    }

    /// The song can be played after this: all of it, or its first minute with the rest on its way. A free one that was cleared away is loaded again.
    func bring(_ song: Song) async throws {
        let place = Self.place(of: song)
        if FileManager.default.fileExists(atPath: place.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: place.path)
            if !isWhole(song) { rest(of: song) }
            return
        }
        let link = try Self.link(of: song), whole = Self.whole(song)
        // The rest of the song before can wait: it goes on when that song is used again.
        for t in rests.values { t.cancel() }
        do {
            let got = try await Loader.load(link, upTo: 2_000_000) { [weak self] p in if self?.loading == song.link { self?.part = p } }
            let all = got.data.count >= got.size
            // Listened to before it is kept, under the name of a song so that the Mac knows what it is.
            let part = Self.folder.appendingPathComponent("part-\(UUID().uuidString).mp3")
            try got.data.write(to: part)
            do { heard[song.file] = try await Self.listen(part) } catch { try? FileManager.default.removeItem(at: part); throw error }
            let to = all ? whole : Self.head(of: whole)
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.moveItem(at: part, to: to)
            if !all { rest(of: song) }
        } catch let e as StageError { throw e } catch let e as SongError { throw e } catch is CancellationError { throw CancellationError() } catch {
            throw StageError("“\(song.title)” could not be loaded. Is the Mac online?")
        }
    }

    private static func link(of song: Song) throws -> URL {
        guard let link = song.link.flatMap(URL.init(string:)), link.scheme == "https", link.host() == SongList.home.host() else { throw StageError("The file of “\(song.title)” is not there any more.") }
        return link
    }

    /// Loads what is missing of a song, a minute or so at a time, without anybody waiting for it.
    @discardableResult private func rest(of song: Song) -> Task<Bool, Never> {
        if let t = rests[song.file] { return t }
        let t = Task { () -> Bool in
            defer { rests[song.file] = nil; wanted[song.file] = nil }
            let whole = Self.whole(song), head = Self.head(of: whole), files = FileManager.default
            guard let link = try? Self.link(of: song), var have = try? Data(contentsOf: head) else { return false }
            while true {
                guard let got = try? await Loader.load(link, after: have, upTo: have.count + 4 * Loader.piece, side: 4, progress: { _ in }), got.data.count > have.count else { return false }
                have = got.data
                let all = have.count >= got.size, part = Self.folder.appendingPathComponent("part-\(UUID().uuidString).mp3")
                guard (try? have.write(to: part)) != nil else { return false }
                // Listened to when it is all there, or when somebody waits for this part. A film that is open goes on with what it began with.
                let needed = wanted[song.file].map { $0 > heard[song.file]?.length ?? 0 } ?? false
                if all || needed {
                    guard let ear = try? await Self.listen(part) else { try? files.removeItem(at: part); return false }
                    heard[song.file] = ear
                }
                do { if all { try files.moveItem(at: part, to: whole) } else { _ = try files.replaceItemAt(head, withItemAt: part) } } catch { try? files.removeItem(at: part); return false }
                if all || needed { grown += 1 }
                if all { return true }
            }
        }
        rests[song.file] = t
        return t
    }
    /// How far somebody needs a song that is still on its way.
    @ObservationIgnored private var wanted: [String: Double] = [:]
    /// Goes up when more of a song is there.
    private(set) var grown = 0

    /// Waits until the song is there up to this second.
    func reach(_ song: Song, to second: Double) async throws {
        guard song.link != nil else { return }
        while !isWhole(song), try await sound(of: song).length < second {
            wanted[song.file] = max(second, wanted[song.file] ?? 0)
            let before = grown, t = rest(of: song)
            while grown == before, rests[song.file] != nil { try await Task.sleep(for: .milliseconds(60)) }
            if grown == before, await !t.value { throw StageError("The rest of “\(song.title)” could not be loaded. Is the Mac online?") }
        }
    }

    private nonisolated static func listen(_ url: URL) async throws -> BeatFinder { try await Task.detached(priority: .userInitiated) { try await BeatFinder(url) }.value }

    /// What the song sounds like: its shape for the eye, its beats for the film.
    func sound(of song: Song) async throws -> BeatFinder {
        if let h = heard[song.file] { return h }
        let h = try await Self.listen(Self.place(of: song))
        if heard.count > 24 { heard.removeAll() }
        heard[song.file] = h
        return h
    }

    /// Lays the film's beginning on a bar: the one next to `near`, or where the song gets going.
    func fit(_ song: inout Song, said: Double?, near: Double?) async throws {
        // Another part of the song: that part has to be there, and enough after it to hear the beat.
        if let near { try await reach(song, to: near + 45) }
        let ear = try await sound(of: song), told = said ?? (near == nil ? nil : song.bpm)
        let fit = await Task.detached(priority: .userInitiated) { ear.fit(said: told, near: near) }.value
        song.bpm = fit.bpm; song.start = fit.start; song.gain = ear.gain
        if song.link == nil || isWhole(song) { song.length = ear.length }
    }

    // MARK: The user's own

    nonisolated static func isSong(_ url: URL) -> Bool { url.isFileURL && UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true }

    /// A file of the user's own. It is copied, so the film keeps it when the first one is moved.
    func add(_ url: URL) async throws -> Song {
        guard FileManager.default.fileExists(atPath: url.path) else { throw StageError("There is no file at \(url.path).") }
        guard Self.isSong(url), (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { throw StageError("That is not a song. MP3, M4A, WAV, AIFF and FLAC work.") }
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        loading = "own"
        defer { if loading == "own" { loading = nil } }
        let ear = try await Self.listen(url), about = await Self.about(url)
        let title = about.title.isEmpty ? url.deletingPathExtension().lastPathComponent : about.title
        if let same = yours.first(where: { $0.title == title && abs($0.length - ear.length) < 0.01 }) { return same }
        var song = Song(title: String(title.prefix(90)), artist: String(about.artist.prefix(90)), file: "own-\(UUID().uuidString.prefix(8)).\(url.pathExtension.lowercased())", length: ear.length)
        try FileManager.default.copyItem(at: url, to: Self.place(of: song))
        heard[song.file] = ear
        try await fit(&song, said: nil, near: nil)
        yours.insert(song, at: 0)
        keep()
        return song
    }

    private nonisolated static func about(_ url: URL) async -> (title: String, artist: String) {
        let all = (try? await AVURLAsset(url: url).load(.commonMetadata)) ?? []
        func text(_ key: AVMetadataIdentifier) async -> String { ((try? await AVMetadataItem.metadataItems(from: all, filteredByIdentifier: key).first?.load(.stringValue)) ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        return (await text(.commonIdentifierTitle), await text(.commonIdentifierArtist))
    }

    func forget(_ song: Song) { yours.removeAll { $0.file == song.file }; keep() }
    private func keep() { if let d = try? JSONEncoder().encode(yours) { try? d.write(to: Self.yoursFile, options: .atomic) } }

    /// Songs that no film uses go after two weeks. The user's own stay as long as they are in the list.
    func sweep() {
        let used = Set(Store.shared.films.compactMap(\.plan.song?.file) + yours.map(\.file))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? [] where (name.hasPrefix("free-") || name.hasPrefix("head-") || name.hasPrefix("own-") || name.hasPrefix("part-")) && !used.contains(name) && !(name.hasPrefix("head-") && used.contains(String(name.dropFirst(5))) && !FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent(String(name.dropFirst(5))).path)) {
            let url = Self.folder.appendingPathComponent(name)
            if let d = try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, Date().timeIntervalSince(d) > 14 * 86400 { try? FileManager.default.removeItem(at: url) }
        }
    }

    // MARK: Picking one

    /// A song that suits what is filmed. Not one of the last films' songs, if there are others.
    func pick(for about: String, mood: SongList.Mood? = nil, not now: String? = nil) async throws -> Song {
        await open()
        let last = Set(Store.shared.films.prefix(8).compactMap(\.plan.song?.link) + [now].compactMap { $0 })
        let good = list.find(mood: mood ?? .suits(about), most: 14), fresh = good.filter { !last.contains($0.id) }
        guard var tries = Optional((fresh.isEmpty ? good : fresh).prefix(7).shuffled()), !tries.isEmpty else { throw StageError(trouble ?? "There is no song for that.") }
        var wrong: (any Error)?
        // One that cannot be loaded or played is no reason for a film without music.
        while !tries.isEmpty, tries.count > 4 || wrong == nil {
            do { return try await fetch(tries.removeFirst()) } catch is CancellationError { throw CancellationError() } catch { wrong = error }
        }
        throw wrong ?? StageError("There is no song for that.")
    }
}

/// Loads a file in pieces. The website is quick on one line and slow on the next: a piece that takes too long is asked for again on a new one.
private enum Loader {
    static let piece = 384 * 1024
    private static func line() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15; c.timeoutIntervalForResource = 60
        c.httpAdditionalHeaders = ["User-Agent": "VideoMaker/1.0 (Macintosh)"]
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }

    /// `after`: what is there already. `side`: how many pieces come at the same time.
    static func load(_ link: URL, after: Data = Data(), upTo: Int = .max, side: Int = 3, progress: @escaping @MainActor (Double) -> Void) async throws -> (data: Data, size: Int) {
        let first = try await get(link, after.count)
        guard first.size > 20_000, first.size < 80_000_000 else { throw StageError("That is not a song.") }
        // Nearly all of it is as good as all of it.
        let end = upTo > first.size - piece ? first.size : upTo, from = after.count + first.data.count
        let starts = Array(stride(from: from, to: end, by: piece)), count = Double(starts.count + 1)
        var got: [Int: Data] = [:]
        await progress(1 / count)
        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            var next = 0
            func more() { if next < starts.count { let s = starts[next]; next += 1; group.addTask { (s, try await get(link, s).data) } } }
            for _ in 0..<side { more() }
            while let (s, d) = try await group.next() { got[s] = d; more(); await progress(Double(got.count + 1) / count) }
        }
        var all = after + first.data
        for s in starts { guard let d = got[s], all.count == s else { throw StageError("The song came in parts that do not fit.") }; all += d }
        return (all, first.size)
    }

    private static func get(_ link: URL, _ from: Int) async throws -> (data: Data, size: Int) {
        var wrong: any Error = URLError(.timedOut)
        for patience in [7.0, 9, 14, 40] {
            try Task.checkCancellation()
            let line = line()
            defer { line.invalidateAndCancel() }
            var ask = URLRequest(url: link)
            ask.setValue("bytes=\(from)-\(from + piece - 1)", forHTTPHeaderField: "Range")
            let request = ask
            do {
                return try await withThrowingTaskGroup(of: (Data, Int).self) { group in
                    group.addTask {
                        let (data, answer) = try await line.data(for: request)
                        guard let a = answer as? HTTPURLResponse, a.statusCode == 206, let size = a.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int($0) }), data.count == min(piece, size - from) else { throw URLError(.badServerResponse) }
                        return (data, size)
                    }
                    group.addTask { try await Task.sleep(for: .seconds(patience)); throw URLError(.timedOut) }
                    defer { group.cancelAll() }
                    let one = try await group.next()!
                    return (one.0, one.1)
                }
            } catch { try Task.checkCancellation(); wrong = error; if (error as? URLError)?.code == .notConnectedToInternet { throw error } }
        }
        throw wrong
    }
}
