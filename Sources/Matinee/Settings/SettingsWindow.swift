import AppKit
import MatineeCore
import SwiftUI

/// Settings, laid out like the Mac's own: the pages at the side, and every change counts at once.
@MainActor enum SettingsWindow {
    enum Page: Int, CaseIterable, Identifiable {
        case ai, agents, films, privacy, updates
        var id: Int { rawValue }
        var title: String { ["AI", "Agents", "Films", "Privacy", "Updates"][rawValue] }
        var symbol: String { ["sparkles", "terminal.fill", "film.fill", "hand.raised.fill", "arrow.down.circle.fill"][rawValue] }
    }

    @MainActor @Observable final class Place { static let shared = Place(); var page: Page? = .ai }

    private(set) static var window: NSWindow?

    @ViewBuilder static func view(_ p: Page) -> some View { switch p { case .ai: AIPage(); case .agents: AgentsPage(); case .films: FilmsPage(); case .privacy: PrivacyPage(); case .updates: UpdatesPage() } }

    static func open(_ page: Page = .ai) {
        Place.shared.page = page
        if window == nil {
            let w = FrontWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Settings"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.titlebarSeparatorStyle = .none
            w.isOpaque = false; w.backgroundColor = .clear
            w.contentMinSize = NSSize(width: 680, height: 440)
            w.isReleasedWhenClosed = false; w.tabbingMode = .disallowed
            // Gives the title bar its height, with the window buttons in the middle of it.
            w.toolbar = NSToolbar(identifier: "matinee.settings"); w.toolbarStyle = .unified
            let host = NSHostingView(rootView: SettingsRoot())
            host.sizingOptions = []; host.safeAreaRegions = []
            w.contentView = host
            w.center()
            window = w
        }
        if Drawing.behind { window?.orderBack(nil); return }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

private struct SettingsRoot: View {
    @State private var place = SettingsWindow.Place.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 2) { ForEach(SettingsWindow.Page.allCases) { row($0) }; Spacer() }
                .padding(10).padding(.top, 46).frame(width: 188).frame(maxHeight: .infinity).pane(20, thick: true).padding(8)
            VStack(alignment: .leading, spacing: 0) {
                Text((place.page ?? .ai).title).font(.system(size: 15, weight: .semibold)).padding(.leading, 20).frame(height: 52).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle()).gesture(WindowDragGesture()).accessibilityAddTraits(.isHeader)
                SettingsWindow.view(place.page ?? .ai).scrollContentBackground(.hidden).padding(.top, -12).id(place.page)
            }
        }
        .background { ZStack { if Drawing.plain { scheme == .dark ? Color(white: 0.15) : Color(white: 0.94) } else { WindowGlass() }; scheme == .dark ? Color.black.opacity(0.16) : Color.white.opacity(0.8) } }
        .ignoresSafeArea()
    }

    private func row(_ p: SettingsWindow.Page) -> some View {
        Button { place.page = p } label: {
            HStack(spacing: 9) { Image(systemName: p.symbol).font(.system(size: 13)).frame(width: 20); Text(p.title).font(.system(size: 13)); Spacer(minLength: 0) }
                .padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
        }
        .buttonStyle(SideRow(on: place.page == p)).keyboardShortcut(KeyEquivalent(Character("\(p.rawValue + 1)")), modifiers: .command).accessibilityAddTraits(place.page == p ? .isSelected : [])
    }
}

private struct SideRow: ButtonStyle {
    var on: Bool
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(on ? 0.12 : over ? 0.06 : 0))).onHover { over = $0 }
    }
}

// MARK: AI

struct AIPage: View {
    @State private var hub = AIHub.shared
    @State private var store = Store.shared
    @State private var open: AIKind?

    var body: some View {
        Form {
            Section {
                Picker("Films are made by", selection: $store.settings.brain) {
                    Text("The best one you have").tag("")
                    if AIHub.appleReady { Text("Apple’s model, on this Mac").tag("apple") }
                    ForEach(hub.ready) { p in Text("\(p.kind.title): \(name(p))").tag(p.id) }
                }
                if store.settings.brain.isEmpty { LabeledContent("Right now", value: hub.brainName) }
            } footer: {
                Text(note).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("Providers") {
                HStack(spacing: 12) {
                    Tile(symbol: "apple.logo")
                    VStack(alignment: .leading, spacing: 2) { Text(AIKind.apple.title); Text(AIHub.appleProblem ?? AIKind.apple.note).font(.callout).foregroundStyle(.secondary) }
                    Spacer()
                    if AIHub.appleReady { Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).accessibilityLabel("Ready") }
                }
                .frame(minHeight: 34)
                ForEach(AIKind.added, id: \.self) { ProviderRow(kind: $0, open: $open) }
            }
        }
        .formStyle(.grouped)
    }

    private func name(_ p: AISavedProvider) -> String { p.models.first { $0.id == p.model }?.name ?? p.model }

    private var note: String {
        switch hub.brain {
        case .provider(let p) where p.onThisMac: "Everything stays on this Mac."
        case .provider(let p): "Pictures and text of what is filmed go to \(p.kind == .custom || p.kind == .local ? "your server" : p.kind.title)." + (p.model == "claude-opus-5-6" ? " Claude Opus 5.6 only works in accounts that keep data for 30 days." : "")
        case .apple: "Everything stays on this Mac. Apple’s model is small: a bigger one thinks up better films and draws its own pointers."
        case .rules: "Without a model, Matinee makes a simple film by rules. Add a provider for better ones."
        }
    }
}

struct Tile: View {
    var symbol: String
    var body: some View { Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.08))).accessibilityHidden(true) }
}

private struct ProviderRow: View {
    var kind: AIKind
    @Binding var open: AIKind?
    @State private var hub = AIHub.shared
    @State private var key = ""
    @State private var address = ""
    @State private var said: String?
    @FocusState private var typing: Bool

    private var saved: AISavedProvider? { hub.provider(kind) }
    private var busy: Bool { hub.busy.contains(kind) }
    private var symbol: String { switch kind { case .claude: "asterisk"; case .openai: "circle.hexagongrid.fill"; case .gemini: "sparkle"; case .openrouter: "arrow.triangle.branch"; case .local: "cpu.fill"; default: "externaldrive.fill" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Tile(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) { Text(kind.title); Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(open == kind ? "Close" : saved == nil ? "Add…" : "Change…") { withAnimation(.smooth(duration: 0.28)) { open = open == kind ? nil : kind }; key = ""; address = saved?.address ?? ""; said = nil; typing = true }
            }
            .frame(minHeight: 34)
            if open == kind { details.padding(.leading, 42).padding(.bottom, 4) }
        }
    }

    private var status: String {
        guard let saved else { return kind.note }
        if saved.model.isEmpty { return "Pick a model" }
        return saved.models.first { $0.id == saved.model }?.name ?? saved.model
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if kind.asksAddress {
                TextField("Address", text: $address, prompt: Text(kind == .local ? "http://localhost:11434/v1" : "https://ai.yourcompany.com/v1")).textFieldStyle(.roundedBorder).labelsHidden().focused($typing)
            }
            HStack(spacing: 8) {
                SecureField("Key", text: $key, prompt: Text(hub.keyed.contains(kind) ? "A key is saved. Type a new one to change it." : kind.needsKey ? "Paste your key" : "Key, if it needs one")).textFieldStyle(.roundedBorder).labelsHidden().onSubmit(connect)
                Button("Connect", action: connect).buttonStyle(.borderedProminent).disabled(busy || (kind.needsKey && key.isEmpty && !hub.keyed.contains(kind)) || (kind.asksAddress && address.isEmpty))
            }
            if kind == .local { Button("Find One on This Mac") { Task { if await hub.findLocal() { address = saved?.address ?? ""; said = "Found it." } } }.disabled(busy) }
            if let saved, !saved.models.isEmpty {
                HStack(spacing: 8) {
                    ModelPicker(models: saved.models, picked: saved.model) { hub.setModel($0, for: kind); said = nil }
                    Button("Try It") { Task { said = nil; if await hub.test(kind) == nil { said = "It answers." } } }.disabled(busy || saved.model.isEmpty)
                    Spacer()
                    Button("Remove", role: .destructive) { hub.remove(kind); open = nil }.disabled(busy)
                }
            }
            if let p = hub.problems[kind] { Label(p, systemImage: "exclamationmark.triangle.fill").font(.callout).fixedSize(horizontal: false, vertical: true) }
            else if let said { Label(said, systemImage: "checkmark.circle.fill").font(.callout) }
            Text("Keys stay in this Mac’s Keychain.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func connect() {
        Task { if await hub.connect(kind, key: key.isEmpty ? nil : key, address: address) { key = ""; said = hub.provider(kind)?.model.isEmpty == true ? "Connected. Pick a model." : "Connected." } }
    }
}

/// A list of models with a search on top: some providers have hundreds.
private struct ModelPicker: View {
    var models: [AIModel], picked: String, pick: (String) -> Void
    @State private var open = false
    @State private var text = ""

    var body: some View {
        Button { open = true } label: { HStack(spacing: 6) { Text(models.first { $0.id == picked }?.name ?? (picked.isEmpty ? "Pick a model" : picked)).lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.caption2) }.frame(minWidth: 150, maxWidth: 230) }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(spacing: 0) {
                    if models.count > 12 { TextField("Search", text: $text).textFieldStyle(.roundedBorder).padding(10) }
                    let found = text.isEmpty ? models : models.filter { $0.name.localizedCaseInsensitiveContains(text) || $0.id.localizedCaseInsensitiveContains(text) }
                    List(found) { m in
                        Button { pick(m.id); open = false } label: { HStack { Text(m.name); Spacer(); if m.id == picked { Image(systemName: "checkmark") } }.contentShape(Rectangle()) }.buttonStyle(.plain)
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden)
                }
                .frame(width: 330, height: min(380, CGFloat(models.count) * 30 + 30))
            }
    }
}

// MARK: Films

private struct FilmsPage: View {
    @State private var store = Store.shared
    var body: some View {
        Form {
            Section {
                Picker("Size", selection: $store.settings.quality) { Text("Full HD, right for posting").tag(Exporter.Quality.full); Text("4K").tag(Exporter.Quality.ultra) }
                LabeledContent("Saved in") { HStack(spacing: 10) { Text("Movies › Matinee").foregroundStyle(.secondary); Button("Show in Finder") { try? FileManager.default.createDirectory(at: AppInfo.movies, withIntermediateDirectories: true); NSWorkspace.shared.open(AppInfo.movies) } } }
            } footer: { Text("4K files are about three times as big.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            Section { Toggle("Music in new films", isOn: $store.settings.music) } footer: { Text("Matinee picks a free song by Kevin MacLeod that suits. You can change it in every film, use your own, or have none.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .formStyle(.grouped)
    }
}

// MARK: Privacy

/// What macOS and the user have said yes to.
private struct PrivacyPage: View {
    @State private var store = Store.shared
    @State private var see = Permission.canSee
    @State private var touch = Permission.canTouch

    var body: some View {
        Form {
            Section {
                right("rectangle.inset.filled.and.person.filled", "See other apps", "Screen Recording", see) { Permission.askToSee() }
                right("cursorarrow", "Use other apps", "Accessibility", touch) { Permission.askToTouch() }
            } footer: { Text("Only for filming Mac apps and your own browser. Websites need neither.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            if !store.settings.signedIn.isEmpty {
                Section {
                    ForEach(store.settings.signedIn, id: \.self) { host in
                        LabeledContent(host) { Button("Forget") { store.settings.signedIn.removeAll { $0 == host }; Task { await WebStage.forget(host) } } }
                    }
                } header: { Text("Signed in for films") } footer: { Text("Matinee keeps your sign-in for these websites. Every other one is opened fresh for each film.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }
            if !store.settings.allowed.isEmpty {
                Section {
                    ForEach(store.settings.allowed, id: \.self) { id in
                        LabeledContent(id == "browser" ? "Pages in your browser" : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id) { Button("Ask Again") { store.settings.allowed.removeAll { $0 == id } } }
                    }
                } header: { Text("Agents may film") } footer: { Text("You said yes to these. Matinee asks once for each app an agent wants to open.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .formStyle(.grouped)
        .task { while !Task.isCancelled { see = Permission.canSee; touch = Permission.canTouch; try? await Task.sleep(for: .seconds(1)) } }
    }

    private func right(_ symbol: String, _ name: String, _ about: String, _ on: Bool, _ ask: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Tile(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) { Text(name); Text(about).font(.callout).foregroundStyle(.secondary) }
            Spacer()
            if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).accessibilityLabel("On") } else { Button("Allow…", action: ask) }
        }
        .frame(minHeight: 34)
    }
}
