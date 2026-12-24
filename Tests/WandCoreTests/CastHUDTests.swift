import CoreGraphics
import Gesture
import Palette
import XCTest
@testable import WandCore

/// Where the assist cards, the badge and the no-match banner go, and how they
/// move.
final class CastHUDTests: XCTestCase {

    private let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let cursor = CGPoint(x: 500, y: 400)

    private func row(_ suffix: [Direction], _ name: String = "") -> CastHint.Row {
        .init(suffix: suffix, name: name)
    }

    // MARK: cards

    func testOneCardForEachDirectionAndOneThatFires() {
        let hint = CastHint(rows: [
            row([.right], "a"), row([], "b"), row([.left, .up], "c"), row([.right, .down], "d")])
        let cards = AssistCards.cards(of: hint)
        XCTAssertEqual(cards.map(\.kind), [.direction(.left), .direction(.right), .fires])
        XCTAssertEqual(cards.map { $0.rows.map(\.name) }, [["c"], ["a", "d"], ["b"]])
        XCTAssertTrue(hint.fires)
        XCTAssertFalse(CastHint(rows: [row([.up])]).fires)
    }

    func testEachCardIsOnItsSideOfTheCursor() {
        let size = CGSize(width: 100, height: 40)
        let kinds = Direction.allCases.map(CardKind.direction) + [.fires]
        let rects = AssistCards.rects(
            for: Dictionary(uniqueKeysWithValues: kinds.map { ($0, size) }),
            around: cursor, in: display)
        // The gap beside the cursor is half the width of the card above, plus
        // 8; the one above is half the height of the card beside, plus 8.
        XCTAssertEqual(rects.mapValues(\.origin), [
            .direction(.left): CGPoint(x: 342, y: 380),
            .direction(.right): CGPoint(x: 558, y: 380),
            .direction(.up): CGPoint(x: 450, y: 332),
            .direction(.down): CGPoint(x: 450, y: 428),
            .fires: CGPoint(x: 558, y: 332),
        ])
    }

    func testASmallCardKeepsItsDistance() {
        let rects = AssistCards.rects(for: [.direction(.up): CGSize(width: 20, height: 20)],
                                      around: cursor, in: display)
        XCTAssertEqual(rects[.direction(.up)]?.origin, CGPoint(x: 490, y: 356))
    }

    func testCardsStayInsideTheDisplay() {
        let size = CGSize(width: 100, height: 40)
        let sizes: [CardKind: CGSize] = [.direction(.right): size, .direction(.up): size]
        let rects = AssistCards.rects(for: sizes, around: CGPoint(x: 990, y: 10), in: display)
        XCTAssertEqual(rects.mapValues(\.origin), [
            .direction(.right): CGPoint(x: 894, y: 6),
            .direction(.up): CGPoint(x: 894, y: 6),
        ])
        XCTAssertEqual(AssistCards.rects(for: [.direction(.left): size],
                                         around: .zero, in: display)[.direction(.left)]?.origin,
                       CGPoint(x: 6, y: 6))
        // One that does not fit shows its start.
        let left = CGRect(x: -500, y: 100, width: 90, height: 30)
        XCTAssertEqual(AssistCards.rects(for: [.direction(.left): size],
                                         around: .zero, in: left)[.direction(.left)]?.origin,
                       CGPoint(x: -494, y: 106))
    }

    func testAPointBelongsToTheDisplayItIsOnOrTheNearest() {
        let left = CGRect(x: -500, y: 100, width: 500, height: 300)
        XCTAssertEqual(WandCore.display(at: cursor, of: [left, display]), display)
        XCTAssertEqual(WandCore.display(at: CGPoint(x: -1, y: 399), of: [left, display]), left)
        XCTAssertEqual(WandCore.display(at: CGPoint(x: -300, y: 400), of: [display, left]), left)
        XCTAssertNil(WandCore.display(at: cursor, of: []))
    }

    func testTheFiringCardTakesTheFirstFreeCorner() {
        // At the top edge the firing card would cover the one on the right.
        let size = CGSize(width: 100, height: 40)
        let rects = AssistCards.rects(for: [.direction(.right): size, .fires: size],
                                      around: CGPoint(x: 500, y: 20), in: display)
        XCTAssertEqual(rects[.direction(.right)]?.origin, CGPoint(x: 524, y: 6))
        XCTAssertEqual(rects[.fires]?.origin, CGPoint(x: 524, y: 48))
    }

    func testTheColumnsOfARow() {
        func check(_ suffix: [Direction], icon: Bool, app: Bool,
                   _ widths: [CGFloat?], name: CGFloat, line: UInt = #line) {
            let columns = CardColumns(row(suffix), hasIcon: icon, hasAppIcon: app,
                                      arrowsWidth: suffix.isEmpty ? 0 : 30, iconSize: 18)
            XCTAssertEqual([columns.appIcon, columns.arrows, columns.icon], widths, line: line)
            XCTAssertEqual(columns.width, name, line: line)
        }
        check([.left], icon: false, app: false, [nil, 40, nil], name: 40)
        check([.left, .up], icon: true, app: false, [nil, 40, 24], name: 64)
        check([], icon: false, app: false, [nil, nil, nil], name: 0)
        check([], icon: true, app: false, [nil, nil, 24], name: 24)
        check([], icon: false, app: true, [24, nil, nil], name: 24)
        check([], icon: true, app: true, [24, nil, 24], name: 48)
        XCTAssertEqual(row([.left, .up, .right]).nextArrow, "←")
        XCTAssertEqual(row([.left, .up, .right]).laterArrows, "↑→")
    }

    func testACardHoldsItsRows() {
        XCTAssertEqual(AssistCards.size(around: [CGSize(width: 99.5, height: 19),
                                                 CGSize(width: 80, height: 19)]),
                       CGSize(width: 124, height: 60))
    }

    // MARK: badge and banner

    func testTheBadgeIsCenteredOnTheStart() {
        XCTAssertEqual(CastBadge.rect(at: cursor, size: 56, in: display),
                       CGRect(x: 472, y: 372, width: 56, height: 56))
        XCTAssertEqual(CastBadge.rect(at: CGPoint(x: 999, y: 799), size: 56, in: display).origin,
                       CGPoint(x: 936, y: 736))
        assertEqual([0, 0.075, 0.15, 9].map(CastBadge.scale), [0.85, 0.98125, 1, 1])
    }

    func testTheBannerIsUpAndToTheRightOfTheCursor() {
        let text = CGSize(width: 120, height: 26)
        XCTAssertEqual(GameOverBanner.rect(around: text, at: cursor, in: display),
                       CGRect(x: 524, y: 334, width: 148, height: 42))
        XCTAssertEqual(GameOverBanner.rect(around: text, at: CGPoint(x: 990, y: 10),
                                           in: display).origin, CGPoint(x: 844, y: 8))
        assertEqual([0, 0.07, 0.14].map(GameOverBanner.scale), [0.7, 0.9625, 1])
        // On until the pop is over, then on and off for a quarter second each.
        assertEqual([0.13, 0.2, 0.3, 0.45, 0.6].map(GameOverBanner.alpha), [1, 1, 0.55, 0.55, 1])
    }

    // MARK: animations

    func testTheHeldTrailFadesOverItsLastThird() {
        assertEqual([0, 0.066, 0.083, 0.1, 0.2].map { TrailHold.alpha(after: $0, of: 0.1) },
                    [1, 1, 0.5, 0, 0])
    }

    func testTheArmedCueRepeats() {
        assertEqual([0, 0.15, 0.45].map { ArmedEffect.pulse.scale(at: $0) }, [1.03, 1.06, 1])
        assertEqual([0, 1.0 / 96, 3.0 / 96].map { ArmedEffect.shake.shift(at: $0) }, [0, 1.2, -1.2])
        for still in [ArmedEffect.off, .glow, .sparkle, .marching] {
            XCTAssertEqual([still.scale(at: 0.15), still.shift(at: 0.15)], [1, 0])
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
            [138, 95, 99], [168, 92, 91], [180, 92, 57], [297, 168, 53],
            [261, 169, 89], [200, 165, 100], [149, 168, 80],
        ])
        XCTAssertFalse(stars.contains { card.contains($0.center) })
    }

    private func assertEqual(_ a: [CGFloat], _ b: [CGFloat], line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        for (a, b) in zip(a, b) { XCTAssertEqual(a, b, accuracy: 1e-9, line: line) }
    }
}
