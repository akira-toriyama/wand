// The path of one cast stroke, and where each `[cast.overlay.trail].style`
// puts its marks along it. No drawing and no colors: the overlay resamples
// `CastTrail.points` with sill's `resampleAlongPolyline` (its module links
// AppKit, so Core cannot) and paints what the style types here return.
// Points are in the coordinates of the samples: CG global, Y down.

import CoreGraphics
import Foundation
import Gesture

/// The path of the stroke in progress.
///
/// It has two parts. Finished segments are straight and lie on an axis: a
/// segment is finished when the next one starts. The segment being drawn
/// follows the samples as they came.
public struct CastTrail: Sendable {
    /// Where the button went down.
    public private(set) var origin: CGPoint?
    /// The latest sample.
    public private(set) var cursor: CGPoint?
    /// The turns so far, each on the axis of the segment that it ends.
    public private(set) var corners: [CGPoint] = []

    /// The segment being drawn: its start (the last corner, or `origin`), then
    /// the samples since, up to `cursor`.
    private var segment: [CGPoint] = []
    /// Every sample of the stroke.
    private var samples: [CGPoint] = []

    /// The direction tracking of sill's `Gesture` recognizer, so that a corner
    /// lands where the recognizer splits the stroke. `anchor` is the point that
    /// the next move is measured from, and `anchorIndex` its place in `segment`.
    private var anchor: CGPoint?
    private var anchorIndex = 0
    private var direction: Direction?

    public init() {}

    /// The stroke has a length, so there is something to draw.
    public var isVisible: Bool { origin != cursor || !corners.isEmpty }

    /// Append one sample. A move of `minStrokePx` along an axis sets the
    /// direction, and a new direction makes the anchor a corner.
    public mutating func append(_ p: CGPoint, minStrokePx: CGFloat) {
        if origin == nil {
            origin = p
            anchor = p
        }
        cursor = p
        samples.append(p)
        guard let a = anchor else { return }

        let dx = p.x - a.x, dy = p.y - a.y
        guard max(abs(dx), abs(dy)) >= minStrokePx else {
            segment.append(p)
            return
        }
        let next: Direction = abs(dx) >= abs(dy) ? (dx >= 0 ? .right : .left)
                                                 : (dy >= 0 ? .down : .up)
        if let direction, direction != next {
            let corner = Self.snap(a, to: direction, from: segmentStart ?? a)
            corners.append(corner)
            // The samples after the anchor are the move into the new
            // direction. They start the new segment, so that the trail does
            // not jump from the corner to `p`.
            segment = [corner] + segment.dropFirst(anchorIndex + 1)
        }
        direction = next
        anchor = p
        segment.append(p)
        anchorIndex = segment.count - 1
    }

    /// Finish the last segment: a completed gesture shows straight segments only.
    public mutating func finish() {
        guard let direction, let cursor else { return }
        let end = Self.snap(cursor, to: direction, from: segmentStart ?? cursor)
        corners.append(end)
        segment = [end]
        self.cursor = end
    }

    /// The line to draw: `turns` with rounded corners, then `tail` as it is.
    /// With `straightened` false the line is every sample as it came.
    public func line(straightened: Bool) -> (turns: [CGPoint], tail: [CGPoint]) {
        guard let origin else { return ([], []) }
        return straightened
            ? ([origin] + corners, Array(segment.dropFirst()))
            : ([origin], Array(samples.dropFirst()))
    }

    /// The same line as one polyline, for the styles that put marks along it.
    public func points(straightened: Bool) -> [CGPoint] {
        let line = line(straightened: straightened)
        return line.turns + line.tail
    }

    private var segmentStart: CGPoint? { corners.last ?? origin }

    /// `p` moved onto the axis that runs through `start` in `direction`.
    private static func snap(_ p: CGPoint, to direction: Direction,
                             from start: CGPoint) -> CGPoint {
        switch direction {
        case .left, .right: return CGPoint(x: p.x, y: start.y)
        case .up, .down:    return CGPoint(x: start.x, y: p.y)
        }
    }
}

/// A place on the trail for a mark, and the unit vector of travel there.
public struct PathMark: Equatable, Sendable {
    public let point: CGPoint
    public let tangent: CGVector

    public init(point: CGPoint, tangent: CGVector) {
        self.point = point
        self.tangent = tangent
    }

    /// The point `distance` to the left of the direction of travel.
    func aside(_ distance: CGFloat) -> CGPoint {
        CGPoint(x: point.x + tangent.dy * distance, y: point.y - tangent.dx * distance)
    }

    /// The point `distance` further on in the direction of travel.
    func ahead(_ distance: CGFloat) -> CGPoint {
        CGPoint(x: point.x + tangent.dx * distance, y: point.y + tangent.dy * distance)
    }

    /// `width`, rounded, as that many points across the trail, `pitch` apart.
    func across(width: CGFloat, pitch: CGFloat) -> [CGPoint] {
        let count = max(1, Int(width.rounded()))
        return (0..<count).map { aside((CGFloat($0) - CGFloat(count - 1) / 2) * pitch) }
    }
}

/// `normal`, `dashed` and `dotted`: one stroked line.
public enum LineTrail {
    /// The radius at the corners. Next to a short segment it is half of that
    /// segment (sill's `roundedCornerPath`).
    public static func cornerRadius(lineWidth: CGFloat) -> CGFloat { lineWidth * 4 }

    /// The lengths of dash and gap; empty for a solid line.
    public static func dash(_ style: TrailStyle, width: CGFloat) -> [CGFloat] {
        switch style {
        case .dashed: return [width * 3, width * 2]
        case .dotted: return [width * 0.6, width * 2]
        case .normal, .pixel, .ascii, .rainbowRoad, .arrow, .paws: return []
        }
    }
}

/// `pixel` and `rainbow-road`: the cells of a fixed grid that the trail
/// covers. `width` counts cells across the trail.
public enum PixelTrail {
    static let cell: CGFloat = 5
    /// Finer than a cell, so that a diagonal leaves no gap.
    public static let spacing = cell * 0.5

    /// Each covered cell once, in the order in which the trail reaches it.
    public static func cells(along marks: [PathMark], width: CGFloat) -> [CGRect] {
        struct Cell: Hashable { let x, y: CGFloat }
        var seen = Set<Cell>()
        return marks.flatMap { $0.across(width: width, pitch: cell) }.compactMap { p in
            let at = Cell(x: (p.x / cell).rounded(.down), y: (p.y / cell).rounded(.down))
            guard seen.insert(at).inserted else { return nil }
            return CGRect(x: at.x * cell, y: at.y * cell, width: cell, height: cell)
        }
    }

    /// Which of `count` colors the cell at `index` of `cells` has on the
    /// rainbow road: four cells in a row share one.
    public static func color(ofCell index: Int, of count: Int) -> Int { index / 4 % count }
}

/// `ascii`: a band of characters. `width` counts characters across the trail.
public enum AsciiTrail {
    public static let fontSize: CGFloat = 14
    public static let spacing = fontSize * 0.9
    /// Solid, open and small characters, so that the band looks like text.
    public static let glyphs = ["*", "+", "x", "o", "#", ".", ":", "=", "~", "^"]
    /// How often a second every place takes another character.
    static let changesPerSecond = 8.0

    public struct Slot: Equatable, Sendable {
        public let rect: CGRect
        /// The index in `glyphs`.
        public let glyph: Int
    }

    /// `seed` is the stroke's: each stroke has its own mix of characters, and
    /// a redraw at the same `time` has the same one.
    public static func slots(along marks: [PathMark], width: CGFloat, glyphSize: CGSize,
                             seed: UInt64, at time: TimeInterval) -> [Slot] {
        let change = UInt64((time * changesPerSecond).rounded(.down))
        return marks.flatMap { $0.across(width: width, pitch: glyphSize.width) }
            .enumerated().map { index, p in
                let random = splitmix64(seed &+ UInt64(index) &+ (change &<< 16))
                return Slot(rect: CGRect(x: p.x - glyphSize.width / 2,
                                         y: p.y - glyphSize.height / 2,
                                         width: glyphSize.width, height: glyphSize.height),
                            glyph: Int(random % UInt64(glyphs.count)))
            }
    }

    private static func splitmix64(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// `arrow`: a chain of chevrons that point along the trail.
public struct ArrowTrail: Sendable {
    public let lineWidth: CGFloat
    public let spacing: CGFloat
    private let length: CGFloat, halfHeight: CGFloat

    public init(width: CGFloat) {
        lineWidth = max(1.5, width * 0.8)
        length = max(8, width * 4)
        halfHeight = max(5, width * 3)
        spacing = max(length * 1.4, width * 5)
    }

    /// The end of one arm, the tip, the end of the other arm.
    public func chevron(at mark: PathMark) -> [CGPoint] {
        let back = PathMark(point: mark.ahead(-length * 0.6), tangent: mark.tangent)
        return [back.aside(halfHeight), mark.ahead(length * 0.4), back.aside(-halfHeight)]
    }
}

/// `paws`: paw prints, left and right in turn. `width` scales the prints and
/// the distance between them; 3 is their natural size.
public struct PawTrail: Sendable {
    public let spacing: CGFloat
    /// The point size of the `pawprint.fill` symbol.
    public let pointSize: CGFloat
    /// How much larger the outline's print is on each side.
    public let outlinePad: CGFloat
    private let sideOffset: CGFloat

    public init(width: CGFloat) {
        let scale = max(0.5, width / 3)
        spacing = 36 * scale
        pointSize = 18 * scale
        outlinePad = max(1.5, scale * 1.2)
        sideOffset = 5 * scale
    }

    public struct Print: Equatable, Sendable {
        public let center: CGPoint
        /// The clockwise rotation in radians: the symbol's toes point up, and a
        /// print's toes point along the trail.
        public let angle: CGFloat
    }

    public func prints(along marks: [PathMark]) -> [Print] {
        marks.enumerated().map { index, mark in
            Print(center: mark.aside(index.isMultiple(of: 2) ? sideOffset : -sideOffset),
                  angle: atan2(mark.tangent.dx, -mark.tangent.dy))
        }
    }
}
