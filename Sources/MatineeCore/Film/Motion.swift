import CoreGraphics
import Foundation

/// A value that follows its target the way a weight on a spring does.
public struct Spring: Equatable, Sendable {
    public var value: Double
    public var target: Double
    public var speed = 0.0
    public var stiffness: Double
    /// 1 stops without a bounce. Lower bounces.
    public var damping: Double

    public init(_ value: Double, _ stiffness: Double = 70, _ damping: Double = 0.92) {
        self.value = value; self.target = value; self.stiffness = stiffness; self.damping = damping
    }

    public mutating func step(_ time: Double) {
        speed += ((target - value) * stiffness - speed * 2 * stiffness.squareRoot() * damping) * time
        value += speed * time
    }

    public mutating func snap(_ place: Double? = nil) {
        if let place { target = place }
        value = target
        speed = 0
    }
}

public func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
public func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double { max(a, min(b, v)) }

/// How an agent's pointer moves. The same as in Kea.
public enum Motion {
    /// Slow, fast, slow: the smoothest way from 0 to 1.
    public static func ease(_ t: Double) -> Double {
        let t = clamp(t, 0, 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    public static func smooth(_ a: Double, _ b: Double, _ v: Double) -> Double {
        let t = clamp((v - a) / (b - a), 0, 1)
        return t * t * (3 - 2 * t)
    }

    /// Seconds the pointer needs: longer for a far or a small target, as a hand does.
    public static func travel(from: CGPoint, to: CGPoint, target: Double) -> Double {
        let distance = hypot(to.x - from.x, to.y - from.y)
        guard distance > 0.5 else { return 0.12 }
        return (300 + 155 * log2(distance / max(target, 30) + 1)) / 1000
    }

    /// The pointer's way: a soft curve, not a ruler's line.
    public static func way(from: CGPoint, to: CGPoint, at e: Double) -> CGPoint {
        let side: Double = to.x < from.x ? 1 : -1
        let bend = CGPoint(x: (from.x + to.x) / 2 + (to.y - from.y) * 0.16 * side,
                           y: (from.y + to.y) / 2 - (to.x - from.x) * 0.16 * side - 20)
        let i = 1 - e
        return CGPoint(x: i * i * from.x + 2 * i * e * bend.x + e * e * to.x, y: i * i * from.y + 2 * i * e * bend.y + e * e * to.y)
    }

    /// Where on a drag's way the hand is, at even speed. `t` runs from 0 to 1.
    public static func along(_ path: [CGPoint], _ t: Double) -> CGPoint {
        guard path.count > 1 else { return path.first ?? .zero }
        let parts = zip(path, path.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var left = parts.reduce(0, +) * clamp(t, 0, 1)
        for (i, length) in parts.enumerated() {
            if left <= length || i == parts.count - 1 { let k = length > 0 ? min(1, left / length) : 1; return CGPoint(x: mix(path[i].x, path[i + 1].x, k), y: mix(path[i].y, path[i + 1].y, k)) }
            left -= length
        }
        return path[path.count - 1]
    }

    /// Where on a thing the pointer lands: a little right and below its middle, so its words stay readable.
    public static func landing(on box: Box) -> CGPoint {
        CGPoint(x: box.x + box.w * 0.5 + min(box.w * 0.22, 60), y: box.y + box.h * 0.62)
    }
}

/// A part of the page, in film points from its top left.
public struct Box: Codable, Equatable, Sendable {
    public var x: Double, y: Double, w: Double, h: Double
    public var radius: Double

    public init(x: Double, y: Double, w: Double, h: Double, radius: Double = 14) {
        self.x = x; self.y = y; self.w = w; self.h = h; self.radius = radius
    }

    public var midX: Double { x + w / 2 }
    public var midY: Double { y + h / 2 }
    public var area: Double { max(0, w) * max(0, h) }

    public func joined(_ o: Box) -> Box {
        let l = min(x, o.x), t = min(y, o.y)
        return Box(x: l, y: t, w: max(x + w, o.x + o.w) - l, h: max(y + h, o.y + o.h) - t, radius: radius)
    }

    /// The part of it that lies on a page of this size.
    public func inside(_ page: CGSize) -> Box {
        let l = clamp(x, 0, page.width), t = clamp(y, 0, page.height)
        return Box(x: l, y: t, w: max(0, clamp(x + w, 0, page.width) - l), h: max(0, clamp(y + h, 0, page.height) - t), radius: radius)
    }
}

/// The three shapes a film comes in.
public enum Shape: Int, Codable, CaseIterable, Sendable {
    case wide, square, tall

    public var ratio: Double { [16.0 / 9, 1, 9.0 / 16][rawValue] }
    /// The film's own frame, in film points. All three have about the same area.
    public var frame: CGSize { CGSize(width: 1200 * ratio.squareRoot(), height: 1200 / ratio.squareRoot()) }
    public var title: String { ["Wide", "Square", "Tall"][rawValue] }
    public var places: String { ["X, YouTube", "LinkedIn", "TikTok, Reels"][rawValue] }
}
