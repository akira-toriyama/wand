import CoreGraphics
import Gesture
import XCTest
@testable import WandCore

/// Where the assist cards, the badge and the no-match banner go, and how they
/// move.
final class CastHUDTests: XCTestCase {

    private let overlay = CGSize(width: 1000, height: 800)
    private let cursor = CGPoint(x: 500, y: 400)

    private func row(_ suffix: [Direction], _ name: String = "") -> CastHint.Row {
        .init(suffix: suffix, name: name, fires: suffix.isEmpty)
    }

    // MARK: cards

    func testOneCardForEachDirectionAndOneThatFires() {
        let hint = CastHint(shape: "↓", rows: [
            row([.right], "a"), row([], "b"), row([.left, .up], "c"), row([.right, .down], "d")])
        let cards = AssistCards.cards(of: hint)
        XCTAssertEqual(cards.map(\.kind), [.direction(.left), .direction(.right), .fires])
        XCTAssertEqual(cards.map { $0.rows.map(\.name) }, [["c"], ["a", "d"], ["b"]])
    }

    func testEachCardIsOnItsSideOfTheCursor() {
        let size = CGSize(width: 100, height: 40)
        let kinds = Direction.allCases.map(CardKind.direction) + [.fires]
        let rects = AssistCards.rects(
            for: Dictionary(uniqueKeysWithValues: kinds.map { ($0, size) }),
            around: cursor, in: overlay)
        // The gap beside the cursor is half the width of the card above, plus
        // 8; the one above is half the height of the card beside, plus 8.
        XCTAssertEqual(rects.mapValues(\.origin), [
            .direction(.left): CGPoint(x: 342, y: 380),
            .direction(.right): CGPoint(x: 558, y: 380),
            .direction(.up): CGPoint(x: 450, y: 428),
            .direction(.down): CGPoint(x: 450, y: 332),
            .fires: CGPoint(x: 558, y: 428),
        ])
    }

    func testASmallCardKeepsItsDistance() {
        let rects = AssistCards.rects(for: [.direction(.up): CGSize(width: 20, height: 20)],
                                      around: cursor, in: overlay)
        XCTAssertEqual(rects[.direction(.up)]?.origin, CGPoint(x: 490, y: 424))
    }

    func testCardsStayInsideTheOverlay() {
        let size = CGSize(width: 100, height: 40)
        let sizes: [CardKind: CGSize] = [.direction(.right): size, .direction(.up): size]
        let rects = AssistCards.rects(for: sizes, around: CGPoint(x: 990, y: 790), in: overlay)
        XCTAssertEqual(rects.mapValues(\.origin), [
            .direction(.right): CGPoint(x: 894, y: 754),
            .direction(.up): CGPoint(x: 894, y: 754),
        ])
        XCTAssertEqual(AssistCards.rects(for: [.direction(.left): size],
                                         around: .zero, in: overlay)[.direction(.left)]?.origin,
                       CGPoint(x: 6, y: 6))
    }

    func testTheFiringCardTakesTheFirstFreeCorner() {
        // At the top edge the firing card would cover the one on the right.
        let size = CGSize(width: 100, height: 40)
        let rects = AssistCards.rects(for: [.direction(.right): size, .fires: size],
                                      around: CGPoint(x: 500, y: 780), in: overlay)
        XCTAssertEqual(rects[.direction(.right)]?.origin, CGPoint(x: 524, y: 754))
        XCTAssertEqual(rects[.fires]?.origin, CGPoint(x: 524, y: 712))
    }

    func testTheColumnsOfARow() {
        func check(_ suffix: [Direction], icon: Bool, app: Bool,
                   _ parts: [CardRow.Part], _ tabStops: [CGFloat], line: UInt = #line) {
            let row = CardRow(row(suffix), hasIcon: icon, hasAppIcon: app,
                              arrowsWidth: suffix.isEmpty ? 0 : 30, iconSize: 18)
            XCTAssertEqual(row.parts, parts, line: line)
            XCTAssertEqual(row.tabStops, tabStops, line: line)
        }
        check([.left], icon: false, app: false, [.nextArrow, .tab, .name], [40])
        check([.left, .up], icon: true, app: false,
              [.nextArrow, .laterArrows, .tab, .icon, .tab, .name], [40, 64])
        check([], icon: false, app: false, [.name], [])
        check([], icon: true, app: false, [.icon, .tab, .name], [24])
        check([], icon: false, app: true, [.appIcon, .tab, .name], [24])
        check([], icon: true, app: true, [.appIcon, .tab, .icon, .tab, .name], [24, 48])
        XCTAssertEqual(row([.left, .up, .right]).nextArrow, "←")
        XCTAssertEqual(row([.left, .up, .right]).laterArrows, "↑→")
    }

    // MARK: badge and banner

    func testTheBadgeIsCenteredOnTheStart() {
        XCTAssertEqual(CastBadge.rect(at: cursor, size: 56, in: overlay),
                       CGRect(x: 472, y: 372, width: 56, height: 56))
        XCTAssertEqual(CastBadge.rect(at: CGPoint(x: 999, y: 1), size: 56, in: overlay).origin,
                       CGPoint(x: 936, y: 8))
        assertEqual([0, 0.075, 0.15, 9].map(CastBadge.scale), [0.85, 0.98125, 1, 1])
    }

    func testTheBannerIsUpAndToTheRightOfTheCursor() {
        let text = CGSize(width: 120, height: 26)
        XCTAssertEqual(GameOverBanner.rect(around: text, at: cursor, in: overlay),
                       CGRect(x: 524, y: 424, width: 148, height: 42))
        XCTAssertEqual(GameOverBanner.rect(around: text, at: CGPoint(x: 990, y: 790),
                                           in: overlay).origin, CGPoint(x: 844, y: 750))
        assertEqual([0, 0.07, 0.14].map(GameOverBanner.scale), [0.7, 0.9625, 1])
        // On until the pop is over, then on and off for a quarter second each.
        assertEqual([0.13, 0.2, 0.3, 0.45, 0.6].map(GameOverBanner.alpha), [1, 1, 0.55, 0.55, 1])
    }

    // MARK: animations

    func testTheHeldTrailFadesOverItsLastThird() {
        assertEqual([0, 0.066, 0.083, 0.1, 0.2].map { TrailHold.alpha(after: $0, of: 0.1) },
                    [1, 1, 0.5, 0, 0])
    }

    func testEachExitHalfwayThrough() {
        func half(_ effect: Effect) -> CardPose {
            effect.pose(after: effect.duration / 2, intensity: 2)
        }
        XCTAssertEqual(half(.drop), CardPose(dy: -120, alpha: 0.5))
        XCTAssertEqual(half(.rise), CardPose(dy: 120, alpha: 0.5))
        XCTAssertEqual(half(.slideLeft), CardPose(dx: -260, alpha: 0.5))
        XCTAssertEqual(half(.slideRight), CardPose(dx: 260, alpha: 0.5))
        XCTAssertEqual(half(.explode), CardPose(scale: 1.6, alpha: 0.5))
        XCTAssertEqual(half(.fade), CardPose(alpha: 0.5))
        XCTAssertEqual(half(.fireworks), CardPose(alpha: 0))
        XCTAssertEqual(half(.confetti), CardPose(alpha: 0))
        // Four swings: the first peak is at a sixteenth.
        let peak = Effect.vibrate.pose(after: Effect.vibrate.duration / 16, intensity: 2)
        assertEqual([peak.dx, peak.alpha], [18.75, 0.9375])

        XCTAssertFalse(Effect.drop.isOver(after: 0.34))
        XCTAssertTrue(Effect.drop.isOver(after: 0.35))
        XCTAssertEqual(Effect.drop.pose(after: 9, intensity: 1), CardPose(dy: -240, alpha: 0))
    }

    func testTheArmedCueRepeats() {
        assertEqual([0, 0.15, 0.45].map { ArmedEffect.pulse.pose(at: $0).scale }, [1.03, 1.06, 1])
        assertEqual([0, 1.0 / 96, 3.0 / 96].map { ArmedEffect.shake.pose(at: $0).dx }, [0, 1.2, -1.2])
        for still in [ArmedEffect.off, .glow, .sparkle, .marching] {
            XCTAssertEqual(still.pose(at: 0.15), .rest)
        }
        assertEqual([0, 0.175, 0.525].map(ArmedEffect.glowAlpha), [0.475, 0.7, 0.25])
        assertEqual([0, 0.5, 7.25].map(ArmedEffect.marchingPhase), [0, 5, 2.5])
    }

    func testTheStarsStandAroundTheCard() {
        let card = CGRect(x: 100, y: 100, width: 200, height: 60)
        let stars = ArmedEffect.stars(around: card, at: 2)
        let shown = stars.map { star in
            [star.center.x, star.center.y, star.alpha * 100].map { Int($0.rounded()) }
        }
        XCTAssertEqual(shown, [
            [138, 165, 99], [168, 168, 91], [180, 168, 57], [297, 92, 53],
            [261, 91, 89], [200, 95, 100], [149, 92, 80],
        ])
        XCTAssertFalse(stars.contains { card.contains($0.center) })
    }

    private func assertEqual(_ a: [CGFloat], _ b: [CGFloat], line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        for (a, b) in zip(a, b) { XCTAssertEqual(a, b, accuracy: 1e-9, line: line) }
    }
}
