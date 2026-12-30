import CoreGraphics
import Foundation

/// Something on the page changed: when in the take, where, and how much of the page (0…1).
public struct Change: Codable, Equatable, Sendable {
    public var at: Double
    public var box: Box
    public var amount: Double
    public init(at: Double, box: Box, amount: Double) { self.at = at; self.box = box; self.amount = amount }
}

/// One thing the agent did while the camera ran. Times are seconds into the take, boxes are film points.
public struct Step: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case click, type, scroll, keys, hover, drag, watch }
    public var kind: Kind
    public var box: Box?
    public var label: String
    public var text: String
    /// The moment it happened: the press, the first turn of the wheel.
    public var at: Double
    /// The last letter typed or the last turn of the wheel.
    public var until: Double
    /// When the page was still again.
    public var done: Double
    /// The way of a drag, from where it was pressed to where it was let go.
    public var path: [CGPoint]?

    public init(kind: Kind, box: Box? = nil, label: String = "", text: String = "", at: Double, until: Double? = nil, done: Double, path: [CGPoint]? = nil) {
        self.kind = kind; self.box = box; self.label = label; self.text = text; self.at = at; self.until = until ?? at; self.done = done; self.path = path
    }
}

/// One piece of recorded screen, with what happened in it.
public struct Take: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var file: String
    public var length: Double
    public var name: String
    /// Words shown before it, one or two lines. Empty: none.
    public var title: [String]
    public var steps: [Step]
    public var changes: [Change]
    /// Left out of the film when false.
    public var used = true
    /// The page this take shows, in film points, and its corner. Nil: the plan's own. One film can show a website and an app.
    public var size: CGSize?
    public var corner: Double?

    public init(id: Int, file: String, length: Double, name: String, title: [String] = [], steps: [Step] = [], changes: [Change] = [], size: CGSize? = nil, corner: Double? = nil) {
        self.size = size; self.corner = corner
        self.id = id; self.file = file; self.length = length; self.name = name; self.title = title; self.steps = steps; self.changes = changes
    }
}

/// What the film is made of. Changing it and cutting again takes a moment; nothing is filmed twice.
public struct FilmPlan: Codable, Equatable, Sendable {
    public var name: String
    /// Under the name at the end: the address, or "For Mac".
    public var line: String
    public var opening: [String]
    /// Words to post with it.
    public var post: String
    public var takes: [Take]
    /// The page in film points: at most 1200 by 750.
    public var width: Double
    public var height: Double
    /// Corner of the page or window.
    public var corner: Double
    public var short = false
    public var words = true
    /// The music. Nil: none.
    public var song: Song?
    /// Whether the song's credit goes with the words to post. Nil: when the song asks for one.
    public var credit: Bool?

    public init(name: String, line: String, opening: [String], post: String, takes: [Take], width: Double, height: Double, corner: Double) {
        self.name = name; self.line = line; self.opening = opening; self.post = post; self.takes = takes
        self.width = width; self.height = height; self.corner = corner
    }

    public var page: CGSize { CGSize(width: width, height: height) }

    /// One beat in seconds: the song's, or a usual one.
    public var beat: Double { song?.beat ?? Film.beat }
    public var credited: Bool { song != nil && (credit ?? song?.needsCredit ?? false) }
    /// The words to post, with the song's credit under them when the user wants it.
    public var posted: String { guard let song, credited else { return post }; return post.isEmpty ? song.credit : post + "\n\n" + song.credit }
}

/// Words on the film.
public struct Mark: Equatable, Sendable {
    public enum Kind: Sendable { case words, keys, end }
    public var kind: Kind
    public var lines: [String]
    public var at: Double, end: Double
    public var cut: Int
}

/// `length` seconds of film show `span` seconds of a take, from `from` on. A short span over a long length stands still.
public struct Cut: Equatable, Sendable {
    public var take: Int
    public var from: Double, span: Double
    public var at: Double, length: Double
}

/// A finished film: every moment of it is worked out.
public struct Film: Sendable {
    public static let rate = 120.0
    /// The beat of a film without music.
    public static let beat = 60.0 / 112

    public var poses: [Pose]
    public var cuts: [Cut]
    public var marks: [Mark]
    public var shots: [(name: String, at: Double, end: Double, take: Int?)]
    public var plan: FilmPlan
    public var time: Double { Double(max(0, poses.count - 1)) / Film.rate }

    public func pose(at t: Double) -> Pose {
        guard !poses.isEmpty else { return Pose() }
        let f = clamp(t * Film.rate, 0, Double(poses.count - 1)), i = Int(f), j = min(i + 1, poses.count - 1)
        var p = Pose.between(poses[i], poses[j], f - Double(i))
        p.time = t
        return p
    }

    /// The take on screen at this moment.
    public func take(at t: Double) -> Take? {
        guard !cuts.isEmpty else { return nil }
        var low = 0, high = cuts.count
        while low < high { let mid = (low + high) / 2; if cuts[mid].at <= t + 1e-6 { low = mid + 1 } else { high = mid } }
        let id = cuts[max(0, low - 1)].take
        return plan.takes.first { $0.id == id }
    }

    /// When the shot at this moment began: the camera drifts closer from there.
    public func born(_ t: Double) -> Double { shots.last { $0.at <= t + 1e-6 }?.at ?? 0 }
}
