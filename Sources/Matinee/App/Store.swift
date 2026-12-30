import AppKit
import MatineeCore
import Observation

enum AppInfo {
    static let bundleID = "app.matinee.desktop"
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0" }
    /// Set for test copies: they keep their own films, settings and keys.
    static let testHome: String? = ProcessInfo.processInfo.environment["MATINEE_HOME"].flatMap { $0.isEmpty ? nil : $0 }
    static let home: URL = {
        let url = testHome.map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Matinee")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }()
    /// Finished films go where the user looks for films.
    static let movies: URL = testHome.map { URL(fileURLWithPath: $0).appendingPathComponent("Movies") } ?? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Matinee")
}

/// The keys live in the Mac's Keychain, never in a settings file.
enum Keychain {
    private static let service = AppInfo.bundleID + (AppInfo.testHome.map { ".test." + URL(fileURLWithPath: $0).lastPathComponent } ?? "")

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func read(_ account: String) -> String {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    @discardableResult static func write(_ account: String, _ value: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        guard !value.isEmpty else { return true }
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

struct Settings: Codable, Equatable {
    var providers: [AISavedProvider] = []
    /// Who makes the films: "" picks the best one there is, "apple", "none", or a provider's name.
    var brain = ""
    var quality = Exporter.Quality.full
    /// New films get music.
    var music = true
    /// Outside agents may connect.
    var agents = true
    /// Websites the user signed in to for a film. What these keep stays; every other one is met fresh.
    var signedIn: [String] = []
    /// Apps the user said yes to when an agent named them, and "browser".
    var allowed: [String] = []
    /// New versions are fetched in the background and go in place when Matinee quits.
    var autoUpdate = true
    var updateChecked: Date?
    /// Why the last new version could not be put in place.
    var updateTrouble: String?

    init() {}
    init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        providers = (try? c.decode([AISavedProvider].self, forKey: .providers)) ?? []
        brain = (try? c.decode(String.self, forKey: .brain)) ?? ""
        quality = (try? c.decode(Exporter.Quality.self, forKey: .quality)) ?? .full
        agents = (try? c.decode(Bool.self, forKey: .agents)) ?? true
        music = (try? c.decode(Bool.self, forKey: .music)) ?? true
        allowed = (try? c.decode([String].self, forKey: .allowed)) ?? []
        signedIn = (try? c.decode([String].self, forKey: .signedIn)) ?? []
        autoUpdate = (try? c.decode(Bool.self, forKey: .autoUpdate)) ?? true
        updateChecked = try? c.decode(Date.self, forKey: .updateChecked)
        updateTrouble = try? c.decode(String.self, forKey: .updateTrouble)
    }
}

/// A film as it lies on the disk: its plan, its look, its takes.
struct SavedFilm: Codable, Identifiable {
    var id: String
    var made: Date
    /// The address or the app's place it was filmed from.
    var source: String
    var kind: StageKind
    var plan: FilmPlan
    /// All looks tried, and the one in use.
    var looks: [Look]
    var look: String
    var tint: String?
    /// The folder in Movies its files are in.
    var place: String?
    /// The user picked the website or app themself. Not known for films made before this was kept: then it counts as no.
    var picked: Bool?

    var folder: URL { Store.films.appendingPathComponent(id) }
    var poster: URL { folder.appendingPathComponent("poster.png") }
    var iconFile: URL { folder.appendingPathComponent("icon.png") }
}

@MainActor @Observable final class Store {
    static let shared = Store()
    nonisolated static let films = AppInfo.home.appendingPathComponent("Films")
    private static let file = AppInfo.home.appendingPathComponent("settings.json")

    var settings = Settings() { didSet { if settings != oldValue { save() } } }
    private(set) var films: [SavedFilm] = []

    private init() {
        if let data = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Settings.self, from: data) { settings = s }
        try? FileManager.default.createDirectory(at: Self.films, withIntermediateDirectories: true)
        reload()
    }

    private func save() { if let data = try? JSONEncoder().encode(settings) { try? data.write(to: Self.file, options: .atomic) } }

    func reload() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.films.path)) ?? []
        films = names.compactMap { name in
            let folder = Self.films.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("film.json")), let film = try? JSONDecoder().decode(SavedFilm.self, from: data) else { return nil }
            return film
        }.sorted { $0.made > $1.made }
    }

    func put(_ film: SavedFilm) {
        try? FileManager.default.createDirectory(at: film.folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(film) { try? data.write(to: film.folder.appendingPathComponent("film.json"), options: .atomic) }
        if let i = films.firstIndex(where: { $0.id == film.id }) { films[i] = film } else { films.insert(film, at: 0) }
    }

    /// Into the Trash, where it can be taken back from.
    func remove(_ film: SavedFilm) {
        try? FileManager.default.trashItem(at: film.folder, resultingItemURL: nil)
        films.removeAll { $0.id == film.id }
    }
}
