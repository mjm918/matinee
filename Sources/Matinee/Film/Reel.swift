import AVFoundation
import CoreGraphics
import MatineeCore
import Metal

/// A film with everything needed to draw any moment of it.
struct Scene {
    var film: Film
    var program: LookProgram
    var icon: CGImage?
    var iconID = ""
    var tint: CSSColor?

    func picture(at t: Double, page: MTLTexture?, shape: Double, rect: CGRect) -> Picture {
        let pose = film.pose(at: t), take = film.take(at: t)
        var p = Picture(pose: pose, page: page, program: program, rect: rect)
        p.before = t > 0.01 ? film.pose(at: t - 0.01) : nil
        if program.step > 0 { var h = film.pose(at: (t * program.step).rounded(.down) / program.step); if h.cut != pose.cut { h = pose }; p.hand = h }
        p.pageSize = take?.size ?? film.plan.page
        p.corner = take?.corner ?? film.plan.corner
        p.marks = film.marks
        p.drift = 1 + 0.011 * min(8, t - film.born(t))
        p.shape = shape
        p.icon = icon; p.iconID = iconID; p.tint = tint
        return p
    }
}

/// The takes in the order and at the pace of the film, as one video the Mac can play. Only the page is in it:
/// pointer, camera and words are drawn on top, live, so a change of look needs nothing new here.
@MainActor final class Reel {
    let composition = AVMutableComposition()
    /// How loud the music is at every moment. Nil: there is none.
    private(set) var mix: AVMutableAudioMix?
    /// A track does not keep its file open by itself, so both are held.
    private static var tracks: [URL: (file: AVURLAsset, track: AVAssetTrack)] = [:]
    static let clock: CMTimeScale = 60000

    static func forget(_ folder: URL) { tracks = tracks.filter { !$0.key.path.hasPrefix(folder.path) } }

    static func track(_ url: URL) async throws -> AVAssetTrack {
        if let known = tracks[url] { return known.track }
        let file = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let t = try await file.loadTracks(withMediaType: .video).first else { throw StageError("A take could not be opened.") }
        tracks[url] = (file, t)
        return t
    }

    init(_ film: Film, folder: URL) async throws {
        guard let line = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw StageError("The film could not be put together.") }
        var sources: [Int: (AVAssetTrack, CMTime)] = [:]
        for take in film.plan.takes where take.used {
            let t = try await Self.track(folder.appendingPathComponent(take.file))
            sources[take.id] = (t, try await t.load(.timeRange).duration)
        }
        var end: Int64 = 0
        for cut in film.cuts {
            guard let (track, length) = sources[cut.take] else { continue }
            let until = Int64(((cut.at + cut.length) * Double(Self.clock)).rounded())
            guard until > end else { continue }
            let span = CMTime(seconds: max(1.0 / 60, cut.span), preferredTimescale: Self.clock), from = CMTime(seconds: cut.from, preferredTimescale: Self.clock)
            let start = max(.zero, min(from, length - span)), at = CMTime(value: end, timescale: Self.clock)
            try line.insertTimeRange(CMTimeRange(start: start, duration: min(span, length)), of: track, at: at)
            line.scaleTimeRange(CMTimeRange(start: at, duration: min(span, length)), toDuration: CMTime(value: until - end, timescale: Self.clock))
            end = until
        }
        if let song = film.plan.song { try? await lay(song, under: film.time) }
    }

    /// The song from its place on, for as long as the film runs. A short one begins again on a bar. It fades with the last card.
    private func lay(_ song: Song, under time: Double) async throws {
        // Of a long film's song more than the first minute is needed. Offline it begins again on a bar.
        try? await MusicDesk.shared.reach(song, to: min(song.start + time + 0.5, song.length - 1))
        let file = AVURLAsset(url: MusicDesk.place(of: song), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await file.loadTracks(withMediaType: .audio).first else { return }
        Self.tracks[file.url] = (file, track)
        let length = try await track.load(.timeRange).duration.seconds
        guard length > 1, let line = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
        var at = 0.0, there = song
        there.length = min(song.length, length)
        while at < time - 0.01 {
            let from = min(song.start, max(0, length - 1)), again = min(BeatFinder.turn(there), length)
            let span = min(time - at, length - from >= time - at ? time - at : max(1, again - from))
            try line.insertTimeRange(CMTimeRange(start: CMTime(seconds: from, preferredTimescale: Self.clock), duration: CMTime(seconds: span, preferredTimescale: Self.clock)), of: track, at: CMTime(seconds: at, preferredTimescale: Self.clock))
            at += span
        }
        func range(_ a: Double, _ b: Double) -> CMTimeRange { CMTimeRange(start: CMTime(seconds: a, preferredTimescale: Self.clock), end: CMTime(seconds: b, preferredTimescale: Self.clock)) }
        let loud = AVMutableAudioMixInputParameters(track: line), gain = Float(song.gain), out = min(2.2, time * 0.2)
        loud.setVolumeRamp(fromStartVolume: 0, toEndVolume: gain, timeRange: range(0, 0.03))
        loud.setVolumeRamp(fromStartVolume: gain, toEndVolume: 0, timeRange: range(time - out, time - 0.05))
        let m = AVMutableAudioMix()
        m.inputParameters = [loud]
        mix = m
    }

    private lazy var generator: AVAssetImageGenerator = {
        let g = AVAssetImageGenerator(asset: composition)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30); g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        g.maximumSize = CGSize(width: 1600, height: 1600)
        return g
    }()

    /// The page at a moment.
    func page(at t: Double) async -> MTLTexture? {
        guard let image = try? await generator.image(at: CMTime(seconds: max(0, t), preferredTimescale: Self.clock)).image else { return nil }
        // The numbers are the screen's own; only their label says video.
        return PageTextures.texture(image.copy(colorSpace: CSSColor.space) ?? image)
    }

    /// One finished picture of the film.
    func still(_ scene: Scene, at t: Double, shape: Double = 0, width: Int, height: Int, renderer: FilmRenderer) async -> CGImage? {
        let page = await page(at: min(t, max(0, scene.film.time - 0.05)))
        return renderer.image(scene.picture(at: t, page: page, shape: shape, rect: CGRect(x: 0, y: 0, width: width, height: height)), width: width, height: height)
    }
}

/// Plays the reel and hands out the page for each picture of the screen.
@MainActor final class ReelPlayer {
    let player = AVPlayer()
    private var output: AVPlayerItemVideoOutput?
    private(set) var length = 0.0
    private(set) var playing = false
    private var wanted: Double?, seeking = false, held = 0.0
    private let textures = PageTextures()
    private(set) var page: MTLTexture?
    private var keep: [CVMetalTexture] = []

    init() {
        player.actionAtItemEnd = .pause; player.automaticallyWaitsToMinimizeStalling = false
        // Test copies make no noise on the user's Mac.
        player.isMuted = AppInfo.testHome != nil || CommandLine.arguments.contains("--lab")
    }
    var isMuted: Bool { get { player.isMuted } set { player.isMuted = newValue } }

    func load(_ reel: Reel, length: Double, at t: Double, play: Bool) {
        let item = AVPlayerItem(asset: reel.composition)
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
        item.add(out)
        item.audioMix = reel.mix
        output = out; self.length = length
        player.replaceCurrentItem(with: item)
        seek(t)
        playing = play
        if play { player.play() } else { player.pause() }
    }

    func unload() { player.replaceCurrentItem(with: nil); output = nil; page = nil; keep = []; playing = false; length = 0; held = 0 }

    func play() { if held >= length - 0.03 { seek(0) }; playing = true; player.play() }
    func pause() { playing = false; player.pause() }

    func seek(_ t: Double) {
        held = clamp(t, 0, length)
        wanted = held
        chase()
    }

    private func chase() {
        guard !seeking, let t = wanted else { return }
        seeking = true; wanted = nil
        player.seek(to: CMTime(seconds: t, preferredTimescale: Reel.clock), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.seeking = false; self?.chase() }
        }
    }

    /// Where the film is, for a picture that is shown at `host`. The page of that moment is in `page`.
    func time(at host: CFTimeInterval) -> Double {
        guard let output else { return held }
        let t = output.itemTime(forHostTime: host)
        if t.isValid, output.hasNewPixelBuffer(forItemTime: t), let b = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil), let (texture, k) = textures.texture(b) {
            page = texture
            keep.append(k)
            if keep.count > 4 { keep.removeFirst() }
        }
        if playing, !seeking, wanted == nil, t.isValid, t.seconds.isFinite {
            held = clamp(t.seconds, 0, length)
            if held >= length - 0.02 { held = length; playing = false; player.pause() }
        }
        return held
    }
}

/// Writes a film into a file.
enum Exporter {
    enum Quality: String, Codable, CaseIterable, Sendable { case full, ultra }

    static func size(_ shape: Shape, _ quality: Quality) -> CGSize {
        let k = quality == .ultra ? 2.0 : 1
        return switch shape { case .wide: CGSize(width: 1920 * k, height: 1080 * k); case .square: CGSize(width: 1080 * k, height: 1080 * k); case .tall: CGSize(width: 1080 * k, height: 1920 * k) }
    }

    /// Everything the writer needs, handed over to its own thread.
    private struct Job: @unchecked Sendable { var film: Film, look: Look, icon: CGImage?, tint: CSSColor?, asset: AVAsset, mix: AVAudioMix? }

    @MainActor static func write(_ scene: Scene, reel: Reel, shape: Shape, quality: Quality, to url: URL, progress: @escaping @MainActor @Sendable (Double) -> Void) async throws {
        let job = Job(film: scene.film, look: scene.program.look, icon: scene.icon, tint: scene.tint, asset: reel.composition.copy() as? AVAsset ?? reel.composition, mix: reel.mix?.copy() as? AVAudioMix)
        try await Task.detached(executorPreference: SlowLane.shared, priority: .userInitiated) { try await run(job, shape, quality, url, progress) }.value
    }

    /// The film's music on its way into the file.
    private final class Sound {
        let reader: AVAssetReader, out: AVAssetReaderAudioMixOutput, input: AVAssetWriterInput
        private var next: CMSampleBuffer?

        init?(_ job: Job, until end: Double) async throws {
            guard job.mix != nil, let tracks = try? await job.asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { return nil }
            reader = try AVAssetReader(asset: job.asset)
            reader.timeRange = CMTimeRange(start: .zero, end: CMTime(seconds: end, preferredTimescale: 48000))
            out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            out.audioMix = job.mix
            reader.add(out)
            input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
            input.expectsMediaDataInRealTime = false
            guard reader.startReading() else { throw reader.error ?? StageError("The music could not be read.") }
            next = out.copyNextSampleBuffer()
        }

        func feed(upTo t: Double) {
            while let s = next, s.presentationTimeStamp.seconds <= t, input.isReadyForMoreMediaData { input.append(s); next = out.copyNextSampleBuffer() }
        }

        func end(_ writer: AVAssetWriter) async throws {
            while next != nil { feed(upTo: .infinity); if next != nil { try await Task.sleep(for: .milliseconds(3)) }; if writer.status == .failed { throw writer.error ?? StageError("The film could not be written.") } }
            input.markAsFinished()
            if reader.status == .failed { throw reader.error ?? StageError("The music could not be read.") }
        }
    }

    private static func run(_ job: Job, _ shape: Shape, _ quality: Quality, _ url: URL, _ progress: @escaping @MainActor @Sendable (Double) -> Void) async throws {
        let size = size(shape, quality), program = try LookProgram(job.look), renderer = FilmRenderer(), sources = PageTextures(), targets = PageTextures(drawn: true)
        let scene = Scene(film: job.film, program: program, icon: job.icon, iconID: "export", tint: job.tint)
        guard let track = try await job.asset.loadTracks(withMediaType: .video).first else { throw StageError("The film has no pictures.") }
        let reader = try AVAssetReader(asset: job.asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? StageError("The takes could not be read.") }

        let part = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent)")
        try? FileManager.default.removeItem(at: part)
        let writer = try AVAssetWriter(outputURL: part, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(size.width * size.height * (quality == .ultra ? 3 : 4)), AVVideoMaxKeyFrameIntervalKey: 240, AVVideoAllowFrameReorderingKey: true, AVVideoExpectedSourceFrameRateKey: 60, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height), kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
        writer.shouldOptimizeForNetworkUse = true
        writer.add(input)
        let frames = Int((job.film.time * 60).rounded(.down)), sound = try await Sound(job, until: Double(frames) / 60)
        if let sound { writer.add(sound.input) }
        guard writer.startWriting() else { throw writer.error ?? StageError("The film could not be written.") }
        writer.startSession(atSourceTime: .zero)

        var page: MTLTexture?, keep: CVMetalTexture?, next = out.copyNextSampleBuffer(), held: CMSampleBuffer?
        do {
            for n in 0..<frames {
                try Task.checkCancellation()
                let t = Double(n) / 60
                while let s = next, s.presentationTimeStamp.seconds <= t + 0.004 {
                    if let b = s.imageBuffer, let (texture, k) = sources.texture(b) { page = texture; keep = k; held = s }
                    next = out.copyNextSampleBuffer()
                }
                // Sound and pictures are written side by side: the writer waits for the one that is behind.
                sound?.feed(upTo: t + 1)
                while !input.isReadyForMoreMediaData { sound?.feed(upTo: t + 1); try await Task.sleep(for: .milliseconds(3)); if writer.status == .failed { throw writer.error ?? StageError("The film could not be written.") } }
                guard let pool = adaptor.pixelBufferPool else { throw StageError("There is no room to draw the film.") }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer, let (target, hold) = targets.texture(buffer), let command = Gear.shared.queue.makeCommandBuffer() else { throw StageError("There is no room to draw the film.") }
                autoreleasepool { renderer.draw(scene.picture(at: t, page: page, shape: Double(shape.rawValue), rect: CGRect(origin: .zero, size: size)), into: target, with: command) }
                command.commit()
                await command.completed()
                withExtendedLifetime((keep, held, hold)) {}
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 60)) else { throw writer.error ?? StageError("The film could not be written.") }
                if n % 12 == 0 { let p = Double(n) / Double(max(1, frames)); await progress(p) }
            }
            input.markAsFinished()
            if let sound { try await sound.end(writer) }
        } catch { reader.cancelReading(); sound?.reader.cancelReading(); writer.cancelWriting(); try? FileManager.default.removeItem(at: part); throw error }
        await writer.finishWriting()
        if let error = writer.error { throw error }
        if reader.status == .failed { throw reader.error ?? StageError("The takes could not be read.") }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: part)
        await progress(1)
    }
}
