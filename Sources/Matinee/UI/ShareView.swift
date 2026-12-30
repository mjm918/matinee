import AppKit
import MatineeCore
import SwiftUI

/// The three shapes, the words to post, and the way out of the app.
struct ShareView: View {
    @State private var studio = Studio.shared
    @State private var pictures: [CGImage?] = [nil, nil, nil]
    @State private var words = ""
    private let places = ["X, YouTube", "LinkedIn", "TikTok, Reels"]

    private var saved: Bool { studio.savedFiles.count == 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PaneHead(title: "Share") {}
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        PaneTitle(saved ? "Drag a film to where you post it" : "One film, three shapes")
                        HStack(alignment: .bottom, spacing: 0) {
                            Spacer(minLength: 0)
                            ForEach(FilmShape.allCases, id: \.self) { s in
                                VStack(spacing: 8) { thumb(s); VStack(spacing: 1) { Text(s.title).font(.system(size: 12, weight: .medium)); Text(places[s.rawValue]).font(.system(size: 11)).foregroundStyle(.secondary) } }.fixedSize()
                                Spacer(minLength: 0)
                            }
                        }
                        .padding(.vertical, 14).well(14)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        PaneTitle("Words to post with it")
                        VStack(alignment: .leading, spacing: 0) {
                            TextField("What is new?", text: $words, axis: .vertical).textFieldStyle(.plain).font(.system(size: 13)).lineSpacing(2).lineLimit(3...12).padding(12).onSubmit(keep)
                            if let song = studio.film?.plan.song, song.needsCredit || !song.artist.isEmpty { Divider().padding(.leading, 12); credit(song) }
                        }
                        .well(14)
                        Button { keep(); NSPasteboard.general.clearContents(); NSPasteboard.general.setString(posted, forType: .string); studio.show("Words copied") } label: { Text("Copy Words").frame(maxWidth: .infinity) }.buttonStyle(SoftButton())
                    }
                }
            }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            VStack(alignment: .leading, spacing: 9) {
                Text(saved ? "In Movies › Matinee." : "All three go to Movies › Matinee.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 4)
                if saved { Button { NSWorkspace.shared.activateFileViewerSelecting(studio.savedFiles) } label: { Text("Show in Finder").frame(maxWidth: .infinity) }.buttonStyle(MainButton()) }
                else {
                    Button { Files.save() } label: { Text(studio.saving.map { "Saving \(Int($0 * 100))%" } ?? "Save All Three").monospacedDigit().frame(maxWidth: .infinity) }.buttonStyle(MainButton()).disabled(studio.saving != nil).help("⇧⌘S")
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: studio.edition) {
            words = studio.film?.plan.post ?? ""
            let t = (studio.scene?.film.shots.dropFirst().first?.at ?? 1) + 1.2
            for s in FilmShape.allCases { let f = FilmRenderer.size(Double(s.rawValue)), k = 260 / max(f.width, f.height); pictures[s.rawValue] = await studio.still(at: t, shape: s, width: Int(f.width * k), height: Int(f.height * k)) }
        }
        .onDisappear(perform: keep)
    }

    private var posted: String { guard var p = studio.film?.plan else { return words }; p.post = words; return p.posted }

    /// The user decides whether the song is credited in the post.
    private func credit(_ song: Song) -> some View {
        let on = studio.film?.plan.credited ?? false
        return VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { on }, set: { v in keep(); studio.tweak(nil) { $0.plan.credit = v } })) { Text("Credit the music").font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.small).tint(.press)
            Text(on ? song.credit : song.needsCredit ? "This song is free with a credit. Without one here, credit it somewhere else or buy a licence at incompetech.com." : "The post says nothing about the song.")
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3, reservesSpace: true).textSelection(.enabled)
        }
        .padding(12)
    }

    private func keep() { let w = words; if w != studio.film?.plan.post { studio.tweak(nil) { $0.plan.post = String(w.prefix(600)) } } }

    @ViewBuilder private func thumb(_ s: FilmShape) -> some View {
        let size = [CGSize(width: 112, height: 63), CGSize(width: 72, height: 72), CGSize(width: 52, height: 92.4)][s.rawValue], file = saved ? studio.savedFiles[s.rawValue] : nil
        let picture = ZStack { Color.primary.opacity(0.1); if let p = pictures[s.rawValue] { Image(decorative: p, scale: 2).resizable().scaledToFill() } }
            .frame(width: size.width, height: size.height).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).shadow(color: .black.opacity(0.35), radius: 7, y: 4)
        if let file { picture.onDrag { NSItemProvider(contentsOf: file) ?? NSItemProvider() }.help("Drag it where you want to post it").accessibilityLabel("\(s.title) film. Drag it out.") } else { picture.accessibilityHidden(true) }
    }
}
