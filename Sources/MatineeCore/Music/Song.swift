import Foundation

/// The song under a film. The film begins at `start`, which lies on a beat, so everything that is cut on the beat falls on the song's own.
public struct Song: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String
    /// Its file in the music folder.
    public var file: String
    /// Where it was loaded from. Nil: the user's own.
    public var link: String?
    /// The licence that asks for a credit, and its address. Nil: none is known.
    public var licence: String?
    public var licenceLink: String?
    /// Beats a minute, as a film counts them.
    public var bpm: Double
    public var start: Double
    public var length: Double
    /// How loud it is played, at most 1.
    public var gain: Double

    public init(title: String, artist: String = "", file: String, link: String? = nil, licence: String? = nil, licenceLink: String? = nil, bpm: Double = 112, start: Double = 0, length: Double, gain: Double = 1) {
        self.title = title; self.artist = artist; self.file = file; self.link = link; self.licence = licence; self.licenceLink = licenceLink
        self.bpm = bpm; self.start = start; self.length = length; self.gain = gain
    }

    /// It may only be used with a credit.
    public var needsCredit: Bool { licence != nil }

    /// The line that goes with the words to post.
    public var credit: String {
        "Music: “\(title)”" + (artist.isEmpty ? "" : " by \(artist)") + (licence.map { ", \($0)" } ?? "") + (licenceLink.map { ", \($0)" } ?? "")
    }

    /// One beat in seconds. Never so short or so long that a film cannot be cut on it.
    public var beat: Double { 60 / clamp(bpm.isFinite ? bpm : 112, 60, 180) }
}

/// The free songs of one website, as it lists them.
public struct SongList: Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public var title: String, link: URL, length: Double, bpm: Double
        public var feel: [String], instruments: [String], genre: String, about: String, added: String
        public var id: String { link.absoluteString }
    }

    public static let home = URL(string: "https://incompetech.com/music/royalty-free/pieces.json")!
    public static let artist = "Kevin MacLeod (incompetech.com)"
    public static let licence = "CC BY 4.0", licenceLink = "https://creativecommons.org/licenses/by/4.0/"

    /// What a launch film may feel like.
    public enum Mood: String, CaseIterable, Codable, Sendable {
        case bright, calm, driving, epic, playful
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

        var feels: Set<String> {
            switch self {
            case .bright: ["Bright", "Uplifting", "Bouncy"]
            case .calm: ["Calming", "Relaxed"]
            case .driving: ["Driving", "Grooving"]
            case .epic: ["Epic", "Uplifting", "Driving"]
            case .playful: ["Bouncy", "Bright", "Humorous"]
            }
        }
        var speed: ClosedRange<Double> {
            switch self { case .bright: 96...132; case .calm: 76...112; case .driving: 100...132; case .epic: 80...140; case .playful: 96...140 }
        }

        /// What suits a product, from the words it says about itself.
        public static func suits(_ about: String) -> Mood {
            let words = about.lowercased().split { !$0.isLetter }.map(String.init)
            func count(_ stems: [String]) -> Int { words.reduce(0) { n, w in n + (stems.contains { w.hasPrefix($0) } ? 1 : 0) } }
            let all: [(Mood, Int)] = [
                (.calm, count(["meditat", "sleep", "calm", "journal", "diary", "mindful", "health", "wellness", "yoga", "breath", "garden", "plant", "reading", "poem", "quiet", "relax", "focus"])),
                (.playful, count(["game", "kid", "child", "draw", "paint", "sketch", "whiteboard", "doodle", "fun", "pet", "cook", "recipe", "party", "sticker", "emoji", "toy"])),
                (.driving, count(["developer", "code", "coding", "api", "deploy", "analytic", "data", "security", "infrastructure", "terminal", "server", "monitor", "performance", "fast", "engineer", "agent", "workflow", "automat"])),
            ]
            guard let best = all.max(by: { $0.1 < $1.1 }), best.1 >= 2 else { return .bright }
            return best.0
        }
    }

    public var entries: [Entry]
    public init(_ entries: [Entry] = []) { self.entries = entries }

    /// Reads the website's own list. Only songs that lie on that website and carry the licence are taken.
    public init(json data: Data) throws {
        struct Row: Decodable { var title: String?, url: String?, length: String?, bpm: String?, feel: String?, instruments: String?, genre: String?, description: String?, uploaded: String?, license: String? }
        func list(_ s: String?) -> [String] { (s ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        entries = try JSONDecoder().decode([Row].self, from: data).compactMap { r in
            guard let title = r.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty, let link = r.url.flatMap(URL.init(string:)), link.scheme == "https", link.host() == Self.home.host(), link.pathExtension.lowercased() == "mp3",
                  r.license?.contains("creativecommons.org/licenses/by/4.0") == true else { return nil }
            let parts = (r.length ?? "").split(separator: ":").compactMap { Double($0) }, length = parts.reduce(0) { $0 * 60 + $1 }
            guard length > 0 else { return nil }
            return Entry(title: String(title.prefix(90)), link: link, length: length, bpm: Double(r.bpm ?? "") ?? 0, feel: list(r.feel), instruments: list(r.instruments), genre: Self.genres[r.genre ?? ""] ?? "", about: String((r.description ?? "").replacingOccurrences(of: "\n", with: " ").prefix(220)), added: r.uploaded ?? "")
        }
    }

    private static let genres = ["2": "African", "3": "Blues", "4": "Classical", "5": "Contemporary", "6": "Disco", "7": "Electronica", "8": "Funk", "9": "Holiday", "10": "Horror", "11": "Jazz", "12": "Latin", "13": "Modern", "14": "Musical", "15": "Polka", "16": "Pop",
                                 "18": "Reggae", "19": "Rock", "20": "Silent Film Score", "21": "Ska", "22": "Soundtrack", "23": "Stings", "25": "World", "26": "Urban"]
    private static let styles: [String: Double] = ["Electronica": 3, "Pop": 3, "Contemporary": 2, "Modern": 2, "Funk": 2, "Disco": 2, "Urban": 1, "Rock": 1, "World": -1, "Classical": -2, "Musical": -4, "Silent Film Score": -5, "Polka": -6, "Holiday": -9, "Horror": -9, "Stings": -9]
    private static let sounds: [String: Double] = ["synths": 1.2, "synth": 1.2, "drum kit": 1, "electric piano": 0.8, "electric guitar": 0.8, "guitar": 0.8, "guitars": 0.8, "ukulele": 0.8, "piano": 0.7, "bass": 0.5, "marimba": 0.5, "glockenspiel": 0.5, "vibraphone": 0.4, "percussion": 0.3,
                                                   "tuba": -2, "tubas": -2, "accordion": -2, "bassoon": -2, "lute": -2, "banjo": -2, "recorder": -2, "harpsichord": -3, "pipe organ": -3, "kazoo": -4, "bagpipes": -4, "clarinet": -1, "oboe": -1, "trombone": -1, "trombones": -1, "organ": -0.7, "choir": -0.6]
    private static let gloomy: Set<String> = ["Dark", "Eerie", "Unnerving", "Somber", "Suspenseful", "Aggressive", "Mysterious", "Humorous", "Intense"]
    private static let odd = ["christmas", "jingle", "halloween", "horror", "zombie", "santa", "death", "dead", "blood", "sting", "funeral"]

    /// How well a song fits under a launch film of this mood. Nil: it does not have the mood at all.
    func fits(_ e: Entry, _ mood: Mood) -> Double? {
        let feel = Set(e.feel), hits = feel.intersection(mood.feels).count
        guard hits > 0, mood != .epic || feel.contains("Epic") else { return nil }
        var s = Double(hits) * 4 / Double(mood.feels.count) - 2.2 * Double(feel.intersection(Self.gloomy).subtracting(mood.feels).subtracting(mood == .epic ? ["Intense"] : []).count)
        s += mood == .epic ? max(0, Self.styles[e.genre] ?? 0) * 0.5 : Self.styles[e.genre] ?? 0
        let played = e.instruments.map { Self.sounds[$0.lowercased()] ?? 0 }
        s += min(3, played.filter { $0 > 0 }.reduce(0, +)) + played.filter { $0 < 0 }.reduce(0, +)
        s += e.bpm > 0 && mood.speed.contains(BeatFinder.fold(e.bpm)) ? 1 : -1.5
        if e.length < 40 { s -= 6 }
        let words = (e.title + " " + e.about).lowercased()
        if Self.odd.contains(where: words.contains) { s -= 5 }
        return s + (e.added >= "2015" ? 0.5 : 0)
    }

    /// Songs for a mood, the best first, or songs with these words in them.
    public func find(_ words: String = "", mood: Mood? = nil, most: Int = 60) -> [Entry] {
        let want = words.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var found: [(Entry, Double)] = []
        for e in entries {
            var score = 0.0
            if let mood { guard let s = fits(e, mood) else { continue }; score = s } else { score = Mood.allCases.compactMap { fits(e, $0) }.max() ?? -9 }
            if !want.isEmpty {
                let title = e.title.lowercased(), all = title + " " + (e.feel + e.instruments + [e.genre, e.about]).joined(separator: " ").lowercased()
                guard want.allSatisfy(all.contains) else { continue }
                if title == want.joined(separator: " ") { score += 100 } else if want.allSatisfy(title.contains) { score += 40 }
            }
            found.append((e, score))
        }
        return found.sorted { $0.1 == $1.1 ? $0.0.title < $1.0.title : $0.1 > $1.1 }.prefix(most).map(\.0)
    }

    /// One song by its name.
    public func named(_ title: String) -> Entry? {
        let t = title.trimmingCharacters(in: CharacterSet(charactersIn: " “”\"'")).lowercased()
        return entries.first { $0.title.lowercased() == t }
    }
}
