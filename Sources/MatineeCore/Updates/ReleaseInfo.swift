import Foundation

/// A release of Matinee on GitHub: its version, what is new in it, and the file the updater takes.
public struct ReleaseInfo: Sendable, Equatable {
    public var version: String
    public var notes: String
    /// The app, zipped with Matinee.app at the top.
    public var zip: URL?

    public init(version: String, notes: String = "", zip: URL? = nil) { self.version = version; self.notes = notes; self.zip = zip }

    /// Reads GitHub's answer for a release (`/repos/<owner>/<repo>/releases/latest`).
    public static func parse(_ data: Data) throws -> ReleaseInfo {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = json["tag_name"] as? String else { throw UpdateError("GitHub did not send a release.") }
        if json["draft"] as? Bool == true || json["prerelease"] as? Bool == true { throw UpdateError("The newest version is not out yet.") }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard parts(version) != nil else { throw UpdateError("The newest version has a number Matinee does not understand.") }
        // By its exact name: a file that only looks like it is not taken.
        let link = (json["assets"] as? [[String: Any]] ?? []).first { $0["name"] as? String == "Matinee-\(version).zip" }?["browser_download_url"] as? String
        let zip = link.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" || onThisMac($0) ? $0 : nil }
        return ReleaseInfo(version: version, notes: (json["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), zip: zip)
    }

    /// A stand-in for GitHub on this Mac, for tests.
    static func onThisMac(_ url: URL) -> Bool { url.scheme == "http" && (url.host() == "127.0.0.1" || url.host() == "localhost") }

    /// "0.10.2" is newer than "0.9.9". What is not a version is never newer.
    public static func isNewer(_ one: String, than other: String) -> Bool {
        guard let a = parts(one), let b = parts(other) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func parts(_ version: String) -> [Int]? {
        let words = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = words.compactMap { w in w.allSatisfy { $0.isASCII && $0.isNumber } ? Int(w) : nil }
        return (1...4).contains(words.count) && numbers.count == words.count ? numbers : nil
    }
}

public struct UpdateError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
