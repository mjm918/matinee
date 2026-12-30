import Foundation

/// Who can run a language model for Matinee: Apple's model on this Mac, Claude, and others the user adds.
public enum AIKind: String, Codable, Sendable, CaseIterable {
    case apple, claude, openai, gemini, openrouter, local, custom

    public var title: String {
        switch self {
        case .apple: "Apple, on this Mac"
        case .claude: "Claude"
        case .openai: "OpenAI"
        case .gemini: "Google Gemini"
        case .openrouter: "OpenRouter"
        case .local: "Local model"
        case .custom: "Custom"
        }
    }

    /// A short name for "Made by …".
    public var short: String {
        switch self {
        case .apple: "this Mac"
        case .claude: "Claude"
        case .openai: "OpenAI"
        case .gemini: "Gemini"
        case .openrouter: "OpenRouter"
        case .local: "your local model"
        case .custom: "your own server"
        }
    }

    public var note: String {
        switch self {
        case .apple: "Free and private. No key needed."
        case .claude: "Needs a key from platform.claude.com."
        case .openai: "Needs a key."
        case .gemini: "Needs a key."
        case .openrouter: "One key, many models."
        case .local: "Ollama or LM Studio on this Mac."
        case .custom: "Any server that speaks the OpenAI style."
        }
    }

    /// Where the provider's OpenAI-style API lives. Empty: the user (or the search on this Mac) says where.
    public var address: String {
        switch self {
        case .claude: "https://api.anthropic.com"
        case .openai: "https://api.openai.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openrouter: "https://openrouter.ai/api/v1"
        default: ""
        }
    }

    /// The address is asked for only where there is no fixed one.
    public var asksAddress: Bool { self == .local || self == .custom }
    public var needsKey: Bool { self == .claude || self == .openai || self == .gemini || self == .openrouter }
    /// Providers the user adds and takes away. Apple's model is just there.
    public static let added: [AIKind] = [.claude, .openai, .gemini, .openrouter, .local, .custom]

    /// Where a model server on this Mac usually listens: Ollama, then LM Studio.
    public static let localAddresses = ["http://localhost:11434/v1", "http://localhost:1234/v1"]
}

/// One model a provider offers.
public struct AIModel: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String = "") {
        self.id = id
        self.name = name.isEmpty ? id : name
    }
}

/// A provider the user set up. Its key is in the Keychain, never here.
public struct AISavedProvider: Codable, Equatable, Sendable, Identifiable {
    public var kind: AIKind
    /// Only for a local model and a custom server.
    public var address: String
    /// The model the user picked for this provider. Empty until they pick.
    public var model: String
    /// The list the provider gave when it was last asked.
    public var models: [AIModel]

    public var id: String { kind.rawValue }

    public init(kind: AIKind, address: String = "", model: String = "", models: [AIModel] = []) {
        self.kind = kind
        self.address = address
        self.model = model
        self.models = models
    }

    /// The base of its API.
    public var base: String { kind.asksAddress ? address : kind.address }
    /// A server on this very Mac. What it reads does not leave the Mac.
    public var onThisMac: Bool { AIAddress.isThisMac(base) }
}

public enum AIAddress {
    /// Tidies what the user typed: no spaces, no slash at the end, "http://" in front of a bare local name.
    public static func tidy(_ text: String) -> String {
        var out = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while out.hasSuffix("/") { out.removeLast() }
        if !out.isEmpty, !out.contains("://") {
            let host = out.split(separator: "/").first.map(String.init) ?? out
            let name = host.split(separator: ":").first.map(String.init) ?? host
            out = (PrivateHosts.isPrivate(name) ? "http://" : "https://") + out
        }
        return out
    }

    /// True when the address is this Mac itself.
    public static func isThisMac(_ address: String) -> Bool {
        guard let host = URLComponents(string: address)?.host?.lowercased() else { return false }
        let name = host.hasPrefix("[") ? String(host.dropFirst().dropLast()) : host
        if name == "localhost" || name == "::1" { return true }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { UInt8($0) != nil }
    }

    /// True when two addresses name the same server: the same scheme, name and port. A key typed for one server
    /// is never sent to another.
    public static func sameServer(_ one: String, _ other: String) -> Bool {
        func server(_ address: String) -> String? {
            guard let parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
            let port = parts.port ?? (scheme == "https" ? 443 : 80)
            return "\(scheme)://\(host):\(port)"
        }
        guard let a = server(one), let b = server(other) else { return false }
        return a == b
    }

    /// Why an address cannot be used, or nil when it can. A server out on the internet must use https:
    /// the key and what the model reads travel to it.
    public static func problem(_ address: String) -> String? {
        guard let parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(), let host = parts.host, !host.isEmpty else {
            return "That is not an address. It looks like https://ai.yourcompany.com/v1"
        }
        guard parts.user == nil, parts.password == nil else { return "Leave the name and password out of the address." }
        switch scheme {
        case "https": return nil
        case "http": return PrivateHosts.isPrivate(host) ? nil : "A server on the internet needs https, so the key and your text stay private on the way."
        default: return "The address has to start with https:// or http://"
        }
    }
}

/// Claude's own list of models.
public enum ClaudeModels {
    /// Used until Claude has been asked, and when it cannot be.
    public static let builtIn: [AIModel] = [
        AIModel(id: "claude-opus-5-6", name: "Claude Opus 5.6"),
        AIModel(id: "claude-opus-5-5", name: "Claude Opus 5.5"),
        AIModel(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6"),
        AIModel(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"),
        AIModel(id: "claude-haiku-5-5", name: "Claude Haiku 5.5"),
        AIModel(id: "claude-fable-5-2", name: "Claude Fable 5.2"),
    ]

    public static var address: URL { URL(string: "https://api.anthropic.com/v1/models?limit=100")! }

    /// Reads the answer of Claude's "list models".
    public static func parse(_ data: Data) -> [AIModel] {
        guard let json = try? JSONValue.parse(data), let list = json["data"]?.arrayValue else { return [] }
        return list.compactMap { item in
            guard let id = item["id"]?.stringValue, !id.isEmpty else { return nil }
            return AIModel(id: id, name: item["display_name"]?.stringValue ?? "")
        }
    }

    /// A word on a model's size, for the menu.
    public static func size(of id: String) -> String {
        if id.contains("haiku") { return "small" }
        if id.contains("sonnet") { return "middle" }
        if id.contains("opus") { return "big" }
        if id.contains("fable") || id.contains("mythos") { return "biggest" }
        return ""
    }
}
