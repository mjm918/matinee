import AVFoundation
import Foundation
import Testing
@testable import MatineeCore

/// Drums at known places, with hum and hiss around them.
private func drums(bpm: Double, from first: Double, seconds: Double, quietUntil: Double = 0) throws -> URL {
    let rate = 44100.0, n = Int(seconds * rate), url = FileManager.default.temporaryDirectory.appendingPathComponent("drums-\(UUID().uuidString).wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!, buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
    buffer.frameLength = AVAudioFrameCount(n)
    let out = buffer.floatChannelData![0]
    var seed: UInt64 = 7
    func hiss() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(Int64(bitPattern: seed >> 33) % 1000) / 1000 - 0.5 }
    for i in 0..<n { let t = Double(i) / rate; out[i] = Float(sin(t * 2 * .pi * 220)) * 0.03 + hiss() * 0.01 }
    var k = 0
    while first + Double(k) * 30 / bpm < seconds - 0.3 {
        let at = first + Double(k) * 30 / bpm, start = Int(at * rate), loud: Float = at < quietUntil ? 0.05 : 1
        for j in 0..<Int(0.16 * rate) where start + j < n {
            let s = Double(j) / rate
            // A deep drum on the bar, a lighter one on every beat, a hat between them.
            if k % 8 == 0 { out[start + j] += loud * Float(sin(2 * .pi * 58 * s) * exp(-s * 18)) * 0.8 }
            if k % 2 == 0 { out[start + j] += loud * Float(sin(2 * .pi * 190 * s) * exp(-s * 40)) * 0.4 }
            out[start + j] += loud * hiss() * Float(exp(-s * 90)) * (k % 2 == 0 ? 0.5 : 0.25)
        }
        k += 1
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    return url
}

@Suite struct Beats {
    @Test(arguments: [(96.0, 0.4), (112, 0.05), (120, 1.13), (131.5, 0.7), (84, 0.3)])
    func areFound(_ bpm: Double, _ first: Double) async throws {
        let url = try drums(bpm: bpm, from: first, seconds: 50)
        defer { try? FileManager.default.removeItem(at: url) }
        let ear = try await BeatFinder(url)
        for said in [nil, bpm.rounded(), bpm * 2] as [Double?] {
            let fit = ear.fit(said: said)
            #expect(abs(fit.bpm - bpm) < 0.06, "\(bpm) heard as \(fit.bpm)")
            // On a bar, to a hundredth of a second or so.
            let bar = 240 / bpm, off = ((fit.start - first) / bar).rounded() * bar - (fit.start - first)
            #expect(abs(off) < 0.016, "\(bpm): off by \(off)")
            #expect(fit.start < first + 0.1)
        }
        // A place the user chose: the nearest bar.
        let there = ear.fit(said: bpm, near: 20)
        #expect(abs(there.start - 20) <= 120 / bpm + 0.03)
        #expect(ear.peaks.count == 160 && ear.gain <= 1)
    }

    @Test func aQuietWayInIsLeftOut() async throws {
        let url = try drums(bpm: 120, from: 0, seconds: 50, quietUntil: 11.9)
        defer { try? FileManager.default.removeItem(at: url) }
        let fit = try await BeatFinder(url).fit(said: 120)
        #expect(abs(fit.start - 12) < 0.05, "\(fit.start)")
    }

    @Test func filesThatAreNoSongs() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("no-\(UUID().uuidString).mp3")
        try Data("not a song".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: SongError.self) { _ = try await BeatFinder(url) }
    }

    @Test func halfAndDoubleTime() {
        #expect(BeatFinder.fold(60) == 120); #expect(BeatFinder.fold(214) == 107); #expect(BeatFinder.fold(112) == 112); #expect(BeatFinder.fold(0) == 0); #expect(BeatFinder.fold(.nan) == 0)
    }
}

@Suite struct Songs {
    private func plan(_ song: Song?) -> FilmPlan {
        var p = FilmPlan(name: "Halflight", line: "halflight.app", opening: ["Catch the", "last light."], post: "It is out.", takes: (1...3).map { n in
            Take(id: n, file: "", length: 7, name: "Shot \(n)", title: ["Pick any", "evening."], steps: [Step(kind: .click, box: Box(x: 200.0 + Double(n) * 170, y: 370, w: 90, h: 60), at: 2.3, done: 3)], changes: [Change(at: 2.5, box: Box(x: 300, y: 200, w: 400, h: 300), amount: 0.2)])
        }, width: 1200, height: 750, corner: 12)
        p.song = song
        return p
    }
    private let song = Song(title: "Carefree", artist: SongList.artist, file: "a.mp3", link: "https://incompetech.com/a.mp3", licence: SongList.licence, licenceLink: SongList.licenceLink, bpm: 96, start: 2, length: 205)

    @Test(arguments: [84.0, 96, 112, 131.5, 150]) func theFilmIsCutOnTheSong(_ bpm: Double) {
        var s = song; s.bpm = bpm
        let film = Director.cut(plan(s))
        func off(_ t: Double, _ unit: Double) -> Double { abs((t / unit).rounded() * unit - t) }
        for shot in film.shots.dropFirst() { #expect(off(shot.at, s.beat) < 0.001, "\(bpm): \(shot.name) at \(shot.at)") }
        #expect(off(film.time, s.beat) < 0.01)
        // The pointer is down at the press: on a beat, or half-way between two.
        let first = film.cuts.first { $0.take == 1 && abs($0.from + $0.span - 2.3) < 0.001 }!
        #expect(off(first.at + first.length, s.beat / 2) < 0.001)
        // Words stay long enough to be read, at any speed.
        #expect(film.marks[0].end - film.marks[0].at > 1.6 && film.marks[0].end - film.marks[0].at < 2.8)
    }

    @Test func withoutMusicNothingChanges() {
        let film = Director.cut(plan(nil))
        #expect(plan(nil).beat == Film.beat && abs((film.time / Film.beat).rounded() * Film.beat - film.time) < 0.01)
    }

    @Test func theUserDecidesOnTheCredit() throws {
        var p = plan(song)
        #expect(p.posted == "It is out.\n\nMusic: “Carefree” by Kevin MacLeod (incompetech.com), CC BY 4.0, https://creativecommons.org/licenses/by/4.0/")
        p.credit = false; #expect(p.posted == "It is out.")
        p.credit = nil; p.song = Song(title: "Mine", artist: "Me", file: "b.m4a", length: 60); #expect(p.posted == "It is out.")
        p.credit = true; #expect(p.posted == "It is out.\n\nMusic: “Mine” by Me")
        p.song = nil; #expect(p.posted == "It is out." && !p.credited)
        // Films from before there was music still open.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan(song))) as! [String: Any]
        old["song"] = nil; old["credit"] = nil
        #expect(try JSONDecoder().decode(FilmPlan.self, from: JSONSerialization.data(withJSONObject: old)).song == nil)
    }

    private static func row(_ title: String, _ feel: String, _ genre: String = "7", bpm: String = "120", url: String? = nil, license: String = "https://creativecommons.org/licenses/by/4.0/") -> [String: Any] {
        ["title": title, "url": url ?? "https://incompetech.com/music/royalty-free/mp3-royaltyfree/\(title.replacingOccurrences(of: " ", with: "%20")).mp3", "length": "00:03:25", "bpm": bpm, "feel": feel, "instruments": "Synths, Drum Kit", "genre": genre, "description": "Nice.", "uploaded": "2016-01-01", "license": license, "video": NSNull()]
    }

    @Test func theList() throws {
        let rows = [Self.row("Sunny Side", "Bright, Uplifting, Bouncy"), Self.row("Crypt", "Dark, Eerie", "10"), Self.row("Jingle Run", "Bright, Bouncy", "9"), Self.row("Soft Rain", "Calming, Relaxed", "5", bpm: "88"), Self.row("Big Gate", "Epic, Intense", "22"),
                    Self.row("Elsewhere", "Bright", url: "https://evil.example/a.mp3"), Self.row("Plain Http", "Bright", url: "http://incompetech.com/a.mp3"), Self.row("Not Free", "Bright", license: "https://example.com/pay"), Self.row("Not Music", "Bright", url: "https://incompetech.com/a.zip")]
        let list = try SongList(json: JSONSerialization.data(withJSONObject: rows))
        #expect(list.entries.map(\.title) == ["Sunny Side", "Crypt", "Jingle Run", "Soft Rain", "Big Gate"])
        #expect(list.entries[0].length == 205 && list.entries[0].genre == "Electronica")
        #expect(list.find(mood: .bright).first?.title == "Sunny Side")
        #expect(list.find(mood: .calm).map(\.title) == ["Soft Rain"])
        #expect(list.find(mood: .epic).map(\.title) == ["Big Gate"])
        #expect(!list.find(mood: .bright).contains { $0.title == "Crypt" })
        #expect(list.find("soft").map(\.title) == ["Soft Rain"] && list.find("eerie synths").map(\.title) == ["Crypt"] && list.find("zzz").isEmpty)
        #expect(list.named("“sunny side”")?.title == "Sunny Side" && list.named("sunny") == nil)
        #expect(throws: (any Error).self) { try SongList(json: Data("<html>".utf8)) }
    }

    @Test func aSongThatSuits() {
        #expect(SongList.Mood.suits("A calm journal to sleep better") == .calm)
        #expect(SongList.Mood.suits("Issue tracking for developers. Deploy code fast") == .driving)
        #expect(SongList.Mood.suits("Virtual whiteboard for sketching. Draw with friends") == .playful)
        #expect(SongList.Mood.suits("Invoices in one place") == .bright)
    }

    @Test func aShortSongBeginsAgainOnTheBar() {
        let s = Song(title: "Short", file: "", bpm: 120, start: 1, length: 14.4), end = BeatFinder.turn(s)
        #expect(end == 13 && (end - s.start).truncatingRemainder(dividingBy: 2) == 0)
    }
}
