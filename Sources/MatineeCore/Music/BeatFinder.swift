import Accelerate
import AVFoundation
import Foundation

public struct SongError: LocalizedError { public var errorDescription: String?; public init(_ s: String) { errorDescription = s } }

/// What is heard in a song: how loud it is everywhere, and where something new begins to sound. The beat is found in that.
public final class BeatFinder: Sendable {
    static let rate = 22050.0, window = 1024, hop = 256
    static var frames: Double { rate / Double(hop) }
    /// A new sound is seen a little before the middle of the window it is in. Measured with clicks at known places.
    static let late = 0.0

    public let length: Double
    /// The shape of the song, loud and quiet, 0…1.
    public let peaks: [Float]
    /// How loud its louder part is.
    public let loud: Double
    private let new: [Float], low: [Float], level: [Float]

    /// Reads the whole song. Takes a moment: not for the main thread.
    public init(_ url: URL) async throws {
        let (heard, time) = try await withTaskExecutorPreference(SlowLane.shared) { try await Self.hear(url) }
        // Of a song that is not all there yet, only what was heard counts.
        length = min(time, Double(heard.level.count) / Self.frames); new = heard.new; low = heard.low; level = heard.level
        let count = 160, all = heard.top
        var p = (0..<count).map { i -> Float in let a = i * all.count / count, b = max(a + 1, (i + 1) * all.count / count); return all[a..<min(b, all.count)].max() ?? 0 }
        let top = max(0.001, p.max() ?? 1)
        for i in p.indices { p[i] = min(1, p[i] / top) }
        peaks = p
        loud = Double(Self.part(heard.level, 0.8))
    }

    private static func hear(_ url: URL) async throws -> (Ear, Double) {
        let file = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let track: AVAssetTrack, time: Double
        do {
            guard let t = try await file.loadTracks(withMediaType: .audio).first else { throw SongError("There is no music in this file.") }
            track = t; time = try await file.load(.duration).seconds
            if try await file.load(.hasProtectedContent) { throw SongError("This song is locked by its shop. Matinee cannot use it.") }
        } catch let e as SongError { throw e } catch { throw SongError("This file cannot be played.") }
        guard time.isFinite, time > 4 else { throw SongError("This song is too short.") }
        let reader = try AVAssetReader(asset: file)
        // An hour of sound is enough to hear for one film.
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: min(time, 3600), preferredTimescale: 600))
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw SongError("This file cannot be played.") }

        var heard = Ear(), first = true
        while let buffer = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            if first { first = false; heard.skip(buffer.presentationTimeStamp.seconds) }
            let size = CMBlockBufferGetDataLength(block)
            var samples = [Float](repeating: 0, count: size / 4)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: samples.count * 4, destination: &samples)
            heard.hear(samples)
        }
        if reader.status == .failed { throw SongError("This file cannot be played.") }
        guard heard.level.count > 200 else { throw SongError("This song is too short.") }
        return (heard, time)
    }

    /// How loud it is played so that every song sounds about as loud. Never louder than it is.
    public var gain: Double { clamp(0.14 / max(0.0001, loud), 0.25, 1) }

    /// The value below which this share of all values lies.
    private static func part(_ v: [Float], _ share: Double) -> Float { let s = v.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * share))] }

    /// Half and double time are the same song. A film is cut on the one between 78 and 156.
    public static func fold(_ bpm: Double) -> Double {
        guard bpm.isFinite, bpm > 0 else { return 0 }
        var b = bpm
        while b < 78 { b *= 2 }
        while b >= 156 { b /= 2 }
        return b
    }

    /// Finds the beat, and a good place for a film to begin: `near` this moment, or where the song gets going.
    /// `said`: the beats a minute it is said to have.
    public func fit(said: Double? = nil, near: Double? = nil) -> (bpm: Double, start: Double) {
        let from = clamp(near ?? begins(), 0, max(0, length - 5)), rate = Self.frames
        let a = max(0, Int((from - 1) * rate)), b = min(new.count, a + Int(46 * rate))
        guard b - a > Int(4 * rate) else { return (112, from) }
        let sound = clean(Array(new[a..<b])), deep = clean(Array(low[a..<b]))
        let all = zip(sound, deep).map { $0 + 1.2 * $1 }

        // How fast?
        let heard = tempo(all)
        var best = refine(all, around: heard)
        if let said, said > 0 {
            let told = refine(all, around: Self.fold(said))
            // What the song is said to have counts, unless the ear hears something much clearer.
            if told.score > best.score * 0.72 { best = told }
        }
        let beat = 60 / best.bpm * rate, count = max(1, Int((Double(all.count) - best.phase - 2) / beat))
        // Which of the four is the first of the bar? Deep sounds and new chords fall on it.
        var bars = [Double](repeating: 0, count: 4)
        for i in 0..<count { let x = best.phase + Double(i) * beat; bars[i % 4] += at(deep, x) * 1.5 + at(sound, x) }
        let one = bars.indices.max { bars[$0] < bars[$1] } ?? 0
        // On the bar at that moment or right after it. Next to a place the user chose: the nearest.
        let bar = beat * 4, zero = best.phase + Double(one) * beat, want = from * rate - Double(a)
        let n = near == nil ? ((want - 0.12 * rate - zero) / bar).rounded(.up) : ((want - zero) / bar).rounded()
        var x = zero + n * bar
        while x + Double(a) < -0.02 * rate { x += bar }
        return (best.bpm, clamp((x + Double(a)) / rate + Self.late, 0, max(0, length - 4)))
    }

    /// The end of the last whole bar, where the song can begin again.
    public static func turn(_ song: Song) -> Double {
        let bar = song.beat * 4, room = song.length - 0.25 - song.start
        return song.start + max(1, (room / bar).rounded(.down)) * bar
    }

    /// Where the song has got going: past a quiet way in, if it has one.
    private func begins() -> Double {
        let rate = Self.frames, wide = Int(rate * 0.8)
        guard level.count > wide * 6 else { return 0 }
        var sum: [Double] = [0]
        sum.reserveCapacity(level.count + 1)
        for v in level { sum.append(sum[sum.count - 1] + Double(v)) }
        func mean(_ i: Int, _ n: Int) -> Double { let b = min(level.count, i + n); return b > i ? (sum[b] - sum[i]) / Double(b - i) : 0 }
        // Over two seconds each, so that the gaps between drums do not count as quiet.
        let usual = Double(Self.part(stride(from: 0, to: level.count, by: wide).map { Float(mean($0, wide * 5 / 2)) }, 0.6)), first = level.firstIndex { Double($0) > usual * 0.06 } ?? 0
        // From the first sound on, when it is there at once. Otherwise where it stays loud.
        if mean(first, wide * 4) > usual * 0.55 { return Double(first) / rate }
        let last = max(first, Int(min(length * 0.5, max(0, length - 34)) * rate))
        var i = first
        while i < min(last, level.count - wide * 5) {
            if mean(i, wide) > usual * 0.7, mean(i, wide * 5) > usual * 0.7 { return Double(i) / rate }
            i += max(1, Int(rate * 0.05))
        }
        return Double(first) / rate
    }

    /// Only what stands out from its surroundings, about 1 at its strongest.
    private func clean(_ v: [Float]) -> [Double] {
        let r = Int(Self.frames * 0.3)
        var sum: [Double] = [0]
        sum.reserveCapacity(v.count + 1)
        for x in v { sum.append(sum[sum.count - 1] + Double(x)) }
        var out = v.indices.map { i -> Double in let a = max(0, i - r), b = min(v.count, i + r + 1); return max(0, Double(v[i]) - (sum[b] - sum[a]) / Double(b - a)) }
        let top = out.sorted()[min(out.count - 1, Int(Double(out.count) * 0.985))]
        if top > 0 { for i in out.indices { out[i] = min(1.5, out[i] / top) } }
        return out
    }

    private func at(_ v: [Double], _ x: Double) -> Double {
        let i = Int(x.rounded(.down)), f = x - Double(i)
        guard i >= 0, i + 1 < v.count else { return 0 }
        return v[i] * (1 - f) + v[i + 1] * f
    }

    /// The speed at which the song is most like itself a beat, two and four beats later.
    private func tempo(_ v: [Double]) -> Double {
        var best = 112.0, top = -1.0
        for bpm in stride(from: 78.0, to: 156, by: 0.5) {
            let lag = 60 / bpm * Self.frames
            var s = 0.0
            for (k, w) in [(1.0, 1.0), (2, 0.8), (4, 0.6)] {
                let l = lag * k
                guard Double(v.count) > l + 10 else { continue }
                var sum = 0.0
                for i in 0..<(v.count - Int(l) - 1) where v[i] > 0.15 { sum += v[i] * max(at(v, Double(i) + l - 0.7), at(v, Double(i) + l), at(v, Double(i) + l + 0.7)) }
                s += w * sum / Double(v.count - Int(l))
            }
            let far = log2(bpm / 114)
            s *= exp(-far * far / 0.9)
            if s > top { top = s; best = bpm }
        }
        return best
    }

    /// The exact speed, and where the beats lie.
    private func refine(_ v: [Double], around bpm: Double) -> (bpm: Double, phase: Double, score: Double) {
        func score(_ bpm: Double, _ phase: Double) -> Double {
            let beat = 60 / bpm * Self.frames
            var x = phase, s = 0.0, n = 0.0
            while x < Double(v.count - 2) { s += at(v, x) + 0.5 * (at(v, x - 1) + at(v, x + 1)); x += beat; n += 1 }
            return n > 0 ? s / n : 0
        }
        var best = (bpm: bpm, phase: 0.0, score: -1.0)
        for b in stride(from: bpm * 0.985, through: bpm * 1.015, by: 0.1) {
            let beat = 60 / b * Self.frames
            for p in stride(from: 0, to: beat, by: 1) { let s = score(b, p); if s > best.score { best = (b, p, s) } }
        }
        let rough = best
        for b in stride(from: rough.bpm - 0.1, through: rough.bpm + 0.1, by: 0.01) { for p in stride(from: rough.phase - 1.5, through: rough.phase + 1.5, by: 0.25) where p >= 0 { let s = score(b, p); if s > best.score { best = (b, p, s) } } }
        return best
    }
}

/// Listens to samples as they come in.
private struct Ear {
    private(set) var new: [Float] = [], low: [Float] = [], level: [Float] = [], top: [Float] = []
    private var pending: [Float], before = [Float](repeating: 0, count: BeatFinder.window / 2)
    private let shape = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: BeatFinder.window, isHalfWindow: false)
    private let fft = vDSP.FFT(log2n: 10, radix: .radix2, ofType: DSPSplitComplex.self)!

    /// Half a window of silence first, so that frame n is centred on n hops.
    init() { pending = [Float](repeating: 0, count: BeatFinder.window / 2) }

    mutating func skip(_ seconds: Double) { if seconds.isFinite, seconds > 0, seconds < 5 { pending += [Float](repeating: 0, count: Int(seconds * BeatFinder.rate)) } }

    mutating func hear(_ samples: [Float]) {
        pending += samples
        let n = BeatFinder.window, half = n / 2, hop = BeatFinder.hop
        var from = 0
        var re = [Float](repeating: 0, count: half), im = re, size = re
        while pending.count - from >= n {
            let piece = Array(pending[from..<from + n]), windowed = vDSP.multiply(piece, shape), middle = piece[(half - hop / 2)..<(half + hop / 2)]
            level.append(vDSP.rootMeanSquare(middle)); top.append(vDSP.maximumMagnitude(middle))
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                windowed.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half)) }
                fft.forward(input: split, output: &split)
                split.imagp[0] = 0
                vDSP.absolute(split, result: &size)
            } }
            // As the ear does: a change of a quiet sound counts as well.
            var sum: Float = 0, deep: Float = 0
            for k in 1..<half {
                let m = log1pf(size[k] * 4), up = max(0, m - before[k])
                before[k] = m; sum += up
                if k < 8 { deep += up }
            }
            new.append(sum); low.append(deep)
            from += hop
        }
        pending.removeFirst(from)
    }
}
