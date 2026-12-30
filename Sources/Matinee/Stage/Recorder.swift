import AppKit
import AVFoundation
import MatineeCore
import ScreenCaptureKit
import WebKit

/// The camera. It always shows what is on the stage, and keeps it in a file while it rolls.
final class Recorder: @unchecked Sendable {
    static func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    private let queue = DispatchQueue(label: "app.matinee.camera", qos: .userInteractive)
    private let lock = NSLock()
    /// The newest picture.
    private var newest: CVPixelBuffer?
    private var count = 0
    private var changed: [Change] = []
    private var broken: String?
    let page: CGSize

    // The take that is being filmed.
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var began = 0.0
    private var last = CMTime.invalid

    init(page: CGSize) { self.page = page }

    var latest: (buffer: CVPixelBuffer, count: Int)? { lock.withLock { newest.map { ($0, count) } } }
    var frames: Int { lock.withLock { count } }
    var problem: String? { lock.withLock { broken } }
    /// What changed on the page since a moment, in host time.
    func changes(since: Double) -> [Change] { lock.withLock { changed.filter { $0.at >= since } } }

    // MARK: The screen

    /// True while nobody could see the screen: it sleeps or is locked. macOS takes no pictures of windows then.
    static var screenIsOff: Bool {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return true }
        return (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private var photos: Task<Void, Never>?
    private var pool: CVPixelBufferPool?
    private lazy var painter = CIContext(mtlDevice: Gear.shared.device, options: [.cacheIntermediates: false])
    private var how: (filter: SCContentFilter, part: CGRect?, pixels: CGSize)?

    /// Starts the camera for an app's window. It is photographed again and again instead of streamed: a window that is streamed gets
    /// macOS's "Window sharing" badge over its red, yellow and green buttons, and that would be on the film. A few photos are on their way
    /// at the same time, so that there are 60 a second. Nothing but this window can ever be on them.
    @MainActor func start(_ capture: (filter: SCContentFilter, part: CGRect?, pixels: CGSize)) async throws {
        how = capture
        if Self.screenIsOff { throw StageError("The screen is off or locked. An app can only be filmed while its window can be seen.") }
        let c = SCStreamConfiguration()
        c.width = Int(capture.pixels.width) / 2 * 2; c.height = Int(capture.pixels.height) / 2 * 2
        if let part = capture.part { c.sourceRect = part }
        c.showsCursor = false
        c.captureResolution = .best
        c.pixelFormat = kCVPixelFormatType_32BGRA
        c.colorSpaceName = CGColorSpace.sRGB
        c.ignoreShadowsSingleWindow = true
        c.scalesToFit = true
        if #available(macOS 14.2, *) { c.includeChildWindows = true }
        let what = Window(filter: capture.filter, how: c), from = frames
        lock.withLock { flying = 0; missed = 0; shown = sent }
        photos = Task.detached(priority: .userInitiated) { [weak self] in
            var next = Self.now()
            while !Task.isCancelled {
                guard let self else { return }
                let (busy, rolls) = self.lock.withLock { (self.flying, self.writer != nil) }
                if busy < 4 { self.photograph(what) }
                // Every picture counts while a take is running. Between takes fewer are enough.
                next = max(next + (rolls ? 1.0 / 60 : 1.0 / 24), Self.now() - 0.02)
                try? await Task.sleep(for: .seconds(max(0.001, next - Self.now())))
            }
        }
        for _ in 0..<150 where frames == from && !Self.screenIsOff && problem == nil { try await Task.sleep(for: .milliseconds(20)) }
        if frames == from, !Self.screenIsOff { throw StageError(problem ?? "The camera sees nothing. The window may be hidden.") }
    }

    private struct Window: @unchecked Sendable { var filter: SCContentFilter, how: SCStreamConfiguration }
    private struct Photo: @unchecked Sendable { var buffer: CVPixelBuffer }
    /// Photos on their way, the number of the last one asked for and of the last one that came, and how many went wrong in a row.
    private var flying = 0, sent = 0, shown = 0, missed = 0

    private func photograph(_ what: Window) {
        let asked = Self.now(), mine = lock.withLock { flying += 1; sent += 1; return sent }
        SCScreenshotManager.captureSampleBuffer(contentFilter: what.filter, configuration: what.how) { [weak self] sample, error in
            guard let self else { return }
            let photo = sample?.imageBuffer.map(Photo.init)
            // The moment the picture is from, when macOS says so.
            let said = sample?.presentationTimeStamp.seconds ?? .nan, time = said > asked - 0.1 && said < Self.now() + 0.01 ? said : asked + 0.004
            queue.async { self.came(photo, number: mine, at: time, wrong: error?.localizedDescription) }
        }
    }

    private func came(_ photo: Photo?, number: Int, at time: Double, wrong: String?) {
        let use: Bool = lock.withLock {
            flying -= 1
            if photo == nil { missed += 1; if missed > 20, broken == nil { broken = "The camera stopped: \(wrong ?? "macOS gives no pictures of this window.")" } } else { missed = 0 }
            // One that comes after a later one is dropped.
            guard photo != nil, number > shown else { return false }
            shown = number
            return true
        }
        if use, let photo { got(photo.buffer, at: time) }
    }

    /// The camera can stop, when the window was gone for a moment. It begins again before the next shot.
    @MainActor func mend() async throws {
        guard problem != nil, let how else { return }
        photos?.cancel(); photos = nil
        lock.withLock { broken = nil }
        try await start(how)
    }

    /// Starts the camera for a website: the page itself is asked for its picture, again and again. macOS hands out pictures of a window
    /// nobody sees only about 13 times a second; the page gives all 60, with the screen on or off.
    @MainActor func start(_ web: WKWebView, pixels: CGSize) async throws {
        photos = Task { @MainActor [weak self, weak web] in
            let c = WKSnapshotConfiguration()
            c.afterScreenUpdates = false
            c.snapshotWidth = NSNumber(value: Double(pixels.width / (web?.window?.backingScaleFactor ?? 2)))
            while !Task.isCancelled {
                guard let self, let web else { return }
                let begun = Self.now()
                if let image = try? await web.takeSnapshot(configuration: c), let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { await self.take(picture, pixels: pixels, at: begun) }
                // Every picture counts while a take is running. Between takes fewer are enough, and very few when nobody can watch.
                let left = (self.lock.withLock { self.writer != nil } ? 1.0 / 60 : Self.screenIsOff ? 1.0 / 10 : 1.0 / 30) - (Self.now() - begun)
                if left > 0.001 { try? await Task.sleep(for: .seconds(left)) } else { await Task.yield() }
            }
        }
        for _ in 0..<150 where frames == 0 { try await Task.sleep(for: .milliseconds(20)) }
        if frames == 0 { throw StageError("The page gives no picture.") }
    }

    private struct Shot: @unchecked Sendable { var image: CGImage }

    private func take(_ image: CGImage, pixels: CGSize, at time: Double) async {
        let shot = Shot(image: image)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                defer { done.resume() }
                let w = Int(pixels.width) / 2 * 2, h = Int(pixels.height) / 2 * 2
                if pool == nil { CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &pool) }
                var made: CVPixelBuffer?
                guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let made else { return }
                // From the screen's own colours to plain ones, on the graphics chip.
                let from = CIImage(cgImage: shot.image), k = CGFloat(w) / max(1, from.extent.width)
                painter.render(k == 1 ? from : from.transformed(by: CGAffineTransform(scaleX: k, y: k)), to: made, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: CSSColor.space)
                got(made, at: time)
            }
        }
    }

    func stop() async {
        photos?.cancel(); photos = nil
    }

    private func got(_ buffer: CVPixelBuffer, at time: Double) {
        let change = compare(buffer, at: time)
        lock.withLock {
            newest = buffer; count += 1
            if let change { changed.append(change); if changed.count > 6000 { changed.removeFirst(3000) } }
        }
        append(buffer, at: time)
    }

    // MARK: What changed

    private static let across = 60, down = 38, dots = 5
    private var cells: [UInt32] = []

    /// Looks at a few thousand points of the picture and says where it differs from the one before.
    private func compare(_ buffer: CVPixelBuffer, at time: Double) -> Change? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer), n = Self.dots
        let nx = Self.across * n, ny = Self.down * n
        var now = [UInt32](repeating: 0, count: nx * ny)
        for y in 0..<ny {
            let line = base.advanced(by: (y * 2 + 1) * h / (ny * 2) * row)
            for x in 0..<nx { now[y * nx + x] = line.load(fromByteOffset: (x * 2 + 1) * w / (nx * 2) * 4, as: UInt32.self) }
        }
        defer { cells = now }
        guard cells.count == now.count else { return nil }
        var l = Self.across, t = Self.down, r = -1, b = -1, hits = 0
        for cy in 0..<Self.down {
            for cx in 0..<Self.across {
                var differs = false
                search: for y in 0..<n { for x in 0..<n { let i = (cy * n + y) * nx + cx * n + x; if now[i] != cells[i], Self.far(now[i], cells[i]) { differs = true; break search } } }
                if differs { hits += 1; l = min(l, cx); r = max(r, cx); t = min(t, cy); b = max(b, cy) }
            }
        }
        guard hits > 0 else { return nil }
        let u = page.width / Double(Self.across), v = page.height / Double(Self.down)
        return Change(at: time, box: Box(x: Double(l) * u, y: Double(t) * v, w: Double(r - l + 1) * u, h: Double(b - t + 1) * v), amount: Double(hits) / Double(Self.across * Self.down))
    }

    private static func far(_ a: UInt32, _ b: UInt32) -> Bool {
        abs(Int(a & 255) - Int(b & 255)) + abs(Int(a >> 8 & 255) - Int(b >> 8 & 255)) + abs(Int(a >> 16 & 255) - Int(b >> 16 & 255)) > 24
    }

    /// Smaller than this is a blinking caret, not something that happened.
    static let least = 4.0 / Double(across * down)

    /// Waits until the page stands still, but not for ever: some pages never do.
    func settle(quiet: Double = 0.32, atMost: Double = 3, from: Double? = nil) async {
        let start = from ?? Self.now()
        while true {
            try? await Task.sleep(for: .milliseconds(20))
            let now = Self.now(), last = lock.withLock { changed.last { $0.amount > Self.least }?.at ?? 0 }
            if now - start > atMost || (now - start > 0.12 && now - max(last, start) > quiet) { return }
        }
    }

    // MARK: Rolling

    /// Starts a take. Says when it began, in host time.
    func roll(to url: URL) throws -> Double {
        try? FileManager.default.removeItem(at: url)
        guard let buffer = latest?.buffer else { throw StageError("The camera sees nothing yet.") }
        let w = AVAssetWriter.self, writer = try w.init(outputURL: url, fileType: .mov)
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: width * height * 18, AVVideoMaxKeyFrameIntervalKey: 15, AVVideoAllowFrameReorderingKey: false, AVVideoExpectedSourceFrameRateKey: 60],
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? StageError("The take could not be written.") }
        writer.startSession(atSourceTime: .zero)
        let start = Self.now()
        queue.sync {
            self.writer = writer; self.input = input; self.adaptor = adaptor; self.began = start; self.last = .invalid
            self.append(buffer, at: start)
        }
        return start
    }

    private func append(_ buffer: CVPixelBuffer, at time: Double) {
        guard let input, let adaptor, input.isReadyForMoreMediaData else { return }
        let t = CMTime(seconds: max(0, time - began), preferredTimescale: 60000)
        if last.isValid, t <= last { return }
        // Pictures are taken as they are: the numbers of the screen's own colours, called video colours all the way through.
        CVBufferRemoveAllAttachments(buffer)
        if adaptor.append(buffer, withPresentationTime: t) { last = t }
    }

    /// Ends the take. Says how long it is.
    func cut(keep: Bool) async throws -> Double {
        let end = Self.now(), held = latest?.buffer
        let taken: (AVAssetWriter, AVAssetWriterInput)? = queue.sync {
            if let held { append(held, at: end) }
            defer { writer = nil; input = nil; adaptor = nil }
            return writer.flatMap { w in input.map { (w, $0) } }
        }
        guard let (writer, input) = taken else { return 0 }
        input.markAsFinished()
        if !keep { writer.cancelWriting(); return 0 }
        writer.endSession(atSourceTime: CMTime(seconds: end - began, preferredTimescale: 60000))
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return end - began
    }

    /// How round the corners of an app's window are, in pixels: the picture is see-through there.
    func cornerPixels() -> Double? {
        guard let buffer = latest?.buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), row = CVPixelBufferGetBytesPerRow(buffer), line = base.advanced(by: row * 2)
        guard line.load(fromByteOffset: 3, as: UInt8.self) < 128 else { return nil }
        for x in 0..<min(200, w / 3) where line.load(fromByteOffset: x * 4 + 3, as: UInt8.self) > 128 {
            // Two lines down from the top a round corner of radius r starts at r − √(r² − (r − 2)²).
            var r = Double(x)
            for _ in 0..<12 { r = Double(x) + (max(0, r * r - (r - 2) * (r - 2))).squareRoot() }
            return min(120, r)
        }
        return nil
    }
}
