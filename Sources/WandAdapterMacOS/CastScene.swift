// What the overlay shows, as a value. The overlay tells it what happened and
// when, and the views ask it what to draw at a time. Points are CG global.
// Times are seconds since the reference date, the clock of SwiftUI's timelines.

import AppKit
import Palette
import WandCore

@MainActor
struct CastScene {

    /// One assist card where it stands. A card that leaves keeps its place, its
    /// colors and its stroke's `seed`, whatever the next stroke does.
    struct Card {
        let kind: CardKind
        let content: CardContent
        let rect: CGRect
        /// Nil for the bare blur.
        let fill: NSColor?
        let text, icon, nextArrow: NSColor
        let seed: UInt64
    }

    struct LeavingCard: Identifiable {
        let id: Int
        let card: Card
        /// Never `off` or `random`.
        let effect: ExitEffect
        let start: TimeInterval
        /// Of its dots. The cards that leave together share a stroke, not this.
        let dotSeed: UInt64
        var end: TimeInterval { start + effect.duration }
    }

    struct Badge {
        let icon: NSImage
        let rect: CGRect
        let border: NSColor
        let start: TimeInterval
    }

    var look: CastLook

    private(set) var trail = CastTrail()
    /// The shape so far reaches a rule.
    private(set) var isMatching = true
    private(set) var cards: [Card] = []
    private(set) var badge: Badge?
    private(set) var leaving: [LeavingCard] = []
    /// The display that shows the cards and the banner.
    private(set) var cursorDisplay: CGRect?
    /// When the last sample came. Between samples the trail does not change.
    private(set) var sampledAt: TimeInterval = 0
    /// Per stroke: the ink of `splatoon`, the characters of `ascii`.
    var seed = UInt64.random(in: .min ... .max)

    private var hint: CastHint?
    private var appIcon: NSImage?
    /// When the first cards of the stroke came.
    private var hintedAt: TimeInterval = 0
    /// When the shape fell off every rule; nil while it reaches one.
    private(set) var missedAt: TimeInterval?
    /// When a rule fired, while its trail is still up.
    private(set) var firedAt: TimeInterval?
    /// The contents of the cards on screen, measured once per hint.
    private var contents: [(kind: CardKind, content: CardContent)] = []
    private var lastID = 0

    init(look: CastLook) { self.look = look }

    /// Nothing to draw.
    var isEmpty: Bool {
        !trail.isVisible && cards.isEmpty && badge == nil && leaving.isEmpty
    }

    // MARK: - What happened

    /// A stroke is about to start on the window of the app with this `icon`.
    mutating func start(icon: NSImage?) {
        // First, since the end of the hold clears the icon too.
        endHold()
        appIcon = icon
    }

    mutating func append(_ point: CGPoint, valid: Bool, hint: CastHint?,
                         on displays: [CGRect], at now: TimeInterval) {
        endHold()
        if self.hint == nil { hintedAt = now }
        if self.hint != hint {
            self.hint = hint
            contents = hint.map(measure) ?? []
        }
        if valid { missedAt = nil } else if isMatching { missedAt = now }
        isMatching = valid
        sampledAt = now
        trail.append(point, minStrokePx: look.minStrokePx)
        cursorDisplay = display(at: point, of: displays)

        let before = cards
        layOut(on: displays)
        for card in before where !cards.contains(where: { $0.kind == card.kind }) {
            leave(card, by: look.cancel, at: now)
        }
    }

    /// The stroke ended: the firing card leaves, and the trail of a stroke that
    /// fired stays for a while.
    mutating func end(at now: TimeInterval) {
        if let card = cards.first(where: { $0.kind == .fires }) {
            leave(card, by: look.fire, at: now)
        }
        if hint?.fires == true, look.holdDuration > 0 {
            trail.finish()
            firedAt = now
            clearCards()
        } else {
            clearStroke()
        }
    }

    /// Take down what is over by `now`.
    mutating func settle(at now: TimeInterval) {
        leaving.removeAll { $0.end <= now }
        if let holdEnd, holdEnd <= now { clearStroke() }
    }

    /// The next time at which `settle` has something to do.
    var settlesAt: TimeInterval? {
        (leaving.map(\.end) + [holdEnd].compactMap(\.self)).min()
    }

    private var holdEnd: TimeInterval? { firedAt.map { $0 + look.holdDuration } }

    /// The next stroke starts while the trail of the last one is still up.
    private mutating func endHold() {
        if firedAt != nil { clearStroke() }
    }

    private mutating func clearStroke() {
        clearCards()
        trail = CastTrail()
        isMatching = true
        missedAt = nil
        firedAt = nil
        seed = .random(in: .min ... .max)
    }

    private mutating func clearCards() {
        hint = nil
        appIcon = nil
        contents = []
        cards = []
        badge = nil
    }

    private mutating func leave(_ card: Card, by effect: ExitEffect, at now: TimeInterval) {
        guard effect != .off else { return }
        lastID += 1
        leaving.append(LeavingCard(id: lastID, card: card, effect: effect.rolled(), start: now,
                                   dotSeed: .random(in: .min ... .max)))
    }

    // MARK: - Layout

    private func measure(_ hint: CastHint) -> [(kind: CardKind, content: CardContent)] {
        AssistCards.cards(of: hint).map { kind, rows in
            (kind, CardContent(rows, fontSize: look.cardFontSize,
                               // Only the firing card says which app it acts on.
                               appIcon: kind == .fires && look.showsAppIcon ? appIcon : nil))
        }
    }

    private mutating func layOut(on displays: [CGRect]) {
        cards = []
        badge = nil
        guard hint != nil, let cursor = trail.cursor, let origin = trail.origin else { return }
        let mode = isMatching ? look.match : look.noMatch
        let accent = look.color(mode, at: sampledAt, seed: seed)

        if let display = cursorDisplay {
            let rects = AssistCards.rects(
                for: Dictionary(uniqueKeysWithValues: contents.map { ($0.kind, $0.content.size) }),
                around: cursor, in: display)
            let nextArrow = look.color(look.match, at: sampledAt, seed: seed)
            cards = contents.map { kind, content in
                let fill = look.cardFill(kind, accent: accent, at: sampledAt, seed: seed)
                let inks = look.cardInks(kind, on: fill, firing: mode, at: sampledAt, seed: seed)
                return Card(kind: kind, content: content, rect: rects[kind]!, fill: fill,
                            text: inks.text, icon: inks.icon, nextArrow: nextArrow, seed: seed)
            }
        }
        if look.badgeEnabled, let appIcon, let display = display(at: origin, of: displays) {
            badge = Badge(icon: appIcon,
                          rect: CastBadge.rect(at: origin, size: look.badgeSize, in: display),
                          border: accent, start: hintedAt)
        }
    }

    // MARK: - Time

    /// Until when the trail and the banner change by themselves.
    var trailRestsAt: TimeInterval {
        if let holdEnd { return holdEnd }
        guard look.banner != .off, let missedAt else { return sampledAt }
        return missedAt + GameOverBanner.popDuration
    }

    /// Until when the cards and the badge do.
    var cardsRestAt: TimeInterval {
        if cards.contains(where: { $0.kind == .fires }), look.armed != .off || !look.pets.isEmpty {
            return .greatestFiniteMagnitude
        }
        let pop = badge.map { $0.start + (look.badgePops ? CastBadge.popDuration : 0) }
        return (leaving.map(\.end) + [pop ?? sampledAt, sampledAt]).max()!
    }

    /// The trail fades at the end of its hold.
    func trailAlpha(at now: TimeInterval) -> CGFloat {
        firedAt.map { TrailHold.alpha(after: now - $0, of: look.holdDuration) } ?? 1
    }
}

/// The rows of one card, measured.
@MainActor
struct CardContent {
    struct Row {
        let columns: CardColumns
        let appIcon: NSImage?
        let nextArrow, laterArrows: String
        let icon: NSImage?
        let name: String
        let nameWidth, height: CGFloat
    }

    /// The next arrow is larger and bold, so that it is the one cue to follow;
    /// the later ones read as still to come.
    struct Fonts {
        let name, nextArrow, laterArrows: NSFont
        init(size: CGFloat) {
            name = .monospacedSystemFont(ofSize: size, weight: .regular)
            nextArrow = .monospacedSystemFont(ofSize: size + 3, weight: .bold)
            laterArrows = .monospacedSystemFont(ofSize: size + 1, weight: .semibold)
        }
    }

    /// A longer name wraps.
    private static let maxRowWidth: CGFloat = 600

    let fonts: Fonts
    let iconSize: CGFloat
    let rows: [Row]
    /// Of the card.
    let size: CGSize

    init(_ hints: [CastHint.Row], fontSize: CGFloat, appIcon: NSImage?) {
        let fonts = Fonts(size: fontSize)
        let iconSize = IconResolver.pt(forFontSize: Int(fontSize))
        func width(_ text: String, _ font: NSFont) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: font]).width
        }
        let arrowsWidth = hints.map {
            width($0.nextArrow, fonts.nextArrow) + width($0.laterArrows, fonts.laterArrows)
        }.max() ?? 0

        // An icon is centered on the middle of the capitals, not on the baseline.
        let iconRise = (fonts.name.capHeight + iconSize) / 2
        rows = hints.map { hint in
            let icon = hint.icon.isEmpty
                ? nil : IconResolver.resolve(hint.icon, pointSize: iconSize)
            let columns = CardColumns(hint, hasIcon: icon != nil, hasAppIcon: appIcon != nil,
                                      arrowsWidth: arrowsWidth, iconSize: iconSize)
            let name = (hint.name as NSString).boundingRect(
                with: CGSize(width: Self.maxRowWidth - columns.width, height: .infinity),
                options: .usesLineFragmentOrigin, attributes: [.font: fonts.name]).size

            var above = fonts.name.ascender, below = name.height - fonts.name.ascender
            if columns.arrows != nil {
                above = max(above, fonts.nextArrow.ascender)
                below = max(below, -fonts.nextArrow.descender)
            }
            if columns.icon != nil || columns.appIcon != nil {
                above = max(above, iconRise)
                below = max(below, iconSize - iconRise)
            }
            return Row(columns: columns, appIcon: appIcon,
                       nextArrow: hint.nextArrow, laterArrows: hint.laterArrows,
                       icon: icon, name: hint.name,
                       nameWidth: name.width, height: (above + below).rounded())
        }
        self.fonts = fonts
        self.iconSize = iconSize
        size = AssistCards.size(around: rows.map {
            CGSize(width: $0.columns.width + $0.nameWidth, height: $0.height)
        })
    }
}
