import AppKit
import MatineeCore
import SwiftUI

extension Updater {
    var menuTitle: String { if case .ready(let i, _) = phase { "Restart to Update to \(i.version)" } else { "Check for Updates…" } }

    var title: String {
        guard enabled else { return "Updates are off in this copy" }
        switch phase {
        case .checking: return "Looking for a new version…"
        case .available(let i): return "Matinee \(i.version) is out"
        case .downloading(let i, _): return "Getting Matinee \(i.version)…"
        case .ready(let i, _): return "Matinee \(i.version) is ready"
        case .failed: return "The update did not work"
        case .upToDate: return "Matinee is up to date"
        case .idle: return Store.shared.settings.updateTrouble == nil ? "Matinee \(AppInfo.version)" : "The last update did not work"
        }
    }

    var detail: String {
        guard enabled else { return "It was built on this Mac. A downloaded Matinee updates itself." }
        switch phase {
        case .checking: return "You have \(AppInfo.version)."
        case .available, .downloading: return "You have \(AppInfo.version)."
        case .ready: return Store.shared.settings.autoUpdate ? "It goes in place when you quit, or now if you restart." : "Restart Matinee to use it."
        case .failed(let why): return why
        case .idle where Store.shared.settings.updateTrouble != nil: return Store.shared.settings.updateTrouble ?? ""
        case .idle, .upToDate:
            guard let at = Store.shared.settings.updateChecked else { return "Not checked yet." }
            let time = at.formatted(date: .omitted, time: .shortened)
            return (phase == .upToDate ? "Version \(AppInfo.version). " : "") + (Calendar.current.isDateInToday(at) ? "Checked today at \(time)." : "Checked \(at.formatted(date: .abbreviated, time: .shortened)).")
        }
    }

    /// The version there is something new in, while it is not in place yet.
    var coming: ReleaseInfo? { switch phase { case .available(let i), .downloading(let i, _), .ready(let i, _): i; default: nil } }
}

/// The version, whether there is a newer one, and what is new in it.
struct UpdatesPage: View {
    @State private var updater = Updater.shared
    @State private var store = Store.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(updater.title).font(.system(size: 14, weight: .semibold))
                        Text(updater.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .contentTransition(.opacity)
                    Spacer(minLength: 12)
                    // All of them in one place, so nothing moves when one takes the other's.
                    action.frame(width: 150, alignment: .trailing)
                }
                .padding(.vertical, 6).frame(minHeight: 66)
            }
            if let i = updater.coming, !i.notes.isEmpty {
                Section("New in \(i.version)") { Text(words(i.notes)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            }
            if updater.enabled {
                Section { Toggle("Install updates by themselves", isOn: $store.settings.autoUpdate) } footer: {
                    Text("A new version is fetched in the background and goes in place when you quit. Never while a film is being made.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .formStyle(.grouped)
        .animation(.smooth(duration: 0.25), value: updater.title)
        .onChange(of: store.settings.autoUpdate) { _, on in if on, case .available(let i) = updater.phase { Task { await updater.download(i) } } }
    }

    @ViewBuilder private var action: some View {
        if updater.enabled {
            switch updater.phase {
            case .ready: Button("Restart to Update") { updater.restart() }.buttonStyle(.borderedProminent)
            case .available(let i): Button("Install and Restart") { Task { await updater.installAndRestart(i) } }.buttonStyle(.borderedProminent)
            case .checking: ProgressView().controlSize(.small)
            case .downloading(_, let share): ProgressView(value: min(max(share, 0), 1)).frame(width: 120).accessibilityLabel("Getting the update")
            default: Button("Check Now") { Task { await updater.check() } }
            }
        }
    }

    /// The notes as they are written for GitHub: bold and links are kept, list marks become dots.
    private func words(_ notes: String) -> AttributedString {
        let lines = notes.split(separator: "\n", omittingEmptySubsequences: false).map { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("- ") || t.hasPrefix("* ") ? "•  " + t.dropFirst(2) : t.hasPrefix("#") ? "**" + t.drop { $0 == "#" || $0 == " " } + "**" : t
        }
        let text = String(lines.joined(separator: "\n").prefix(4000))
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
