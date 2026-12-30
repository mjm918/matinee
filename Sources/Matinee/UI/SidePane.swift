import AppKit
import MatineeCore
import SwiftUI

/// Everything that can be set by hand, beside the film: the look, the music and a few switches. The songs and what is needed to post slide in over it.
struct SidePane: View {
    /// In a small window it lies over the film.
    var over = false
    @State private var state = WindowState.shared
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        ZStack {
            switch state.page {
            case .options: Options().transition(calm ? .opacity : .move(edge: .leading).combined(with: .opacity))
            case .music: MusicView().transition(calm ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            case .share: ShareView().transition(calm ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Round.pane, style: .continuous))
        .pane(Round.pane, thick: true, dense: over)
        .move(.smooth(duration: 0.36), state.page)
    }
}

/// The top of a page that slid in: the way back, and its name.
struct PaneHead<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 4) {
            Button { WindowState.shared.page = .options } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButton(size: CGSize(width: 30, height: 30))).help("Back").accessibilityLabel("Back")
            Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            content
        }
        .padding(.trailing, 4)
        .background { Button("") { WindowState.shared.page = .options }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }
}

struct PaneTitle: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 4).accessibilityAddTraits(.isHeader) }
}

private struct Options: View {
    @State private var studio = Studio.shared
    @State private var last: Song?

    var body: some View {
        if let f = studio.film {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        PaneTitle("Look")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) { ForEach(f.looks.prefix(12)) { l in LookTile(look: l, picked: f.look == l.id) } }
                    }
                    VStack(alignment: .leading, spacing: 8) { PaneTitle("Music"); if f.plan.song != nil { music(f) } else { Button { WindowState.shared.music = true } label: { Label("Choose a Song", systemImage: "music.note").frame(maxWidth: .infinity) }.buttonStyle(SoftButton()).help("Music (⇧⌘M)") } }
                    VStack(alignment: .leading, spacing: 8) {
                        PaneTitle("Film")
                        VStack(spacing: 0) {
                            line("Short", "Only the best moments", f.plan.short) { _ in studio.tweak(f.plan.short ? "The full film again" : "Down to the best", at: 0) { $0.plan.short.toggle() } }
                            Divider().padding(.leading, 12)
                            line("Words on screen", "What each shot shows", f.plan.words) { _ in studio.tweak(f.plan.words ? "Only pictures now" : "The words are back") { $0.plan.words.toggle() } }
                        }
                        .well(14)
                    }
                    let out = f.plan.takes.filter { !$0.used }.count
                    if out > 0 {
                        HStack {
                            Text(out == 1 ? "1 shot is left out" : "\(out) shots are left out").font(.system(size: 13)).foregroundStyle(.secondary)
                            Spacer()
                            Button("Bring Back") { studio.tweak("All shots are back") { f in for i in f.plan.takes.indices { f.plan.takes[i].used = true } } }.buttonStyle(SoftButton(height: 28, radius: 9, pad: 11))
                        }
                        .padding(.leading, 4)
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).disabled(studio.worker != nil)
        }
    }

    private func line(_ name: String, _ about: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: set)) {
            VStack(alignment: .leading, spacing: 1) { Text(name).font(.system(size: 13)); Text(about).font(.system(size: 12)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch).controlSize(.small).tint(.press).padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func music(_ f: SavedFilm) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let song = f.plan.song {
                SongShape(song: song, film: studio.scene?.film.time ?? 20).id(song.file).padding(12)
                Divider().padding(.leading, 12)
            }
            HStack(spacing: 8) {
                Button { WindowState.shared.music = true } label: { Text("Change Song").frame(maxWidth: .infinity) }.buttonStyle(SoftButton(height: 30, radius: 9)).help("Music (⇧⌘M)")
                Button("No Music") { studio.tweak("No music", at: 0) { $0.plan.song = nil } }.buttonStyle(SoftButton(height: 30, radius: 9))
            }
            .padding(10)
        }
        .well(14)
    }
}

private struct LookTile: View {
    var look: Look, picked: Bool
    @State private var studio = Studio.shared
    @State private var over = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button { studio.use(look: look.id) } label: {
            VStack(spacing: 5) {
                Color.clear.frame(maxWidth: .infinity).frame(height: 62)
                    .overlay { if let p = Pictures.pointer(look, icon: studio.iconImage) { Image(nsImage: p).resizable().interpolation(.high).frame(width: 96, height: 96) } }
                    .background(.primary.opacity(over && !picked ? 0.13 : 0.08)).clipShape(shape)
                    .overlay { shape.strokeBorder(Color.press, lineWidth: 2.5).opacity(picked ? 1 : 0) }
                Text(look.name).font(.system(size: 11)).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPress()).onHover { over = $0 }.move(.smooth(duration: 0.2), picked)
        .help(([look.name] + look.why).joined(separator: ". ")).accessibilityLabel("Look: \(look.name)").accessibilityAddTraits(picked ? .isSelected : [])
    }
}
