import AppKit
import MatineeCore
import SwiftUI

/// The agents on this Mac and whether Matinee is set up in them. Stays while you go from pane to pane.
@MainActor @Observable
final class AgentSetupModel {
    static let shared = AgentSetupModel()

    private(set) var rows: [AgentSetup.Found] = []
    private(set) var looked = false
    /// The one being set up right now.
    private(set) var busy: String?
    /// What came of it, by agent.
    private(set) var said: [String: String] = [:]
    /// The ones you took the tick away from. All others that need it are ticked.
    private var skipped: Set<String> = []

    /// A test copy of Matinee writes to a home of its own, never to your agents' files.
    let setup = AgentSetup(helper: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/matinee").path,
                           home: ProcessInfo.processInfo.environment["MATINEE_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0 + "/agents") })

    func look() async {
        guard busy == nil else { return }
        let setup = setup
        let found = await Task.detached { setup.found() }.value
        guard busy == nil else { return }
        rows = found
        looked = true
    }

    func canPick(_ row: AgentSetup.Found) -> Bool { row.state == .missing || row.state == .old }
    func isPicked(_ row: AgentSetup.Found) -> Bool { canPick(row) && !skipped.contains(row.id) }
    func pick(_ row: AgentSetup.Found, _ on: Bool) { if on { skipped.remove(row.id) } else { skipped.insert(row.id) } }
    var picked: [AgentSetup.Found] { rows.filter(isPicked) }

    func setUp() async { for row in picked { await change(row, add: true) } }

    func change(_ row: AgentSetup.Found, add: Bool) async {
        guard busy == nil else { return }
        busy = row.id
        let setup = setup, agent = row.agent
        let (problem, state) = await Task.detached { () -> (String?, AgentSetup.State) in
            do { if add { try setup.connect(agent) } else { try setup.disconnect(agent) } } catch { return (AgentSetup.words(error), setup.state(of: agent)) }
            return (nil, setup.state(of: agent))
        }.value
        busy = nil
        said[row.id] = problem ?? (add ? "Ready. " + agent.next : nil)
        // Taken out on purpose: it does not come back with the next press.
        if !add, problem == nil { skipped.insert(row.id) }
        if let index = rows.firstIndex(where: { $0.id == row.id }) { rows[index].state = state }
    }

    /// At start: guides that Matinee wrote before an update are brought up to date.
    func refreshGuides() {
        let setup = setup
        Task.detached(priority: .background) { setup.refreshGuides() }
    }
}

struct AgentsPage: View {
    @State private var store = Store.shared
    @State private var server = Door.shared.server

    var body: some View {
        Form {
            Section {
                Toggle("Let agents on this Mac use Matinee", isOn: $store.settings.agents)
            } footer: {
                Text("Claude Code, Codex, Cursor and others can make films with it. You say yes to each one when it comes.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            if store.settings.agents {
                AgentSetupSection()
                if !server.clients.isEmpty {
                    Section("Connected now") {
                        ForEach(server.clients) { c in
                            HStack(spacing: 12) {
                                Tile(symbol: "terminal.fill")
                                VStack(alignment: .leading, spacing: 2) { Text(c.name); Text(c.calls == 0 ? "Has not done anything yet" : "\(c.calls) step\(c.calls == 1 ? "" : "s") so far").font(.callout).foregroundStyle(.secondary) }
                                Spacer()
                                Button("Disconnect") { server.disconnect(c.id) }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: store.settings.agents) { Door.shared.sync() }
    }
}

struct AgentSetupSection: View {
    @State private var model = AgentSetupModel.shared
    @State private var copied = false

    var body: some View {
        Section {
            if !model.rows.isEmpty {
                HStack(spacing: 16) {
                    Text("Each one gets Matinee and a short guide on how to use it.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { Task { await model.setUp() } } label: { Text(mainLabel).frame(minWidth: 120) }
                        .buttonStyle(MainButton(height: 30))
                        .disabled(model.picked.isEmpty || model.busy != nil)
                }
                .padding(.vertical, 2)
            }
            ForEach(model.rows) { row($0) }
            if model.looked, model.rows.isEmpty {
                Text("No agent was found on this Mac.").foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Tile(symbol: "ellipsis")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Another agent")
                    Text("Paste this into its MCP settings.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.setup.entryForOthers, forType: .string)
                    copied = true
                } label: { Text(copied ? "Copied" : "Copy").frame(minWidth: 56) }
            }
        } header: {
            Text("Your agents")
        }
        .task { await model.look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await model.look() } }
    }

    private var mainLabel: String {
        let count = model.picked.count
        if model.busy != nil { return "Setting Up…" }
        if count == 0 { return model.rows.allSatisfy { $0.state == .ready } ? "All Set Up" : "Set Up" }
        return count == 1 ? "Set Up 1 Agent" : "Set Up \(count) Agents"
    }

    private func row(_ row: AgentSetup.Found) -> some View {
        HStack(spacing: 12) {
            // The tick keeps its place when it turns into "done", so nothing in the row moves.
            Group {
                if model.canPick(row) {
                    Toggle("Set up \(row.agent.name)", isOn: Binding(get: { model.isPicked(row) }, set: { model.pick(row, $0) }))
                        .toggleStyle(.checkbox).labelsHidden()
                } else {
                    Image(systemName: row.state == .ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(.secondary)
                        .accessibilityLabel(row.state == .ready ? "Set up" : "Not set up")
                }
            }
            .frame(width: 18)
            icon(row)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.agent.name)
                Text(status(row)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if model.busy == row.id {
                ProgressView().controlSize(.small)
            } else if row.state == .ready {
                Button("Remove") { Task { await model.change(row, add: false) } }.disabled(model.busy != nil)
            }
        }
        .frame(minHeight: 34)
        .contentShape(Rectangle())
        .onTapGesture { if model.canPick(row), model.busy == nil { model.pick(row, !model.isPicked(row)) } }
    }

    private func status(_ row: AgentSetup.Found) -> String {
        if case .unreadable(let why) = row.state { return "Its settings file has a mistake in it. \(why) Matinee left it alone." }
        if let said = model.said[row.id] { return said }
        switch row.state {
        case .ready: return "Set up"
        case .old: return "Set up before. Needs a small update."
        default: return "Not set up yet"
        }
    }

    @ViewBuilder private func icon(_ row: AgentSetup.Found) -> some View {
        if let app = row.app {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 34, height: 34).frame(width: 30, height: 30)
        } else {
            Tile(symbol: "terminal.fill")
        }
    }
}
