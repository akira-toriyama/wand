// What stands around the cursor during a cast: the assist cards, the badge
// and the no-match banner. Their places, the parts of a card's text and their
// animations, all in the overlay's coordinates (Y up). The overlay measures
// the text, picks the colors and draws.

import CoreGraphics
import Foundation
import Gesture
import Motion

/// What the overlay shows next to the cursor: the shape drawn so far
/// (as arrows) plus the rules still reachable from it. Each row's
/// `suffix` is only the *remaining* directions (the drawn prefix is
/// stripped — you already see it), and `fires` marks the rule the
/// current shape triggers right now (its suffix is empty).
public struct CastHint: Sendable {
    public struct Row: Sendable {
        public let suffix: [Direction]
        public let name: String
        /// Optional icon spec from `[[cast.cursor.rule]].icon`. Same syntax
        /// as `[[tome.cursor.item]].icon` (SF:<name> / emoji / file path /
        /// `app:<bundle-id>`). Empty = the card collapses its icon
        /// column for this row.
        public let icon: String
        public let fires: Bool
        public init(suffix: [Direction], name: String,
                    icon: String = "", fires: Bool) {
            self.suffix = suffix; self.name = name
            self.icon = icon; self.fires = fires
        }

        /// The direction to draw next, as an arrow. Empty on a row that fires.
        public var nextArrow: String { suffix.first?.arrow ?? "" }
        /// The directions after it.
        public var laterArrows: String { suffix.dropFirst().map(\.arrow).joined() }
    }
    public let shape: String
    public let rows: [Row]
    public init(shape: String, rows: [Row]) {
        self.shape = shape; self.rows = rows
    }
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

    /// The size of the card around a text of `size`.
    public static func size(around text: CGSize) -> CGSize {
        CGSize(width: ceil(text.width) + padding.width * 2,
               height: ceil(text.height) + padding.height * 2)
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
    /// other card. All of them stay inside `overlay`.
    public static func rects(for sizes: [CardKind: CGSize], around cursor: CGPoint,
                             in overlay: CGSize) -> [CardKind: CGRect] {
        // The cards above and below are centered on the cursor, and so are the
        // ones beside it. The gap grows with them so that they do not meet.
        let beside = max(24, max(sizes[.direction(.up)]?.width ?? 0,
                                 sizes[.direction(.down)]?.width ?? 0) / 2 + 8)
        let above = max(24, max(sizes[.direction(.left)]?.height ?? 0,
                                sizes[.direction(.right)]?.height ?? 0) / 2 + 8)
        func place(_ x: CGFloat, _ y: CGFloat, _ size: CGSize) -> CGRect {
            CGRect(origin: CGPoint(x: x, y: y), size: size).kept(in: overlay, margin: 6)
        }

        var rects: [CardKind: CGRect] = [:]
        for direction in Direction.allCases {
            guard let size = sizes[.direction(direction)] else { continue }
            let midX = cursor.x - size.width / 2, midY = cursor.y - size.height / 2
            rects[.direction(direction)] = switch direction {
            case .left:  place(cursor.x - beside - size.width, midY, size)
            case .right: place(cursor.x + beside, midY, size)
            case .up:    place(midX, cursor.y + above, size)
            case .down:  place(midX, cursor.y - above - size.height, size)
            }
        }
        if let size = sizes[.fires] {
            let left = cursor.x - beside - size.width, right = cursor.x + beside
            let up = cursor.y + above, down = cursor.y - above - size.height
            let corners = [(right, up), (right, down), (left, down), (left, up)]
                .map { place($0.0, $0.1, size) }
            rects[.fires] = corners.first { corner in
                !rects.values.contains { $0.intersects(corner) }
            } ?? corners[0]
        }
        return rects
    }
}

/// One row of a card's text: its parts from left to right, and the tab stops
/// that line them up with the other rows.
///
/// The columns are the target app's icon (on the firing card), the arrows,
/// the rule's icon and the name. A row without an icon has no icon column, so
/// its name follows the arrows directly.
public struct CardRow: Equatable, Sendable {
    public enum Part: Equatable, Sendable {
        case appIcon, nextArrow, laterArrows, icon, name, tab
    }
    public let parts: [Part]
    public let tabStops: [CGFloat]

    /// `arrowsWidth` is the width of the widest arrows on the card, 0 on the
    /// firing one. `hasIcon` says whether the row's icon could be resolved.
    public init(_ row: CastHint.Row, hasIcon: Bool, hasAppIcon: Bool,
                arrowsWidth: CGFloat, iconSize: CGFloat) {
        var parts: [Part] = [], tabStops: [CGFloat] = [], end: CGFloat = 0
        func column(_ column: [Part], width: CGFloat) {
            if !parts.isEmpty { parts.append(.tab) }
            parts += column
            end += width
            tabStops.append(end)
        }
        if hasAppIcon { column([.appIcon], width: iconSize + 6) }
        if !row.suffix.isEmpty {
            column(row.suffix.count > 1 ? [.nextArrow, .laterArrows] : [.nextArrow],
                   width: arrowsWidth + 10)
        }
        if hasIcon { column([.icon], width: iconSize + 6) }
        if !parts.isEmpty { parts.append(.tab) }
        self.parts = parts + [.name]
        self.tabStops = tabStops
    }
}

// MARK: - Badge and no-match banner

/// The target app's icon at the start of the stroke.
public enum CastBadge {
    public static let popDuration: TimeInterval = 0.15

    public static func rect(at origin: CGPoint, size: CGFloat, in overlay: CGSize) -> CGRect {
        CGRect(x: origin.x - size / 2, y: origin.y - size / 2, width: size, height: size)
            .kept(in: overlay, margin: 8)
    }

    /// The badge grows to its size, `elapsed` seconds after it appeared.
    public static func scale(after elapsed: TimeInterval) -> CGFloat {
        0.85 + 0.15 * ThemedTransition.Easing.easeOutCubic(elapsed / popDuration)
    }
}

/// The `game-over` banner, up and to the right of the cursor.
public enum GameOverBanner {
    static let popDuration: TimeInterval = 0.14

    public static func rect(around text: CGSize, at cursor: CGPoint,
                            in overlay: CGSize) -> CGRect {
        CGRect(x: cursor.x + 24, y: cursor.y + 24,
               width: text.width + 2 * 14, height: text.height + 2 * 8)
            .kept(in: overlay, margin: 8)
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
    /// Moved to lie `margin` inside `overlay`. A rect that does not fit keeps
    /// to the left and bottom margins.
    func kept(in overlay: CGSize, margin: CGFloat) -> CGRect {
        CGRect(x: min(max(minX, margin), overlay.width - width - margin),
               y: min(max(minY, margin), overlay.height - height - margin),
               width: width, height: height)
    }
}

// MARK: - Animations

/// How an animation shows a card, against the card at rest.
public struct CardPose: Equatable, Sendable {
    public var dx: CGFloat = 0, dy: CGFloat = 0
    public var scale: CGFloat = 1, alpha: CGFloat = 1

    public static let rest = CardPose()
}

/// The trail after a fire: it stays, then fades out over the last third.
public enum TrailHold {
    public static func alpha(after elapsed: TimeInterval,
                             of duration: TimeInterval) -> CGFloat {
        let fade = duration * 0.66
        guard elapsed > fade else { return 1 }
        return max(0, 1 - (elapsed - fade) / (duration - fade))
    }
}

extension Effect {
    /// A card that leaves with this effect, `elapsed` seconds after it began.
    /// `intensity` scales the travel. The overlay picks what `.random` stands
    /// for before the effect begins.
    public func pose(after elapsed: TimeInterval, intensity k: CGFloat) -> CardPose {
        let p = min(1, max(0, elapsed / duration))
        switch self {
        case .off, .random: return .rest
        // Down is less Y.
        case .drop:         return CardPose(dy: -240 * k * p * p, alpha: 1 - p)
        case .rise:         return CardPose(dy: 120 * k * p, alpha: 1 - p)
        case .slideLeft:    return CardPose(dx: -260 * k * p, alpha: 1 - p)
        case .slideRight:   return CardPose(dx: 260 * k * p, alpha: 1 - p)
        case .explode:      return CardPose(scale: 1 + 0.6 * k * p, alpha: 1 - p)
        case .vibrate:      return CardPose(dx: 10 * k * sin(p * .pi * 8) * (1 - p),
                                            alpha: 1 - p)
        case .fade:         return CardPose(alpha: 1 - p)
        // Gone at half time, so that the particles take over.
        case .fireworks, .confetti: return CardPose(alpha: max(0, 1 - 2 * p))
        }
    }

    /// The effect that began `elapsed` seconds ago is over.
    public func isOver(after elapsed: TimeInterval) -> Bool { elapsed >= duration }
}

extension ArmedEffect {
    /// The firing card at `now`. `pulse` and `shake` move the card; the other
    /// cues draw around it.
    public func pose(at now: TimeInterval) -> CardPose {
        switch self {
        case .pulse:
            return CardPose(scale: 1.03 + 0.03 * sin(now * (2 * .pi / 0.6)))
        case .shake:
            // A fast, small tremor: a slow, wide one looks like a card that leaves.
            return CardPose(dx: 1.2 * sin(now * 2 * .pi * 24))
        case .off, .glow, .sparkle, .marching:
            return .rest
        }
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
                CGPoint(x: card.minX + along, y: card.maxY + out)
            } else if along < w + h {
                CGPoint(x: card.maxX + out, y: card.maxY - (along - w))
            } else if along < 2 * w + h {
                CGPoint(x: card.maxX - (along - w - h), y: card.minY - out)
            } else {
                CGPoint(x: card.minX - out, y: card.minY + (along - 2 * w - h))
            }
            return Star(center: center, alpha: 0.4 + 0.6 * brightness)
        }
    }
}
