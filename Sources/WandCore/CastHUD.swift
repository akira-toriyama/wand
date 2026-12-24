// What stands around the cursor during a cast: the assist cards, the badge
// and the no-match banner. Their places, the columns of a card and their
// animations, in CG global coordinates (Y down). The overlay measures the text,
// picks the colors and draws.

import CoreGraphics
import Foundation
import Gesture
import Motion
import Palette

/// What the overlay shows next to the cursor: the rules still reachable from
/// the shape drawn so far. The shape itself is the trail, so each row has only
/// the directions that are left.
public struct CastHint: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        /// Empty on a rule that fires on release.
        public let suffix: [Direction]
        public let name: String
        /// `[[cast.cursor.rule]].icon`, in the syntax of
        /// `[[tome.cursor.item]].icon`. Empty for a rule without one.
        public let icon: String
        public init(suffix: [Direction], name: String, icon: String = "") {
            self.suffix = suffix
            self.name = name
            self.icon = icon
        }

        /// The direction to draw next, as an arrow. Empty on a row that fires.
        public var nextArrow: String { suffix.first?.arrow ?? "" }
        /// The directions after it.
        public var laterArrows: String { suffix.dropFirst().map(\.arrow).joined() }
    }
    public let rows: [Row]
    public init(rows: [Row]) { self.rows = rows }

    /// The shape matches a rule as it is, so releasing the button fires it.
    public var fires: Bool { rows.contains { $0.suffix.isEmpty } }
}

/// The display of `displays` that `point` is on, or the nearest one: the last
/// sample of a stroke can lie just past the edge.
public func display(at point: CGPoint, of displays: [CGRect]) -> CGRect? {
    func distance(_ r: CGRect) -> CGFloat {
        hypot(max(r.minX - point.x, 0, point.x - r.maxX),
              max(r.minY - point.y, 0, point.y - r.maxY))
    }
    return displays.first { $0.contains(point) }
        ?? displays.min { distance($0) < distance($1) }
}

// MARK: - Assist cards

/// Which card: the rules one direction leads to, or the rules that fire on
/// release.
public enum CardKind: Hashable, Sendable {
    case direction(Direction)
    case fires
}

public enum AssistCards {
    /// Between a card's edge and its text.
    public static let padding = CGSize(width: 12, height: 9)

    /// Between two rows.
    public static let rowSpacing: CGFloat = 4

    /// The size of the card around rows of these sizes.
    public static func size(around rows: [CGSize]) -> CGSize {
        CGSize(width: ceil(rows.map(\.width).max() ?? 0) + padding.width * 2,
               height: ceil(rows.map(\.height).reduce(0, +)
                                + rowSpacing * CGFloat(max(0, rows.count - 1)))
                   + padding.height * 2)
    }

    /// The rows of each card, in drawing order.
    public static func cards(of hint: CastHint) -> [(kind: CardKind, rows: [CastHint.Row])] {
        let rows = Dictionary(grouping: hint.rows) { row in
            row.suffix.first.map(CardKind.direction) ?? .fires
        }
        return (Direction.allCases.map(CardKind.direction) + [.fires])
            .compactMap { kind in rows[kind].map { (kind, $0) } }
    }

    /// Where the cards of `sizes` go around `cursor`: each direction's on its
    /// own side, and the firing one in the first corner where it covers no
    /// other card. All of them stay inside `display`.
    public static func rects(for sizes: [CardKind: CGSize], around cursor: CGPoint,
                             in display: CGRect) -> [CardKind: CGRect] {
        // The cards above and below are centered on the cursor, and so are the
        // ones beside it. The gap grows with them so that they do not meet.
        let beside = max(24, max(sizes[.direction(.up)]?.width ?? 0,
                                 sizes[.direction(.down)]?.width ?? 0) / 2 + 8)
        let above = max(24, max(sizes[.direction(.left)]?.height ?? 0,
                                sizes[.direction(.right)]?.height ?? 0) / 2 + 8)
        func place(_ x: CGFloat, _ y: CGFloat, _ size: CGSize) -> CGRect {
            CGRect(origin: CGPoint(x: x, y: y), size: size).kept(in: display, margin: 6)
        }

        var rects: [CardKind: CGRect] = [:]
        for direction in Direction.allCases {
            guard let size = sizes[.direction(direction)] else { continue }
            let midX = cursor.x - size.width / 2, midY = cursor.y - size.height / 2
            rects[.direction(direction)] = switch direction {
            case .left:  place(cursor.x - beside - size.width, midY, size)
            case .right: place(cursor.x + beside, midY, size)
            case .up:    place(midX, cursor.y - above - size.height, size)
            case .down:  place(midX, cursor.y + above, size)
            }
        }
        if let size = sizes[.fires] {
            let left = cursor.x - beside - size.width, right = cursor.x + beside
            let up = cursor.y - above - size.height, down = cursor.y + above
            let corners = [(right, up), (right, down), (left, down), (left, up)]
                .map { place($0.0, $0.1, size) }
            rects[.fires] = corners.first { corner in
                !rects.values.contains { $0.intersects(corner) }
            } ?? corners[0]
        }
        return rects
    }
}

/// What stands left of the name on one row of a card, from left to right: the
/// target app's icon (on the firing card), the arrows, the rule's icon. The
/// arrows take the same width on every row, so that what follows lines up. A
/// row without an icon has no column for it, so its name follows the arrows.
public struct CardColumns: Equatable, Sendable {
    /// The width with the gap after it; nil for a column that the row lacks.
    public let appIcon, arrows, icon: CGFloat?

    /// `arrowsWidth` is the width of the widest arrows on the card. `hasIcon`
    /// says whether the row's icon could be resolved.
    public init(_ row: CastHint.Row, hasIcon: Bool, hasAppIcon: Bool,
                arrowsWidth: CGFloat, iconSize: CGFloat) {
        appIcon = hasAppIcon ? iconSize + 6 : nil
        arrows = row.suffix.isEmpty ? nil : arrowsWidth + 10
        icon = hasIcon ? iconSize + 6 : nil
    }

    /// The width of all of them: where the name starts.
    public var width: CGFloat { (appIcon ?? 0) + (arrows ?? 0) + (icon ?? 0) }
}

// MARK: - Badge and no-match banner

/// The target app's icon at the start of the stroke.
public enum CastBadge {
    public static let popDuration: TimeInterval = 0.15

    public static func rect(at origin: CGPoint, size: CGFloat, in display: CGRect) -> CGRect {
        CGRect(x: origin.x - size / 2, y: origin.y - size / 2, width: size, height: size)
            .kept(in: display, margin: 8)
    }

    /// The badge grows to its size, `elapsed` seconds after it appeared.
    public static func scale(after elapsed: TimeInterval) -> CGFloat {
        0.85 + 0.15 * ThemedTransition.Easing.easeOutCubic(elapsed / popDuration)
    }
}

/// The `game-over` banner, up and to the right of the cursor.
public enum GameOverBanner {
    public static let popDuration: TimeInterval = 0.14

    public static func rect(around text: CGSize, at cursor: CGPoint,
                            in display: CGRect) -> CGRect {
        let height = text.height + 2 * 8
        return CGRect(x: cursor.x + 24, y: cursor.y - 24 - height,
                      width: text.width + 2 * 14, height: height)
            .kept(in: display, margin: 8)
    }

    /// The banner grows to its size, `elapsed` seconds after the shape fell
    /// off every rule.
    public static func scale(after elapsed: TimeInterval) -> CGFloat {
        0.7 + 0.3 * ThemedTransition.Easing.easeOutCubic(elapsed / popDuration)
    }

    /// Then it blinks twice a second.
    public static func alpha(after elapsed: TimeInterval) -> CGFloat {
        elapsed < popDuration || sin(elapsed * 2 * .pi * 2) > 0 ? 1 : 0.55
    }
}

private extension CGRect {
    /// Moved to lie `margin` inside `display`. A rect that does not fit starts
    /// at the left and top margins.
    func kept(in display: CGRect, margin: CGFloat) -> CGRect {
        let area = display.insetBy(dx: margin, dy: margin)
        return CGRect(x: max(min(minX, area.maxX - width), area.minX),
                      y: max(min(minY, area.maxY - height), area.minY),
                      width: width, height: height)
    }
}

// MARK: - Animations

/// The trail after a fire: it stays, then fades out over the last third.
public enum TrailHold {
    public static func alpha(after elapsed: TimeInterval,
                             of duration: TimeInterval) -> CGFloat {
        let fade = duration * 0.66
        guard elapsed > fade else { return 1 }
        return max(0, 1 - (elapsed - fade) / (duration - fade))
    }
}

extension ExitEffect {
    /// How long a card takes to leave.
    public var duration: TimeInterval {
        switch self {
        case .off, .random:         0
        case .vibrate:              0.45
        case .fireworks, .confetti: 0.9
        default:                    0.35
        }
    }
}

/// The cue on the firing card at `now`. `pulse` and `shake` move the card; the
/// others draw around it.
extension ArmedEffect {
    public func scale(at now: TimeInterval) -> CGFloat {
        self == .pulse ? 1.03 + 0.03 * sin(now * (2 * .pi / 0.6)) : 1
    }

    /// Points to the right. A fast, small tremor: a slow, wide one looks like a
    /// card that leaves.
    public func shift(at now: TimeInterval) -> CGFloat {
        self == .shake ? 1.2 * sin(now * 2 * .pi * 24) : 0
    }

    /// The alpha of the `glow` halo at `now`.
    public static func glowAlpha(at now: TimeInterval) -> CGFloat {
        0.25 + 0.45 * (0.5 + 0.5 * sin(now * (2 * .pi / 0.7)))
    }

    /// The dash pattern of the `marching` border, and how far it has moved at
    /// `now`: one pattern a second.
    public static let marchingDash: [CGFloat] = [6, 4]
    public static func marchingPhase(at now: TimeInterval) -> CGFloat {
        now.truncatingRemainder(dividingBy: 1) * marchingDash.reduce(0, +)
    }

    /// One star of `sparkle`.
    public struct Star: Equatable, Sendable {
        public let center: CGPoint
        public let alpha: CGFloat
    }

    /// The stars that `sparkle` shows around `card` at `now`. Fourteen places
    /// drift slowly along the edge, each at its own distance from it, and each
    /// blinks in its own time.
    public static func stars(around card: CGRect, at now: TimeInterval) -> [Star] {
        let count = 14
        let w = card.width, h = card.height, edge = 2 * (w + h)
        return (0..<count).compactMap { i in
            let brightness = sin(now * (2 * .pi / 0.9) + Double(i) * 0.73)
            guard brightness >= 0.05 else { return nil }

            let place = (CGFloat(i) + 0.5) / CGFloat(count)
                + 0.04 * sin(now * 0.6 + Double(i) * 1.3)
            let along = (place.truncatingRemainder(dividingBy: 1) + 1)
                .truncatingRemainder(dividingBy: 1) * edge
            let out = 5 + 4 * abs(sin(Double(i) * 2.1))
            // Clockwise from the top left.
            let center = if along < w {
                CGPoint(x: card.minX + along, y: card.minY - out)
            } else if along < w + h {
                CGPoint(x: card.maxX + out, y: card.minY + (along - w))
            } else if along < 2 * w + h {
                CGPoint(x: card.maxX - (along - w - h), y: card.maxY + out)
            } else {
                CGPoint(x: card.minX - out, y: card.maxY - (along - 2 * w - h))
            }
            return Star(center: center, alpha: 0.4 + 0.6 * brightness)
        }
    }
}
