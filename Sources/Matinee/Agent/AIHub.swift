import Foundation
import FoundationModels
import MatineeCore
import Observation

/// The AI providers the user has, and which one makes the films. Apple's model on this Mac is built in; the others are
/// added in Settings › AI. Keys stay in the Keychain and requests leave from Matinee itself.
@MainActor @Observable
final class AIHub {
    static let shared = AIHub()
    private var store: Store { .shared }

    /// Providers being asked right now, by kind.
    private(set) var busy: Set<AIKind> = []
    /// What went wrong the last time a provider was asked.
    private(set) var problems: [AIKind: String] = [:]
    /// Providers whose key is in the Keychain. Kept here so the screen does not ask the Keychain over and over.
    private(set) var keyed: Set<AIKind> = []

    private init() {
        for kind in AIKind.added where !key(kind).isEmpty { keyed.insert(kind) }
    }

    /// Talks to model servers only: no cookies, nothing kept, and it never follows a server that points elsewhere,
    /// so a key is never carried to another address.
    private static let web: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private static func keyName(_ kind: AIKind) -> String { "ai-key-" + kind.rawValue }
    /// Where Matinee keeps which server a key was typed for. Only for the providers whose address the user types.
    private static func serverName(_ kind: AIKind) -> String { "ai-key-server-" + kind.rawValue }

    /// The key for a provider. A key typed for a local or custom server goes with that server only: when the
    /// saved address names another server, or it is not known which server the key was typed for, no key is given out.
    func key(_ kind: AIKind) -> String {
        let secret = Keychain.read(Self.keyName(kind))
        guard kind.asksAddress, !secret.isEmpty else { return secret }
        guard let base = provider(kind)?.base, AIAddress.sameServer(Keychain.read(Self.serverName(kind)), base) else { return "" }
        return secret
    }

    func provider(_ kind: AIKind) -> AISavedProvider? { store.settings.providers.first { $0.kind == kind } }

    // MARK: Who makes the film

    /// The providers that can work right now: set up, with a model picked.
    var ready: [AISavedProvider] {
        store.settings.providers.filter { !$0.base.isEmpty && !$0.model.isEmpty && (!$0.kind.needsKey || keyed.contains($0.kind)) }
    }

    enum Brain: Equatable {
        case provider(AISavedProvider)
        case apple
        /// No model at all: plain rules make a simple film.
        case rules
    }

    /// Who makes the next film. The user's pick, or else the best one there is.
    var brain: Brain {
        let pick = store.settings.brain
        if let one = ready.first(where: { $0.id == pick }) { return .provider(one) }
        if pick == "apple", Self.appleReady { return .apple }
        if pick.isEmpty || pick != "apple" {
            let order: [AIKind] = [.claude, .openai, .gemini, .openrouter, .custom, .local]
            if let best = order.lazy.compactMap({ k in self.ready.first { $0.kind == k } }).first { return .provider(best) }
        }
        return Self.appleReady ? .apple : .rules
    }

    var brainName: String {
        switch brain {
        case .provider(let one): one.models.first { $0.id == one.model }?.name ?? one.model
        case .apple: "Apple’s model"
        case .rules: "Matinee"
        }
    }

    static var appleReady: Bool { SystemLanguageModel.default.isAvailable }
    /// Why Apple's model cannot be used, or nil.
    static var appleProblem: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return "This Mac can’t run Apple’s model."
            case .appleIntelligenceNotEnabled: return "Turn on Apple Intelligence in System Settings to use it."
            case .modelNotReady: return "Apple’s model is still getting ready. Try again soon."
            @unknown default: return "Apple’s model is not available on this Mac."
            }
        }
    }

    /// The model to talk with.
    func client(_ one: AISavedProvider) -> any ChatModel {
        if one.kind == .claude { return ClaudeClient(config: ClaudeConfig(apiKey: key(.claude), model: one.model, effort: "medium")) }
        return OpenAIChatClient(base: one.base, key: key(one.kind), model: one.model)
    }

    // MARK: Talking to a provider

    private nonisolated static func chat(base: String, key: String, model: String, system: String, user: String) async throws -> String {
        guard AIAddress.problem(base) == nil, let request = OpenAIStyle.chatRequest(base: base, key: key, model: model, system: system, user: user) else {
            throw OpenAIStyle.Problem("The address of this provider cannot be used.")
        }
        let (data, response) = try await web.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw OpenAIStyle.problem(in: data, status: status) }
        guard let text = OpenAIStyle.reply(in: data), !text.isEmpty else { throw OpenAIStyle.Problem("The model gave no answer.") }
        return text
    }

    private nonisolated static func claudeModels(key: String) async throws -> [AIModel] {
        var request = URLRequest(url: ClaudeModels.address)
        request.timeoutInterval = 20
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        let (data, response) = try await web.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw OpenAIStyle.problem(in: data, status: status) }
        let list = ClaudeModels.parse(data)
        return list.isEmpty ? ClaudeModels.builtIn : list
    }

    private nonisolated static func models(base: String, key: String) async throws -> [AIModel] {
        guard AIAddress.problem(base) == nil, let request = OpenAIStyle.modelsRequest(base: base, key: key) else {
            throw OpenAIStyle.Problem(AIAddress.problem(base) ?? "The address cannot be used.")
        }
        let (data, response) = try await web.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw OpenAIStyle.problem(in: data, status: status) }
        let list = OpenAIStyle.models(in: data)
        guard !list.isEmpty else { throw OpenAIStyle.Problem("The server answered, but listed no models.") }
        return list
    }

    private static func plain(_ error: Error) -> String {
        if let known = error as? OpenAIStyle.Problem { return known.text }
        if let known = error as? ClaudeError { return known.errorDescription ?? known.message }
        if (error as? URLError)?.code == .cannotConnectToHost || (error as? URLError)?.code == .cannotFindHost { return "Nothing answers at that address." }
        if (error as? URLError)?.code == .timedOut { return "The server did not answer in time." }
        if (error as? URLError)?.code == .appTransportSecurityRequiresSecureConnection {
            return "This address needs https. Plain http works only for this Mac, a name that ends in .local, or a network address like 192.168.1.20."
        }
        return error.localizedDescription
    }

    // MARK: Setting up

    /// Saves a provider and asks it for its models. The key goes to the Keychain. True when the provider answered.
    @discardableResult
    func connect(_ kind: AIKind, key: String?, address: String = "") async -> Bool {
        let base = kind.asksAddress ? AIAddress.tidy(address) : kind.address
        if let problem = AIAddress.problem(base) {
            problems[kind] = problem
            return false
        }
        let secret: String
        if let key {
            secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if kind.asksAddress {
            // A saved key belongs to the server it was typed for, and Matinee keeps that server's address with the key.
            // Any other address does not get the key: it has to be typed again. Not knowing the server counts as another one.
            let saved = Keychain.read(Self.keyName(kind))
            if !saved.isEmpty, !AIAddress.sameServer(Keychain.read(Self.serverName(kind)), base) {
                problems[kind] = "Type the key for this address again. Matinee sends a saved key only to the server it was typed for."
                return false
            }
            secret = saved
        } else {
            secret = self.key(kind)
        }
        busy.insert(kind)
        defer { busy.remove(kind) }
        do {
            let list = kind == .claude ? try await Self.claudeModels(key: secret) : try await Self.models(base: base, key: secret)
            if key != nil {
                Keychain.write(Self.keyName(kind), secret)
                if kind.asksAddress { Keychain.write(Self.serverName(kind), secret.isEmpty ? "" : base) }
                if secret.isEmpty { keyed.remove(kind) } else { keyed.insert(kind) }
            }
            var saved = provider(kind) ?? AISavedProvider(kind: kind)
            saved.address = kind.asksAddress ? base : ""
            saved.models = Array(list.prefix(600))
            if !list.contains(where: { $0.id == saved.model }) { saved.model = Self.first(of: list, kind) }
            put(saved)
            problems[kind] = nil
            return true
        } catch {
            problems[kind] = Self.plain(error)
            return false
        }
    }

    /// The model to start with. Films need one that sees pictures and writes drawings well, so the maker's main one where it is known.
    private static func first(of list: [AIModel], _ kind: AIKind) -> String {
        if list.count == 1 { return list[0].id }
        let wanted: [String] = switch kind {
        case .claude: ["claude-opus-5-6", "claude-opus-5-5", "claude-sonnet-5-6"]
        case .openrouter: ["anthropic/claude-opus-5.6", "anthropic/claude-opus-5.5", "anthropic/claude-sonnet-5.6"]
        default: []
        }
        return wanted.first { id in list.contains { $0.id == id } } ?? ""
    }

    private func put(_ saved: AISavedProvider) {
        if let index = store.settings.providers.firstIndex(where: { $0.kind == saved.kind }) {
            store.settings.providers[index] = saved
        } else {
            store.settings.providers.append(saved)
        }
    }

    /// The model this provider uses, picked by the user from its list.
    func setModel(_ model: String, for kind: AIKind) {
        guard var saved = provider(kind) else { return }
        saved.model = model
        put(saved)
    }

    func remove(_ kind: AIKind) {
        Keychain.write(Self.keyName(kind), "")
        Keychain.write(Self.serverName(kind), "")
        keyed.remove(kind)
        problems[kind] = nil
        store.settings.providers.removeAll { $0.kind == kind }
        if store.settings.brain == kind.rawValue { store.settings.brain = "" }
    }

    /// Looks for a model server on this Mac (Ollama, then LM Studio) and sets it up. True when one answered.
    func findLocal() async -> Bool {
        busy.insert(.local)
        defer { busy.remove(.local) }
        for address in AIKind.localAddresses {
            guard let list = try? await Self.models(base: address, key: "") else { continue }
            var saved = provider(.local) ?? AISavedProvider(kind: .local)
            saved.address = address
            saved.models = Array(list.prefix(600))
            if !list.contains(where: { $0.id == saved.model }) { saved.model = list.count == 1 ? list[0].id : "" }
            put(saved)
            problems[.local] = nil
            return true
        }
        problems[.local] = "No model server answers on this Mac. Start Ollama or LM Studio (with its local server on), then look again."
        return false
    }

    /// Says a few words to the provider's model, to see that it answers. Returns what went wrong, or nil.
    func test(_ kind: AIKind) async -> String? {
        guard let saved = provider(kind), !saved.model.isEmpty else { return "Pick a model first." }
        busy.insert(kind)
        defer { busy.remove(kind) }
        do {
            if kind == .claude {
                _ = try await ClaudeClient(config: ClaudeConfig(apiKey: key(kind), model: saved.model, effort: "low")).send(system: "Answer with the one word: ready", tools: [], messages: [["role": "user", "content": "Are you there?"]], maxTokens: 2000)
            } else { _ = try await Self.chat(base: saved.base, key: key(kind), model: saved.model, system: "Answer with the one word: ready", user: "Are you there?") }
            problems[kind] = nil
            return nil
        } catch {
            let said = Self.plain(error)
            problems[kind] = said
            return said
        }
    }
}
