import AppKit
import MatineeCore
import SwiftUI
import UniformTypeIdentifiers

/// SwiftUI has a `Shape` of its own.
typealias FilmShape = MatineeCore.Shape

/// What the window knows about itself.
@MainActor @Observable final class WindowState {
    static let shared = WindowState()
    var isFull = false
    enum Page { case options, music, share }
    /// What the side pane shows.
    var page = Page.options
    var sharing: Bool { get { page == .share } set { page = newValue ? .share : page == .share ? .options : page } }
    var music: Bool { get { page == .music } set { page = newValue ? .music : page == .music ? .options : page } }
    /// The side pane is open. Nil: when there is room for it.
    var side: Bool?
    var roomy = true
    var sideOpen: Bool { page != .options || side ?? roomy }
    func toggleSide() { if sideOpen { page = .options; side = false } else { side = true } }
    /// Goes up when the field wants the keyboard.
    var ask = 0
    var wish = 0
    /// The list of apps is open.
    var picking = false
    /// Where the next film grows out of.
    var cradle = CGRect.zero
    /// The start page takes the colour of the newest film, and a film its own. One that is being made has it as soon as its page is there.
    static var tone: Tone? {
        let s = Studio.shared, newest = Store.shared.films.first
        return switch s.phase {
        case .start: newest.map(Tone.of)
        case .work: s.colour.map(Tone.init) ?? newest.map(Tone.of)
        case .film: s.film.map(Tone.of)
        }
    }
    /// The next film opens with the share pane.
    @ObservationIgnored var shareNext = false
}

/// Where everything is, for a window of a size.
struct Layout {
    static let side: CGFloat = 308
    /// `bare`: no shots yet, so there is no line for them either.
    var size: CGSize, phase: Studio.Phase, open: Bool, bare: Bool
    let top: CGFloat = 52, edge: CGFloat = 14
    static func roomy(_ size: CGSize) -> Bool { size.width >= 1020 }
    /// The side pane stands beside the film, or over it in a small window.
    var docked: Bool { phase == .film && open && Self.roomy(size) }
    var room: CGFloat { size.width - (docked ? Self.side + edge : 0) }
    var bar: CGRect { let w = min(phase == .start ? 600 : 660, room - edge * 2); return CGRect(x: (room - w) / 2, y: size.height - edge - 52, width: w, height: 52) }
    var strip: CGFloat { size.height > 640 ? (phase == .film ? 54 : 72) : 44 }
    var tray: CGRect { let h = strip + 20 + (phase == .film ? 0 : 24); return CGRect(x: edge, y: bar.minY - 10 - h, width: room - edge * 2, height: h) }
    var area: CGRect { CGRect(x: edge, y: top + 4, width: max(60, room - edge * 2), height: max(60, (bare ? bar : tray).minY - 16 - top - 4)) }
    var pane: CGRect { CGRect(x: size.width - Self.side - edge, y: top + 4, width: Self.side, height: size.height - top - 4 - edge) }
    func film(_ shape: FilmShape) -> CGRect { StageNSView.fit(phase == .film ? Double(shape.rawValue) : 0, in: area) }

    /// The line of the finished film: between the play button and the clock.
    var line: CGRect { phase == .film ? CGRect(x: tray.minX + 54, y: tray.minY + 10, width: tray.width - 54 - 92, height: strip) : tray.insetBy(dx: 10, dy: 10) }

    /// The places of the shots.
    func shots(_ cards: [Studio.Card]) -> [CGRect] {
        guard !cards.isEmpty else { return [] }
        let gap: CGFloat = phase == .film ? 2 : 10, inner = line.width - gap * CGFloat(cards.count - 1)
        let all = phase == .film ? cards.reduce(0) { $0 + $1.seconds } : Double(cards.count)
        // While filming, a few shots do not stretch over the whole window.
        let wide = phase == .film ? inner : min(inner, CGFloat(cards.count) * strip * 16 / 9)
        var x = line.minX + (inner - wide) / 2, out: [CGRect] = []
        for c in cards {
            let w = wide * (phase == .film ? c.seconds / all : 1 / all)
            out.append(CGRect(x: x, y: line.minY, width: max(4, w), height: strip))
            x += w + gap
        }
        return out
    }
}

struct StudioView: View {
    @State private var studio = Studio.shared
    @State private var state = WindowState.shared
    @State private var gate = Gate.shared
    @State private var flight: Flight?
    @State private var dropping = false
    @Environment(\.colorScheme) private var system
    @Environment(\.accessibilityReduceMotion) private var calm

    struct Flight: Equatable { var card: Int, image: CGImage, there = false }

    var body: some View {
        GeometryReader { g in
            let l = Layout(size: g.size, phase: studio.phase, open: state.sideOpen, bare: studio.cards.isEmpty), film = l.film(studio.shape), tone = tone, scheme: ColorScheme = studio.phase == .film ? .dark : tone.map { $0.dark ? .dark : .light } ?? system
            ZStack(alignment: .topLeading) {
                ground(tone, scheme)
                StageLayer(area: l.area, cradle: studio.phase != .start ? nil : state.cradle.isEmpty ? l.bar : state.cradle, bright: scheme == .light).accessibilityHidden(true)
                if studio.phase == .start { HomeView(size: g.size).environment(\.colorScheme, scheme).transition(.opacity) }
                Group {
                    if studio.phase == .film { stage(film) }
                    if studio.phase == .work, let o = studio.opening { OpeningView(opening: o).position(x: l.area.midX, y: l.area.midY).transition(calm ? .opacity : .scale(scale: 0.7).combined(with: .opacity)) }
                    if studio.phase != .start, !studio.cards.isEmpty { Deck(shots: l.shots(studio.cards), frame: l.tray, line: l.line, hidden: flight?.card).transition(calm ? .opacity : .move(edge: .bottom).combined(with: .opacity)) }
                    if let f = flight { flying(f, from: film, to: l.shots(studio.cards), studio.cards) }
                    BottomBar().frame(width: l.bar.width, height: l.bar.height).offset(x: l.bar.minX, y: l.bar.minY)
                    if let q = studio.question { AskView(question: q).position(x: film.midX, y: film.midY).transition(calm ? .opacity : .scale(scale: 0.5).combined(with: .opacity)) }
                    TopBar(width: g.size.width, height: l.top)
                    if studio.phase == .film, state.sideOpen { side(l) }
                }
                .environment(\.colorScheme, scheme)
                over(g.size, l.room).environment(\.colorScheme, scheme)
            }
            .coordinateSpace(.named("window"))
            .move(.smooth(duration: 0.55), studio.phase)
            .move(.bouncy(duration: 0.5, extraBounce: 0.03), studio.question == nil)
            .move(.smooth(duration: 0.45), studio.opening).move(.smooth(duration: 0.5), studio.cards.isEmpty)
            .move(.smooth(duration: 0.42), state.sideOpen)
            .onChange(of: Layout.roomy(g.size), initial: true) { _, r in state.roomy = r }
            .onChange(of: studio.landed?.card) { _, id in
                guard let id, let image = studio.landed?.image, !calm else { return }
                flight = Flight(card: id, image: image)
                withAnimation(.spring(response: 0.62, dampingFraction: 0.8)) { flight?.there = true } completion: { if flight?.card == id { flight = nil } }
            }
        }
        .ignoresSafeArea()
        .dropDestination(for: URL.self) { urls, _ in drop(urls) } isTargeted: { dropping = $0 && studio.worker == nil }
        .onChange(of: studio.phase) {
            if studio.phase != .film { state.page = .options } else if state.shareNext { state.shareNext = false; state.sharing = true }
            if studio.phase != .start { state.cradle = .zero }
        }
    }

    private var tone: Tone? { WindowState.tone }

    /// The desktop shows through. While a film plays, the lights go down.
    private func ground(_ tone: Tone?, _ scheme: ColorScheme) -> some View {
        ZStack {
            if Drawing.plain { scheme == .dark ? Color(white: 0.15) : Color(white: 0.94) } else { WindowGlass() }
            (scheme == .dark ? Color.black.opacity(0.16) : Color.white.opacity(0.35))
            if let tone { (studio.phase == .film ? tone.night.opacity(0.88) : tone.color.opacity(0.84)).transition(.opacity) }
        }
        .animation(calm ? nil : .easeInOut(duration: 0.7), value: tone).animation(calm ? nil : .easeInOut(duration: 0.7), value: studio.phase)
        .gesture(WindowDragGesture())
    }

    @ViewBuilder private func side(_ l: Layout) -> some View {
        if !l.docked { Color.black.opacity(0.001).onTapGesture { state.page = .options; state.side = false }.accessibilityHidden(true).transition(.identity) }
        SidePane(over: !l.docked).frame(width: l.pane.width, height: l.pane.height).offset(x: l.pane.minX, y: l.pane.minY)
            .transition(calm ? .opacity : .move(edge: .trailing).combined(with: .opacity))
    }

    /// The film can be pressed: play and pause.
    private func stage(_ r: CGRect) -> some View {
        Button { studio.toggle() } label: { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(.plain).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            .accessibilityLabel(studio.playing ? "Pause the film" : "Play the film")
    }

    private func flying(_ f: Flight, from: CGRect, to: [CGRect], _ cards: [Studio.Card]) -> some View {
        let i = cards.firstIndex { $0.id == f.card }, end = i.flatMap { to.indices.contains($0) ? to[$0] : nil } ?? from, r = f.there ? end : from
        return Image(decorative: f.image, scale: 1).resizable().scaledToFill().frame(width: r.width, height: r.height).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(f.there ? 0 : 0.4), radius: 26, y: 18).position(x: r.midX, y: r.midY).allowsHitTesting(false).accessibilityHidden(true)
    }

    /// What lies on top of everything: questions, short messages and the place to drop things.
    @ViewBuilder private func over(_ size: CGSize, _ room: CGFloat) -> some View {
        let open = studio.needsPermission || gate.asking != nil
        ZStack {
            if open { Color.black.opacity(0.3).transition(.opacity) }
            if let a = gate.asking { GateCard(asking: a).transition(calm ? .opacity : .scale(scale: 0.92).combined(with: .opacity)) }
            else if studio.needsPermission { PermissionCard().transition(calm ? .opacity : .scale(scale: 0.92).combined(with: .opacity)) }
            if dropping { dropPlace.transition(calm ? .opacity : .scale(scale: 0.9).combined(with: .opacity)) }
        }
        .frame(width: size.width, height: size.height).move(.smooth(duration: 0.3), open).move(.bouncy(duration: 0.35), dropping)
        ToastView().frame(width: room).padding(.top, 62)
    }

    private var dropPlace: some View {
        VStack(spacing: 10) {
            Image(systemName: studio.phase == .film ? "music.note" : "arrow.down.app.fill").font(.system(size: 38, weight: .medium))
            Text(studio.phase == .film ? "Drop a song for this film" : "Drop an app or a link to film it").font(.system(size: 15, weight: .medium))
        }
        .frame(width: 300, height: 168).pane(28, dense: true).allowsHitTesting(false)
    }

    private func drop(_ urls: [URL]) -> Bool {
        guard let u = urls.first, studio.worker == nil else { return false }
        if MusicDesk.isSong(u) {
            guard studio.phase == .film else { studio.show("Make a film first. Then drop the song on it."); return false }
            studio.take { try await MusicDesk.shared.add(u) }
            return true
        }
        if u.isFileURL, u.pathExtension != "app" { studio.show(studio.phase == .film ? "Drop a song, an app or a link." : "Drop an app or a link."); return false }
        Maker.shared.app = nil; Maker.shared.text = u.isFileURL ? "" : u.absoluteString
        studio.make(u.isFileURL ? u.path : u.absoluteString, askedBy: nil)
        return true
    }
}

// MARK: The bar on top

private struct TopBar: View {
    var width: CGFloat, height: CGFloat
    @State private var studio = Studio.shared
    @State private var state = WindowState.shared
    @Namespace private var home

    private var back: String { studio.phase == .work ? "Stop and go back" : "All films" }

    var body: some View {
        ZStack {
            if studio.phase != .start { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
            HStack(spacing: 10) {
                if studio.phase != .start {
                    Button { if studio.mayLeave() { studio.leave() } } label: { Image(systemName: "chevron.left") }.buttonStyle(GlassButton()).help(back).accessibilityLabel(back)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(studio.name.isEmpty ? studio.opening?.name ?? "New film" : studio.name).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        Text(under).font(.system(size: 11.5)).foregroundStyle(.secondary).contentTransition(.numericText())
                    }
                    .lineLimit(1).padding(.leading, 2).allowsHitTesting(false)
                }
                Spacer(minLength: 12)
                if studio.phase == .start { BrainMenu() }
                if studio.phase == .film {
                    HStack(spacing: 0) { ForEach(FilmShape.allCases, id: \.self) { s in
                        Button { studio.shape = s } label: { RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.foreground).frame(width: [18, 13, 9][s.rawValue], height: [10, 13, 16][s.rawValue]) }
                            .buttonStyle(PickButton(picked: studio.shape == s, size: CGSize(width: 38, height: 30), home: home)).help("\(s.title) (⌘\(s.rawValue + 1))").accessibilityLabel(s.title).accessibilityAddTraits(studio.shape == s ? .isSelected : [])
                    } }
                    .padding(3).pane(13).move(.snappy(duration: 0.28), studio.shape)
                    Button { state.toggleSide() } label: { Image(systemName: "slider.horizontal.3") }
                        .buttonStyle(GlassButton(on: state.sideOpen && state.page != .share)).help("Look, music and more (⌥⌘I)").accessibilityLabel("Look, music and more")
                    Button { state.sharing.toggle() } label: { Label("Share", systemImage: "square.and.arrow.up.fill") }.buttonStyle(MainButton(height: 36)).help("Save it or post it (⌘S)")
                }
            }
            .padding(.leading, state.isFull ? 14 : 92).padding(.trailing, 14)
        }
        .frame(width: width, height: height)
    }

    private var under: String {
        if studio.phase == .film { return studio.worker == nil ? studio.saying : "Changing the film" }
        let got = studio.cards.filter { $0.state == .got }.count
        return studio.cards.isEmpty ? "Getting ready" : got == studio.cards.count ? "Cutting the film" : "Shot \(got + 1) of \(studio.cards.count)"
    }
}

// MARK: The bar at the bottom

/// One piece of glass for the whole way: what to film, what is happening, and what to change.
private struct BottomBar: View {
    @State private var studio = Studio.shared
    @State private var state = WindowState.shared
    @State private var maker = Maker.shared
    @State private var wish = ""
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            switch studio.phase {
            case .start: start.transition(.blurReplace)
            case .work: work.transition(.blurReplace)
            case .film: film.transition(.blurReplace)
            }
        }
        .padding(.leading, 9).padding(.trailing, 9).frame(maxWidth: .infinity, maxHeight: .infinity)
        .pane(Round.bar, thick: true)
        .overlay(alignment: .top) { trouble.alignmentGuide(.top) { $0[.bottom] + 10 } }
        .move(.smooth(duration: 0.3), studio.trouble).move(.smooth(duration: 0.25), maker.app).move(.snappy(duration: 0.25), wish.isEmpty)
        .onAppear { if studio.phase == .start { typing = true } }
        .onChange(of: state.ask) { typing = true }
        .onChange(of: state.wish) { typing = true }
        .onChange(of: studio.phase) { wish = ""; if studio.phase == .work { typing = false; maker.app = nil; maker.text = "" } }
    }

    @ViewBuilder private var trouble: some View {
        if studio.phase == .start, let t = studio.trouble {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13))
                Text(t).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                Button { studio.trouble = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.buttonStyle(.plain).accessibilityLabel("Close")
            }
            .padding(.horizontal, 15).padding(.vertical, 11).pane(15, dense: true).transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var start: some View {
        HStack(spacing: 8) {
            Button { state.picking = true } label: { Image(systemName: "square.grid.2x2.fill") }.buttonStyle(IconButton(on: state.picking)).help("Choose an app on this Mac (⌘O)").accessibilityLabel("Choose an app")
                .popover(isPresented: $state.picking, arrowEdge: .top) { AppPicker(open: $state.picking) }
            if let a = maker.app {
                HStack(spacing: 8) {
                    Image(nsImage: a.icon).resizable().interpolation(.high).frame(width: 24, height: 24)
                    Text(a.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    Button { maker.app = nil; typing = true } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 18, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain).help("Take it out").accessibilityLabel("Take \(a.name) out")
                }
                .padding(.leading, 6).padding(.trailing, 5).frame(height: 34).well(Round.button).transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
                Spacer(minLength: 0)
            } else {
                TextField("Paste a link or choose an app", text: $maker.text).textFieldStyle(.plain).font(.system(size: 15)).focused($typing).onSubmit(maker.go).transition(.opacity)
            }
            Button("Make a Film", action: maker.go).buttonStyle(MainButton()).keyboardShortcut(Gate.shared.asking == nil && !studio.needsPermission ? .defaultAction : nil)
        }
    }

    private var work: some View {
        HStack(spacing: 11) {
            ZStack {
                if studio.handedOver != nil { Image(systemName: "hand.raised.fill") }
                else if studio.paused { Image(systemName: "pause.fill") }
                else if Drawing.plain { Image(systemName: "circle.dotted") }
                else { ProgressView().controlSize(.small) }
            }
            .font(.system(size: 14)).frame(width: 26).accessibilityHidden(true)
            ZStack(alignment: .leading) { Text(studio.saying).font(.system(size: 14)).lineLimit(1).id(studio.saying).transition(.blurReplace) }
                .frame(maxWidth: .infinity, alignment: .leading).clipped().move(.smooth(duration: 0.35), studio.saying)
            if studio.handedOver != nil { Button("Done") { studio.handBack() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction) }
            else { Button { studio.toggle() } label: { Text(studio.paused ? "Go On" : "Pause").frame(width: 46) }.buttonStyle(SoftButton()).help(studio.paused ? "Go on (Space)" : "Pause (Space)") }
        }
        .padding(.leading, 4)
    }

    private var film: some View {
        HStack(spacing: 9) {
            ZStack { if studio.worker != nil, !Drawing.plain { ProgressView().controlSize(.small) } else { Image(systemName: "wand.and.sparkles").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary) } }.frame(width: 28).accessibilityHidden(true)
            if studio.worker != nil { Text(studio.saying).font(.system(size: 14)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).transition(.blurReplace) }
            else { TextField("Change anything, in your own words", text: $wish).textFieldStyle(.plain).font(.system(size: 14)).focused($typing).onSubmit(send) }
            if !wish.isEmpty, studio.worker == nil { Button("Change", action: send).buttonStyle(MainButton()).transition(.scale(scale: 0.8, anchor: .trailing).combined(with: .opacity)) }
        }
        .padding(.leading, 4)
        .move(.smooth(duration: 0.3), studio.worker == nil)
    }

    private func send() { let w = wish.trimmingCharacters(in: .whitespaces); if !w.isEmpty { studio.wish(w); wish = "" } }
}

// MARK: Before the first picture

private struct OpeningView: View {
    var opening: Studio.Opening
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        VStack(spacing: 14) {
            if let app = opening.app { icon(Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().interpolation(.high).frame(width: 104, height: 104)) }
            else { icon(Image(systemName: "globe").font(.system(size: 44, weight: .medium)).frame(width: 92, height: 92).pane(24, thick: true)) }
            Text(opening.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
        }
        .frame(maxWidth: 400).accessibilityElement(children: .combine)
    }

    /// It breathes while it waits.
    @ViewBuilder private func icon(_ i: some View) -> some View {
        if calm || Drawing.plain { i } else { i.phaseAnimator([1, 1.05]) { v, s in v.scaleEffect(s) } animation: { _ in .easeInOut(duration: 0.9) } }
    }
}

// MARK: The one question

private struct AskView: View {
    var question: Studio.Question
    @State private var studio = Studio.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("What should people remember?").font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("Say nothing and it takes the first.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .padding(.leading, 4)
            VStack(spacing: 6) {
                ForEach(Array(question.ideas.enumerated()), id: \.offset) { i, idea in
                    Button { studio.pick(i) } label: {
                        HStack(spacing: 10) {
                            Text(idea.say).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(i + 1)").font(.system(size: 12, weight: .medium)).monospacedDigit().opacity(0.7)
                        }
                        .foregroundStyle(i == 0 ? .white : .primary).padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 44)
                        .background { ZStack(alignment: .leading) {
                            i == 0 ? Color.press : Color.primary.opacity(0.09)
                            if i == 0 { GeometryReader { g in Color.pressDeep.frame(width: g.size.width * question.filled) } }
                        } }
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).contentShape(Rectangle())
                    }
                    .buttonStyle(CardPress()).keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [])
                }
            }
        }
        .padding(16).frame(width: 400).pane(26, dense: true).shadow(color: .black.opacity(0.3), radius: 36, y: 22)
        .onHover { studio.hesitating = $0 }.onDisappear { studio.hesitating = false }
    }
}

// MARK: The shots

/// While filming: where the shots land. Afterwards: the line of the film.
private struct Deck: View {
    var shots: [CGRect], frame: CGRect, line: CGRect, hidden: Int?
    @State private var studio = Studio.shared
    private var film: Bool { studio.phase == .film }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: frame.width, height: frame.height).pane(Round.bar)
            ForEach(Array(studio.cards.enumerated()), id: \.element.id) { i, card in
                if shots.indices.contains(i) { shot(card, i, shots[i]) }
            }
            if film {
                Button { studio.toggle() } label: { Image(systemName: studio.playing ? "pause.fill" : "play.fill").font(.system(size: 17)).contentTransition(.symbolEffect(.replace)) }
                    .buttonStyle(IconButton(size: CGSize(width: 38, height: 44))).help(studio.playing ? "Pause (Space)" : "Play (Space)").accessibilityLabel(studio.playing ? "Pause" : "Play")
                    .offset(x: 9, y: (frame.height - 44) / 2)
                Playhead(width: line.width, height: line.height).offset(x: line.minX - frame.minX, y: line.minY - frame.minY)
                Clock().frame(width: 78, height: frame.height).offset(x: frame.width - 86)
            }
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading).offset(x: frame.minX, y: frame.minY)
        .move(.smooth(duration: 0.7), studio.cards.map(\.id))
    }

    private func shot(_ card: Studio.Card, _ i: Int, _ r: CGRect) -> some View {
        let last = i == studio.cards.count - 1, out: CGFloat = 11, small: CGFloat = film ? 3 : out
        let shape = UnevenRoundedRectangle(topLeadingRadius: i == 0 ? out : small, bottomLeadingRadius: i == 0 ? out : small, bottomTrailingRadius: last ? out : small, topTrailingRadius: last ? out : small, style: .continuous)
        return VStack(spacing: 6) {
            ZStack {
                shape.fill(.primary.opacity(0.09))
                if let image = card.image, hidden != card.id { Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: r.width, height: r.height).clipShape(shape).transition(.opacity) }
                if card.state == .now { shape.strokeBorder(Color.press, lineWidth: 2.5) }
            }
            .frame(width: r.width, height: r.height)
            if !film { Text(card.name).font(.system(size: 12)).foregroundStyle(card.state == .planned ? .secondary : .primary).lineLimit(1).frame(width: r.width, height: 16) }
        }
        .contentShape(Rectangle()).help(film ? card.name : "")
        .contextMenu { if film, card.id > 0 { menu(card.id) } }
        .offset(x: r.minX - frame.minX, y: r.minY - frame.minY)
        .accessibilityElement(children: .ignore).accessibilityLabel("Shot: \(card.name)").accessibilityValue(card.state == .planned ? "planned" : card.state == .now ? "being filmed" : "")
    }

    @ViewBuilder private func menu(_ id: Int) -> some View {
        Button("Move Earlier", systemImage: "arrow.left") { shift(id, -1) }
        Button("Move Later", systemImage: "arrow.right") { shift(id, 1) }
        Button("Leave Out", systemImage: "minus.circle.fill") { studio.tweak("Left out") { f in if let i = f.plan.takes.firstIndex(where: { $0.id == id }) { f.plan.takes[i].used = false } } }
        if studio.film?.plan.takes.contains(where: { !$0.used }) == true { Button("Bring All Shots Back", systemImage: "arrow.uturn.backward") { studio.tweak("All shots are back") { f in for i in f.plan.takes.indices { f.plan.takes[i].used = true } } } }
    }

    private func shift(_ id: Int, _ by: Int) {
        studio.tweak(nil) { f in
            guard let i = f.plan.takes.firstIndex(where: { $0.id == id }) else { return }
            let j = i + by
            if f.plan.takes.indices.contains(j) { f.plan.takes.swapAt(i, j) }
        }
    }
}

private struct Clock: View {
    private var clock = FilmClock.shared, studio = Studio.shared
    var body: some View {
        let all = studio.scene?.film.time ?? 0
        HStack(spacing: 0) { Text(Self.words(clock.time)); Text(" / \(Self.words(all))").foregroundStyle(.secondary) }.font(.system(size: 12)).monospacedDigit().fixedSize()
    }
    static func words(_ t: Double) -> String { "\(Int(t) / 60):" + String(format: "%02d", Int(t) % 60) }
}

/// The white line that says where the film is. The whole strip can be dragged.
private struct Playhead: View {
    var width: CGFloat, height: CGFloat
    private var clock = FilmClock.shared, studio = Studio.shared
    init(width: CGFloat, height: CGFloat) { self.width = width; self.height = height }

    var body: some View {
        let all = max(0.1, studio.scene?.film.time ?? 1)
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
            RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 3.5, height: height + 10).shadow(color: .black.opacity(0.6), radius: 2.5)
                .offset(x: clock.time / all * width - 1.75, y: -5)
        }
        .frame(width: width, height: height)
        // A right click goes on to the shot, for its menu.
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in studio.seek(clamp(v.location.x / width, 0, 1) * all) })
        .accessibilityElement().accessibilityLabel("Place in the film").accessibilityValue("\(Int(clock.time)) seconds of \(Int(all))")
        .accessibilityAdjustableAction { d in studio.seek(clamp(clock.time + (d == .increment ? 1 : -1), 0, all)) }
    }
}

@MainActor enum Files {
    static func save() {
        let s = Studio.shared
        Task { do { _ = try await s.save(FilmShape.allCases); s.show("Saved in Movies › Matinee") } catch { s.show(error.localizedDescription) } }
    }
}

// MARK: Short messages and questions

private struct ToastView: View {
    @State private var studio = Studio.shared
    var body: some View {
        ZStack {
            if let t = studio.toast {
                Text(t.text).font(.system(size: 13, weight: .medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10).pane(14, dense: true).shadow(color: .black.opacity(0.2), radius: 14, y: 8)
                    .frame(maxWidth: 440).id(t.id).transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: t.id) { AccessibilityNotification.Announcement(t.text).post(); try? await Task.sleep(for: .seconds(max(2.4, Double(t.text.count) * 0.055))); if studio.toast?.id == t.id { studio.toast = nil } }
            }
        }
        .move(.bouncy(duration: 0.45), studio.toast).allowsHitTesting(false)
    }
}

/// The user says yes or no to an agent from outside, once for each connection.
@MainActor @Observable final class Gate {
    static let shared = Gate()
    struct Asking: Equatable { var id = UUID(); var title: String, words: String }
    private(set) var asking: Asking?
    @ObservationIgnored private var waiting: [(Asking, CheckedContinuation<Bool, Never>)] = []

    /// `patience`: after so many seconds without an answer it is a no.
    func ask(_ title: String, _ words: String, patience: Double? = nil) async -> Bool {
        #if DEBUG
        // Only in test builds with a home of their own: nobody sits in front of them to say yes.
        if AppInfo.testHome != nil, ProcessInfo.processInfo.environment["MATINEE_YES"] == "1" { return true }
        #endif
        let a = Asking(title: title, words: words)
        let clock = patience.map { s in Task { try await Task.sleep(for: .seconds(s)); self.drop(a.id) } }
        defer { clock?.cancel() }
        return await withCheckedContinuation { c in
            waiting.append((a, c))
            next()
        }
    }

    private func drop(_ id: UUID) {
        guard let i = waiting.firstIndex(where: { $0.0.id == id }) else { return }
        waiting.remove(at: i).1.resume(returning: false)
        if i == 0 { next() }
    }

    private func next() {
        asking = waiting.first?.0
        guard asking != nil, !Drawing.plain else { return }
        MainWindow.show()
        NSApp.requestUserAttention(.criticalRequest)
    }

    func answer(_ yes: Bool) {
        guard !waiting.isEmpty else { return }
        waiting.removeFirst().1.resume(returning: yes)
        next()
    }
}

/// A question of the app itself, built like the Mac's own.
private struct Card<Content: View>: View {
    var title: String, words: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 60, height: 60).padding(.leading, -4).padding(.bottom, 10).accessibilityHidden(true)
            Text(title).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(words).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
            content.padding(.top, 16)
        }
        .padding(20).frame(width: 360).pane(28, dense: true).shadow(color: .black.opacity(0.35), radius: 40, y: 24)
    }
}

private struct GateCard: View {
    var asking: Gate.Asking
    var body: some View {
        Card(title: asking.title, words: asking.words) {
            HStack(spacing: 8) {
                Button { Gate.shared.answer(false) } label: { Text("Don’t Allow").frame(maxWidth: .infinity) }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
                Button { Gate.shared.answer(true) } label: { Text("Allow").frame(maxWidth: .infinity) }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// macOS wants a yes for seeing and using other apps. Only for filming Mac apps and the user's own browser.
private struct PermissionCard: View {
    @State private var see = Permission.canSee
    @State private var touch = Permission.canTouch

    var body: some View {
        Card(title: "To film an app, macOS asks you twice", words: "Websites can be filmed without this. macOS may want to open Matinee again after the first one.") {
            VStack(spacing: 12) {
                VStack(spacing: 0) {
                    PermissionRow(icon: "rectangle.inset.filled.and.person.filled", name: "See the app", about: "Screen Recording", on: see) { Permission.askToSee() }
                    Divider().padding(.leading, 46)
                    PermissionRow(icon: "cursorarrow", name: "Use the app", about: "Accessibility", on: touch) { Permission.askToTouch() }
                }
                .well(14)
                HStack(spacing: 8) {
                    Button { Studio.shared.needsPermission = false } label: { Text("Not Now").frame(maxWidth: .infinity) }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
                    Button { Studio.shared.needsPermission = false; if Studio.shared.phase == .start, !Maker.shared.source.isEmpty { Maker.shared.go() } } label: { Text("Continue").frame(maxWidth: .infinity) }.buttonStyle(MainButton()).disabled(!(see && touch)).keyboardShortcut(.defaultAction)
                }
            }
        }
        .task { while !Task.isCancelled { see = Permission.canSee; touch = Permission.canTouch; try? await Task.sleep(for: .seconds(1)) } }
    }
}

struct PermissionRow: View {
    var icon: String, name: String, about: String, on: Bool, ask: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15)).frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) { Text(name).font(.system(size: 13, weight: .medium)); Text(about).font(.system(size: 12)).foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            ZStack(alignment: .trailing) { if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).accessibilityLabel("On") } else { Button("Allow…", action: ask).buttonStyle(SoftButton(height: 28, radius: 9, pad: 11)).fixedSize() } }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).frame(minHeight: 50)
    }
}
