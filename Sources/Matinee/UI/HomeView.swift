import AppKit
import MatineeCore
import SwiftUI

// MARK: What the next film is about

struct MacApp: Identifiable, Equatable {
    var url: URL, name: String, changed: Date
    var id: String { url.path }
    /// The Mac draws it sharp at any size.
    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
}

/// The apps on this Mac. The ones that changed last come first: whoever makes an app has just built it.
@MainActor @Observable final class MacApps {
    static let shared = MacApps()
    private(set) var all: [MacApp] = []

    func look() async {
        let found = await Task.detached(priority: .userInitiated) { () -> [MacApp] in
            let files = FileManager.default
            let folders = ["/Applications", NSHomeDirectory() + "/Applications"].map { URL(fileURLWithPath: $0) }
            return folders.flatMap { (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey, .addedToDirectoryDateKey], options: .skipsHiddenFiles)) ?? [] }.compactMap { u in
                guard u.pathExtension == "app", let info = NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist")), let id = info["CFBundleIdentifier"] as? String,
                      !id.hasPrefix("com.apple."), id != AppInfo.bundleID else { return nil }
                let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .addedToDirectoryDateKey])
                return MacApp(url: u, name: files.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""), changed: max(v?.contentModificationDate ?? .distantPast, v?.addedToDirectoryDate ?? .distantPast))
            }.sorted { $0.changed > $1.changed }
        }.value
        if found != all { all = found }
    }
}

/// What stands in the bar at the bottom of the start page.
@MainActor @Observable final class Maker {
    static let shared = Maker()
    var text = ""
    var app: MacApp?
    var source: String { app?.url.path ?? text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func go() { if source.isEmpty { WindowState.shared.ask += 1 } else { Studio.shared.make(source, askedBy: nil) } }
    func pick(_ a: MacApp) { app = a; text = ""; Studio.shared.trouble = nil; WindowState.shared.ask += 1 }
    /// Puts an app or a link in the bar, back on the start page.
    func place(_ u: URL) {
        if Studio.shared.phase != .start { Studio.shared.leave() }
        if u.isFileURL { return pick(MacApp(url: u, name: FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""), changed: .now)) }
        app = nil; text = u.absoluteString; Studio.shared.trouble = nil; WindowState.shared.ask += 1
    }
}

/// Picks an app that is not in the usual folder.
@MainActor enum AppChooser {
    static func open() {
        guard Studio.shared.mayLeave() else { return }
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.prompt = "Choose"; p.message = "Which app should the film be about?"
        guard p.runModal() == .OK, let u = p.url else { return }
        Maker.shared.place(u)
    }
}

// MARK: The start page

struct HomeView: View {
    var size: CGSize
    @State private var store = Store.shared
    @State private var apps = MacApps.shared

    private var low: Bool { size.height < 640 }
    /// The newest film gets what is left, so that both rows under it stand clear of the bar. In a low window they are scrolled to.
    private var heroHigh: CGFloat { store.films.count > 1 ? max(290, size.height * 0.44, size.height - 446) : max(270, size.height * (low ? 0.62 : 0.69)) }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 26) {
                if let first = store.films.first {
                    HeroView(film: first, size: CGSize(width: size.width, height: heroHigh)).id(first.id)
                    if store.films.count > 1 { shelf("Films") { ForEach(store.films.dropFirst()) { FilmCard(film: $0) } }.padding(.top, -18) }
                    if !apps.all.isEmpty { appShelf.padding(.top, store.films.count > 1 ? 0 : -18) }
                } else { welcome }
            }
            .padding(.bottom, 96)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: size.width, height: size.height)
        // What scrolls behind the bar at the bottom dissolves there.
        .mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .black.opacity(0.12)], startPoint: .top, endPoint: .bottom).frame(height: 44); Color.black.opacity(0.12).frame(height: 40) } }
        .task { await apps.look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await apps.look() } }
    }

    private func shelf<C: View>(_ title: String, spacing: CGFloat = 18, @ViewBuilder _ content: @escaping () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 28).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: spacing) { content() }.padding(.horizontal, 28).padding(.vertical, 6) }.scrollIndicators(.never).padding(.vertical, -6)
        }
    }

    private var appShelf: some View { shelf("Apps on this Mac", spacing: 8) { ForEach(apps.all.prefix(24)) { AppTile(app: $0, side: 58) } }.padding(.leading, 0) }

    /// Before the first film there is one question and the apps it could be about.
    private var welcome: some View {
        let side: CGFloat = low ? 58 : 84, columns = max(3, min(7, Int((size.width - 80) / (side + 44)))), rows = low ? 1 : 2
        return VStack(spacing: low ? 18 : 38) {
            VStack(spacing: 8) {
                Text("What did you make?").font(.system(size: low ? 28 : 40, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text("Pick an app or paste a link. Matinee uses it, films it and cuts the launch video.").font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(side + 44), spacing: 0), count: columns), spacing: 20) { ForEach(apps.all.prefix(columns * rows)) { AppTile(app: $0, side: side) } }
                .frame(width: CGFloat(columns) * (side + 44))
        }
        .frame(maxWidth: .infinity).frame(height: size.height - 96).padding(.top, 10)
    }
}

/// The newest film, playing over the whole width, with its name on it.
private struct HeroView: View {
    var film: SavedFilm, size: CGSize
    @State private var length: Double?
    @State private var place = CGRect.zero
    @State private var studio = Studio.shared

    private var tone: Tone { Tone.of(film) }
    private var shift: Double { min(160, size.width * 0.11) }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: tone.film.r, green: tone.film.g, blue: tone.film.b)
            PreviewLayer(film: film, plays: studio.phase == .start, broad: true, shift: shift)
            // The film gives way to the words, in its own colour.
            LinearGradient(stops: [.init(color: tone.color.opacity(0.96), location: 0), .init(color: tone.color.opacity(0.86), location: 0.2), .init(color: tone.color.opacity(0.36), location: 0.33), .init(color: tone.color.opacity(0), location: 0.46)], startPoint: .leading, endPoint: .trailing)
            words.padding(.leading, 28).padding(.bottom, 46)
        }
        .frame(width: size.width, height: size.height)
        .mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .black.opacity(0.7), .black.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom).frame(height: 36) } }
        .contentShape(Rectangle())
        .onTapGesture { open() }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("window")) } action: { place = $0 }
        .contextMenu { FilmMenu(film: film, open: { open() }) }
        .task(id: film.plan.short) { length = await Pictures.length(film) }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let i = Pictures.icon(film.iconFile, film.made, 60) { Image(nsImage: i).resizable().frame(width: 60, height: 60).padding(.bottom, 12).accessibilityHidden(true) }
            Text(film.plan.name).font(.system(size: 32, weight: .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
            if !film.plan.line.isEmpty { Text(film.plan.line).font(.system(size: 15)).lineLimit(1).padding(.top, 1) }
            Text([length.map(clockWords), film.made.formatted(.relative(presentation: .named))].compactMap(\.self).joined(separator: "  ·  ")).font(.system(size: 13)).opacity(0.75).padding(.top, 5)
            HStack(spacing: 8) {
                Button { open() } label: { Label("Play", systemImage: "play.fill") }.buttonStyle(SoftButton(pad: 16, bright: true)).help("Watch and change this film")
                Button { WindowState.shared.shareNext = true; open() } label: { Label("Share", systemImage: "square.and.arrow.up.fill") }.buttonStyle(SoftButton(height: 34))
                Menu { FilmMenu(film: film, open: { open() }) } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden).buttonStyle(SoftButton(pad: 10)).fixedSize().help("More").accessibilityLabel("More")
            }
            .padding(.top, 16)
        }
        .foregroundStyle(tone.dark ? .white : .black).frame(maxWidth: 340, alignment: .leading)
    }

    private func open() {
        // The film shrinks from here into its place: as high as this picture, as wide as a film.
        let wide = place.height * 16 / 9
        WindowState.shared.cradle = CGRect(x: place.midX + shift - wide / 2, y: place.minY, width: wide, height: place.height)
        studio.open(film)
    }
}

private struct FilmMenu: View {
    var film: SavedFilm, open: () -> Void
    var body: some View {
        Button("Open", systemImage: "play.fill", action: open)
        if let place = film.place.map({ AppInfo.movies.appendingPathComponent($0) }), FileManager.default.fileExists(atPath: place.path) {
            Button("Show in Finder", systemImage: "folder.fill") { NSWorkspace.shared.activateFileViewerSelecting([place]) }
        }
        Divider()
        Button("Move to Trash", systemImage: "trash.fill") { Store.shared.remove(film); Studio.shared.show("In the Trash") }
    }
}

private struct FilmCard: View {
    var film: SavedFilm
    @State private var over = false
    @State private var plays = false
    @State private var length: Double?
    @State private var place = CGRect.zero

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 9) {
                ZStack {
                    Rectangle().fill(.primary.opacity(0.08))
                    if let p = Pictures.file(film.poster, film.made) { Image(nsImage: p).resizable().scaledToFill() }
                    if plays { PreviewLayer(film: film) }
                }
                .frame(width: 232, height: 130.5).clipShape(RoundedRectangle(cornerRadius: Round.card, style: .continuous))
                .shadow(color: .black.opacity(over ? 0.34 : 0.2), radius: over ? 18 : 10, y: over ? 10 : 5)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("window")) } action: { place = $0 }
                VStack(alignment: .leading, spacing: 1) {
                    Text(film.plan.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text([length.map(clockWords), film.made.formatted(.relative(presentation: .named))].compactMap(\.self).joined(separator: "  ·  ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPress()).scaleEffect(over ? 1.025 : 1).move(.smooth(duration: 0.28), over)
        .onHover { over = $0; if !$0 { plays = false } }
        .task(id: over) { if over { try? await Task.sleep(for: .milliseconds(380)); if !Task.isCancelled { plays = true } } }
        .task(id: film.plan.short) { length = await Pictures.length(film) }
        .contextMenu { FilmMenu(film: film, open: open) }
        .accessibilityElement(children: .ignore).accessibilityLabel("Film of \(film.plan.name)").accessibilityAddTraits(.isButton)
    }

    private func open() { WindowState.shared.cradle = place; Studio.shared.open(film) }
}

/// An app that could be filmed. A press puts it into the bar.
struct AppTile: View {
    var app: MacApp, side: CGFloat
    var act: (() -> Void)?
    @State private var over = false
    @State private var maker = Maker.shared

    var body: some View {
        let on = maker.app == app
        Button { maker.pick(app); act?() } label: {
            VStack(spacing: 6) {
                Image(nsImage: app.icon).resizable().interpolation(.high).frame(width: side, height: side).shadow(color: .black.opacity(over ? 0.25 : 0), radius: 8, y: 5).scaleEffect(over ? 1.07 : 1)
                Text(app.name).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
            }
            .frame(width: side + 30).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.primary.opacity(on ? 0.13 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPress()).onHover { over = $0 }.move(.bouncy(duration: 0.3), over).move(.smooth(duration: 0.2), on)
        .help(app.name).accessibilityLabel(app.name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Every app on this Mac, with a search.
struct AppPicker: View {
    @Binding var open: Bool
    @State private var apps = MacApps.shared
    @State private var words = ""
    @FocusState private var typing: Bool

    var body: some View {
        let found = words.isEmpty ? apps.all : apps.all.filter { $0.name.localizedCaseInsensitiveContains(words) }
        VStack(spacing: 0) {
            SearchField(prompt: "Search apps", words: $words, typing: $typing).padding(14)
                .onSubmit { if let a = found.first { Maker.shared.pick(a); open = false } }
            ScrollView { LazyVGrid(columns: Array(repeating: GridItem(.fixed(88), spacing: 4), count: 4), spacing: 4) { ForEach(found) { AppTile(app: $0, side: 48) { open = false } } }.padding(.horizontal, 12) }
                .overlay { if found.isEmpty { Text("No app like that.").font(.system(size: 13)).foregroundStyle(.secondary) } }
            HStack { Spacer(); Button("Choose Another…") { open = false; AppChooser.open() }.buttonStyle(SoftButton(height: 30)) }.padding(12)
        }
        .frame(width: 400, height: 400).onAppear { typing = true }
    }
}

struct SearchField: View {
    var prompt: String
    @Binding var words: String
    var typing: FocusState<Bool>.Binding
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            TextField(prompt, text: $words).textFieldStyle(.plain).font(.system(size: 13)).focused(typing)
            if !words.isEmpty { Button { words = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("Clear") }
        }
        .padding(.horizontal, 10).frame(height: 32).well(10)
    }
}

/// Who makes the films. In the top bar, because a better model makes better films.
struct BrainMenu: View {
    @State private var hub = AIHub.shared
    @State private var store = Store.shared

    var body: some View {
        Menu {
            Section("Films are made by") {
                Picker("Films are made by", selection: $store.settings.brain) {
                    Text("The best one you have").tag("")
                    if AIHub.appleReady { Text("Apple’s model, on this Mac").tag("apple") }
                    ForEach(hub.ready) { p in Text(p.models.first { $0.id == p.model }?.name ?? p.model).tag(p.id) }
                }
                .pickerStyle(.inline).labelsHidden()
            }
            Divider()
            Button("Add a Better One…", systemImage: "plus") { SettingsWindow.open(.ai) }
        } label: {
            HStack(spacing: 7) { Image(systemName: "sparkles").font(.system(size: 13)); Text(hub.brainName).font(.system(size: 13, weight: .medium)).lineLimit(1); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.7) }.padding(.horizontal, 12)
        }
        .menuIndicator(.hidden).buttonStyle(GlassButton()).fixedSize().help("Who makes your films").accessibilityLabel("Films are made by \(hub.brainName)")
    }
}
