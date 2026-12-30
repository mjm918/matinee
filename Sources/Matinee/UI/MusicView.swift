import AppKit
import MatineeCore
import SwiftUI
import UniformTypeIdentifiers

/// Another song, the user's own, another part of it, or none. Every press is heard with the film at once.
struct MusicView: View {
    @State private var studio = Studio.shared
    @State private var desk = MusicDesk.shared
    @State private var words = ""
    @State private var mood: SongList.Mood? = .bright
    @State private var last: Song?
    @FocusState private var typing: Bool

    private var song: Song? { studio.film?.plan.song }
    private var free: [SongList.Entry] { desk.list.find(words, mood: words.isEmpty ? mood : nil, most: 80) }
    private var busy: Bool { studio.worker != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PaneHead(title: "Music") {
                Toggle("Music", isOn: Binding(get: { song != nil }, set: turn)).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(.press).disabled(busy)
            }
            if let song { SongShape(song: song, film: studio.scene?.film.time ?? 20).id(song.file).padding(12).well(14) }
            HStack(spacing: 8) {
                SearchField(prompt: "Search \(max(1000, desk.list.entries.count).formatted()) free songs", words: $words, typing: $typing)
                Menu {
                    Picker("Songs", selection: $mood) {
                        ForEach(SongList.Mood.allCases, id: \.self) { Text($0.title).tag(SongList.Mood?.some($0)) }
                        Divider()
                        Text("Your Songs").tag(SongList.Mood?.none)
                    }
                    .pickerStyle(.inline).labelsHidden()
                } label: { HStack(spacing: 5) { Text(mood?.title ?? "Yours"); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.7) } }
                .menuIndicator(.hidden).buttonStyle(SoftButton(height: 32, radius: 10, pad: 11)).fixedSize().help("How the songs feel")
            }
            rows.padding(.horizontal, -4)
            VStack(alignment: .leading, spacing: 9) {
                Text("Songs by Kevin MacLeod, free with a credit.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 4)
                Button(action: own) { Text("Add Your Own…").frame(maxWidth: .infinity) }.buttonStyle(SoftButton()).disabled(busy || desk.loading != nil)
            }
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: mood) { words = "" }
        .task {
            if song?.link == nil, song != nil { mood = nil }
            await desk.open()
            // The list opens where the film's song is.
            if let l = song?.link, let m = SongList.Mood.allCases.first(where: { m in desk.list.find(mood: m, most: 14).contains { $0.id == l } }) { mood = m }
        }
    }

    @ViewBuilder private var rows: some View {
        let mine = words.isEmpty && mood == nil
        ScrollView {
            LazyVStack(spacing: 2) {
                if mine { ForEach(desk.yours, id: \.file) { s in
                    row(s.title, s.artist.isEmpty ? "\(Int(s.bpm.rounded())) beats a minute" : s.artist, s.length, on: song?.file == s.file, loads: false) { studio.take { s } }
                        .contextMenu { Button("Remove from the List", systemImage: "minus.circle.fill") { desk.forget(s) } }
                } } else { ForEach(free) { e in
                    row(e.title, (e.feel + e.instruments.prefix(2)).joined(separator: ", "), e.length, on: song?.link == e.id, loads: desk.loading == e.id) { studio.take { try await desk.fetch(e) } }
                } }
            }
        }
        .scrollIndicators(.automatic).frame(maxHeight: .infinity)
        .overlay {
            if mine, desk.yours.isEmpty { note(desk.loading == "own" ? "Listening to your song" : "Drop a song here, or press Add Your Own.") }
            else if !mine, free.isEmpty { note(desk.list.entries.isEmpty ? desk.trouble ?? "Loading the songs" : "No song like that.") }
        }
    }

    private func note(_ t: String) -> some View { Text(t).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(20) }

    private func row(_ title: String, _ about: String, _ length: Double, on: Bool, loads: Bool, _ act: @escaping () -> Void) -> some View {
        Button { if !on { act() } } label: {
            HStack(spacing: 8) {
                ZStack {
                    if loads { ProgressView(value: max(0.04, desk.part)).progressViewStyle(.circular).controlSize(.small) }
                    else if on { Image(systemName: "speaker.wave.2.fill").symbolEffect(.variableColor.iterative, isActive: studio.playing && !Drawing.plain) }
                    else { Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                .font(.system(size: 13)).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(about).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text("\(Int(length) / 60):" + String(format: "%02d", Int(length) % 60)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7).frame(height: 42).contentShape(Rectangle())
        }
        .buttonStyle(SongRow(on: on)).disabled(busy).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func turn(_ on: Bool) {
        if !on { last = song; studio.tweak("No music", at: 0) { $0.plan.song = nil } }
        else if let last { studio.take { last } }
        else { let about = studio.name + " " + (studio.film?.plan.post ?? ""), m = mood; studio.take { try await desk.pick(for: about, mood: m) } }
    }

    private func own() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.prompt = "Use It"; p.message = "Pick a song you may use in a film."
        guard p.runModal() == .OK, let u = p.url else { return }
        words = ""; mood = nil
        studio.take { try await desk.add(u) }
    }
}

private struct SongRow: ButtonStyle {
    var on: Bool
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(on ? 0.13 : over ? 0.07 : 0)))
            .onHover { over = $0 }.scaleEffect(c.isPressed ? 0.985 : 1).animation(.snappy(duration: 0.18), value: c.isPressed)
    }
}

/// The song from end to end, loud and quiet. The bright part is under the film; it can be moved.
struct SongShape: View {
    var song: Song, film: Double
    @State private var peaks: [Float] = []
    @State private var pull: CGFloat = 0
    @State private var waits = false
    @State private var studio = Studio.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(song.title).font(.system(size: 13, weight: .medium)).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                Text(waits ? "Loading this part" : song.artist.replacingOccurrences(of: " (incompetech.com)", with: "")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .animation(.smooth(duration: 0.25).delay(waits ? 0.4 : 0), value: waits)
            GeometryReader { g in
                let part = clamp(film / max(song.length, 1), 0.04, 1), wide = g.size.width * part, x = clamp(g.size.width * song.start / max(song.length, 1) + pull, 0, g.size.width - wide)
                ZStack(alignment: .topLeading) {
                    bars(g.size, from: x, to: x + wide)
                    RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white, lineWidth: 2).frame(width: wide, height: g.size.height).shadow(color: .black.opacity(0.3), radius: 3).offset(x: x)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        // Pressed beside the part: it comes to the pointer. Pressed on it: it is pulled along.
                        let at = g.size.width * song.start / max(song.length, 1), inside = v.startLocation.x >= at && v.startLocation.x <= at + wide
                        pull = v.translation.width + (inside ? 0 : v.startLocation.x - at - wide / 2)
                    }
                    .onEnded { _ in move(to: (g.size.width * song.start / max(song.length, 1) + pull) / g.size.width * song.length) })
            }
            .frame(height: 46)
            .help("Drag to use another part of the song")
            .accessibilityElement().accessibilityLabel("Part of the song").accessibilityValue("from second \(Int(song.start))").accessibilityAdjustableAction { d in move(to: song.start + (d == .increment ? 8 : -8)) }
        }
        .task(id: MusicDesk.shared.grown) {
            guard let e = try? await MusicDesk.shared.sound(of: song) else { return }
            // While only the first part is there, the rest of the shape stays low.
            let there = e.length / max(song.length, 1), n = e.peaks.count
            withAnimation(.smooth(duration: 0.4)) { peaks = there > 0.98 ? e.peaks : (0..<n).map { i in let k = Double(i) / Double(n) / there; return k < 1 ? e.peaks[min(n - 1, Int(k * Double(n)))] : 0.06 } }
        }
        .onChange(of: song.start) { pull = 0 }
        .disabled(studio.worker != nil)
    }

    private func bars(_ size: CGSize, from: CGFloat, to: CGFloat) -> some View {
        let n = Int(size.width / 5)
        return Canvas { c, s in
            for i in 0..<n {
                let a = i * peaks.count / max(1, n), b = max(a + 1, (i + 1) * peaks.count / max(1, n)), v = peaks.isEmpty ? 0.08 : CGFloat(peaks[a..<min(b, peaks.count)].max() ?? 0), h = max(3, v * (s.height - 16)), x = CGFloat(i) * 5 + 1
                c.fill(Path(roundedRect: CGRect(x: x, y: (s.height - h) / 2, width: 3, height: h), cornerRadius: 1.5), with: .foreground)
                if x < from || x > to { c.blendMode = .destinationOut; c.fill(Path(CGRect(x: x - 0.5, y: 0, width: 4, height: s.height)), with: .color(.black.opacity(0.62))); c.blendMode = .normal }
            }
        }
    }

    private func move(to near: Double) {
        let now = song
        waits = true
        let t = studio.take {
            var s = now
            try await MusicDesk.shared.fit(&s, said: nil, near: clamp(near, 0, max(0, s.length - 4)))
            return s
        }
        // It stays where it was put while that part is on its way, and goes back when nothing came of it.
        Task { _ = await t.value; waits = false; withAnimation(.smooth(duration: 0.3)) { pull = 0 } }
    }
}
