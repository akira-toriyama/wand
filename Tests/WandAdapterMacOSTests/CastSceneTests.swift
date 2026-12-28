import AppKit
import Effects
import Palette
import XCTest
@testable import WandAdapterMacOS
@testable import WandCore

/// What the overlay shows from a config and a stroke: `CastScene`, without a
/// window.
@MainActor
final class CastSceneTests: XCTestCase {

    private let display = CGRect(x: 0, y: 0, width: 900, height: 600)

    private func look(theme: String = "system", blur: Bool = true, trail: String = "",
                      cards: String = "", noMatch: String = "") throws -> CastLook {
        let loaded = WandConfig.file().load(text: """
            [failsafe]
            [cast]
            theme = "\(theme)"
            [cast.overlay]
            blur-enabled = \(blur)
            [cast.overlay.trail]
            \(trail)
            [cast.overlay.cards]
            \(cards)
            [cast.overlay.no-match]
            \(noMatch)
            """)
        return CastLook(try XCTUnwrap(LoadedConfig(loaded).config))
    }

    /// One rule fires here, one is a single arrow away and one is two away.
    private let hint = CastHint(rows: [
        .init(suffix: [], name: "Minimize", icon: "SF:square.fill"),
        .init(suffix: [.right], name: "Close tab", icon: "SF:square.fill"),
        .init(suffix: [.right, .up], name: "Close window"),
    ])

    /// 100 pt down in half a second, from `start`.
    private func stroke(_ scene: inout CastScene, from start: TimeInterval = 0) {
        for i in 0...5 {
            scene.append(CGPoint(x: 400, y: 100 + 20 * i), valid: true, hint: i > 0 ? hint : nil,
                         on: [display], at: start + 0.1 * Double(i))
        }
    }

    // MARK: contrast

    /// Every color on the cards of `theme`: readable, or the one the theme has.
    private func check(_ theme: String, blur: Bool, inkOfSplatoon: Int = 0) throws {
        var scene = CastScene(look: try look(theme: theme, blur: blur))
        scene.seed = UInt64(inkOfSplatoon)
        stroke(&scene)
        XCTAssertEqual(scene.cards.map(\.kind), [.direction(.right), .fires])
        let over = blur ? CardContrast.blurOverBlack : HexColor(0x000000)
        let own = wandCastPalette(theme).cardsTextColor
        let themeText = own.isEmpty ? HexColor(0xFFFFFF) : try XCTUnwrap(parseColorToken(own))
        for card in scene.cards {
            let label = "\(theme) \(inkOfSplatoon), blur \(blur), \(card.kind)"
            let fill = try hex(card.fill ?? .clear)
            func ratio(_ color: HexColor) -> Double {
                CardContrast.ratio(of: color, onFill: fill, over: over)
            }
            let text = try hex(card.text), icon = try hex(card.icon)
            let keeps = (theme == "neon" && card.kind == .fires)
                || ratio(themeText) >= CardContrast.minimum
            if keeps {
                XCTAssertEqual(text, themeText, label)
            } else {
                XCTAssertGreaterThanOrEqual(ratio(text), CardContrast.minimum, label)
            }
            // The firing card's icon follows its text, and stays with it.
            if card.kind == .fires {
                if !keeps { XCTAssertEqual(icon, text, label) }
            } else {
                XCTAssertGreaterThanOrEqual(ratio(icon), CardContrast.minimum, label)
            }
        }
    }

    /// Text is replaced only where the theme's color cannot be read. The match
    /// color of `neon` cycles, so its firing card keeps the theme's text.
    func testEveryThemeWritesReadableCards() throws {
        for theme in canonicalThemeNames + ["neon"] where theme != "random" {
            for blur in [true, false] { try check(theme, blur: blur) }
        }
    }

    func testEveryInkOfSplatoonIsReadable() throws {
        for ink in Inks.splatoon.indices {
            for blur in [true, false] {
                try check("splatoon", blur: blur, inkOfSplatoon: ink)
            }
        }
    }

    /// The card is judged by the match color in use, not by the theme's.
    func testAMatchColorFromTheConfigCounts() throws {
        for (color, name) in [("#ffff00", HexColor(0x000000)), ("rainbow", HexColor(0xFFFFFF))] {
            var scene = CastScene(look: try look(blur: false, trail: "color = \"\(color)\""))
            stroke(&scene)
            XCTAssertEqual(try hex(XCTUnwrap(scene.cards.last).text), name, color)
        }
    }

    // MARK: sizes

    /// The sizes that wand 13 gave these cards.
    func testACardIsAsLargeAsItsText() throws {
        let app = NSImage(size: NSSize(width: 8, height: 8))
        for (font, sizes) in [(13, [(156, 60), (141, 37), (143, 35)]),
                              (20, [(217, 78), (197, 45), (200, 44)])] {
            func size(_ rows: [CastHint.Row], _ icon: NSImage? = nil) -> CGSize {
                CardContent(rows, fontSize: CGFloat(font), appIcon: icon).size
            }
            let measured = [
                size([.init(suffix: [.left], name: "Reopen tab", icon: "🌐"),
                      .init(suffix: [.left, .up], name: "Minimize", icon: "SF:arrow.down.circle")]),
                size([.init(suffix: [.up], name: "Close window")]),
                size([.init(suffix: [], name: "Close tab", icon: "SF:xmark.square")], app),
            ]
            for (measured, (width, height)) in zip(measured, sizes) {
                XCTAssertEqual(measured.width, CGFloat(width), accuracy: 1, "\(font)")
                XCTAssertEqual(measured.height, CGFloat(height), accuracy: 1, "\(font)")
            }
        }
    }

    // MARK: the end of a stroke

    func testAFireHoldsItsTrailThenEndsIt() throws {
        var scene = CastScene(look: try look(trail: "final-hold-ms = 300"))
        stroke(&scene)
        scene.end(at: 1)
        XCTAssertTrue(scene.cards.isEmpty)
        XCTAssertEqual(scene.settlesAt, 1.3)
        scene.settle(at: 1.2)
        XCTAssertTrue(scene.trail.isVisible)
        scene.settle(at: 1.3)
        XCTAssertTrue(scene.isEmpty)
        XCTAssertNil(scene.settlesAt)
    }

    func testAStrokeThatFiresNothingLeavesAtOnce() throws {
        var scene = CastScene(look: try look(cards: "fire = \"fade\""))
        scene.append(CGPoint(x: 400, y: 100), valid: true, hint: nil, on: [display], at: 0)
        scene.append(CGPoint(x: 400, y: 200), valid: true,
                     hint: CastHint(rows: [.init(suffix: [.up], name: "Close window")]),
                     on: [display], at: 0.1)
        XCTAssertEqual(scene.cards.count, 1)
        scene.end(at: 0.2)
        XCTAssertTrue(scene.isEmpty)
    }

    func testAStrokeDuringTheHoldShowsItsIcon() throws {
        var scene = CastScene(look: try look(trail: "final-hold-ms = 2000"))
        scene.start(icon: NSImage(size: NSSize(width: 8, height: 8)))
        stroke(&scene)
        scene.end(at: 1)

        let icon = NSImage(size: NSSize(width: 16, height: 16))
        scene.start(icon: icon)
        stroke(&scene, from: 1.5)
        XCTAssertTrue(scene.badge?.icon === icon)
        XCTAssertTrue(scene.trail.corners.isEmpty, "the held trail is gone")
        scene.settle(at: 3)
        XCTAssertFalse(scene.isEmpty, "the end of the first hold does not end the second stroke")
    }

    // MARK: cards that leave

    /// A leaving card once took the ink of the next stroke.
    func testALeavingCardKeepsItsInk() throws {
        var scene = CastScene(look: try look(
            theme: "splatoon", trail: "final-hold-ms = 0", cards: "fire = \"fade\""))
        for seed in 0..<UInt64(Inks.splatoon.count) {
            scene.seed = seed
            stroke(&scene, from: Double(seed))
            scene.end(at: Double(seed) + 0.6)
            let leaving = try XCTUnwrap(scene.leaving.last)
            XCTAssertEqual(leaving.card.seed, seed)
            XCTAssertEqual(leaving.end, Double(seed) + 0.95, accuracy: 1e-9)
        }
        scene.settle(at: 100)
        XCTAssertTrue(scene.isEmpty)
    }

    func testCardsThatBecomeUnreachableLeave() throws {
        var scene = CastScene(look: try look(cards: "cancel = \"random\"", noMatch: "kind = \"game-over\""))
        stroke(&scene)
        scene.append(CGPoint(x: 300, y: 200), valid: false, hint: CastHint(rows: []),
                     on: [display], at: 1)
        XCTAssertTrue(scene.cards.isEmpty)
        XCTAssertEqual(scene.leaving.map(\.card.kind), [.direction(.right), .fires])
        XCTAssertEqual(Set(scene.leaving.map(\.id)).count, 2)
        XCTAssertEqual(Set(scene.leaving.map(\.dotSeed)).count, 2, "each throws its own dots")
        XCTAssertFalse(scene.leaving.contains { [.off, .random].contains($0.effect) })
        XCTAssertEqual(scene.missedAt, 1)
        XCTAssertEqual(scene.trailRestsAt, 1.14, accuracy: 1e-9, "the banner pops in")
        scene.append(CGPoint(x: -1, y: 200), valid: false, hint: CastHint(rows: []),
                     on: [display], at: 1.05)
        XCTAssertEqual(scene.cursorDisplay, display, "the banner stays past the edge")
        scene.end(at: 1.1)
        XCTAssertEqual(scene.leaving.count, 2)
        XCTAssertNil(scene.missedAt)
    }

    /// The motion of wand 13: `ExitTuning`'s numbers, with Y down.
    func testEachExitHalfwayThrough() throws {
        let look = try look()
        func half(_ effect: ExitEffect) -> [Double] {
            let frame = look.exit(effect, after: effect.duration / 2)
            return [frame.dx, frame.dy, frame.scale, frame.alpha]
        }
        let k = look.intensity.multiplier
        XCTAssertEqual(half(.drop), [0, 60 * k, 1, 0.5])
        XCTAssertEqual(half(.rise), [0, -60 * k, 1, 0.5])
        XCTAssertEqual(half(.slideLeft), [-130 * k, 0, 1, 0.5])
        XCTAssertEqual(half(.slideRight), [130 * k, 0, 1, 0.5])
        XCTAssertEqual(half(.explode), [0, 0, 1 + 0.3 * k, 0.5])
        XCTAssertEqual(half(.fade), [0, 0, 1, 0.5])
        XCTAssertEqual(half(.confetti), [0, 0, 1, 0])
    }

    /// Where the light of the dots is, and how far up and down it spreads, as
    /// measured from the pixels of wand 13: from the left end of a card 144 pt wide
    /// and from the line that the dots leave, 4 pt inside its edge, Y down.
    func testTheDotsFlyAsTheyDidInWand13() throws {
        let look = try look()
        for (effect, time, x, y, spread) in [
            (ExitEffect.fireworks, 0.3, 118.7, 12.9, 34.9), (.fireworks, 0.7, 155.3, 33.0, 54.8),
            (.confetti, 0.3, 37.9, -8.2, 8.3), (.confetti, 0.7, 15.7, -20.5, 9.5),
        ] {
            var one = try XCTUnwrap(look.exitDots(effect))
            let edge = (0..<one.count).map { (x: 144 * Double($0) / Double(one.count), y: 0.0) }
            one.count = 1
            var light = 0.0, sumX = 0.0, sumY = 0.0, sumYY = 0.0
            for seed in 0..<40 as Range<UInt64> {
                let burst = rollBurst(seed: seed, emission: one, from: edge, colors: [0xFFFFFF],
                                      intensity: .normal, now: 0, duration: effect.duration,
                                      radiusSpeed: CastLook.dotRadiusSpeed)
                for dot in resolveParticles(burst, now: time) {
                    let weight = dot.alpha * dot.radius * dot.radius
                    light += weight
                    sumX += weight * dot.x
                    sumY += weight * dot.y
                    sumYY += weight * dot.y * dot.y
                }
            }
            let middle = sumY / light, label = "\(effect) at \(time) s"
            XCTAssertEqual(sumX / light, x, accuracy: 2, label)
            XCTAssertEqual(middle, y, accuracy: 2, label)
            XCTAssertEqual((sumYY / light - middle * middle).squareRoot(), spread, accuracy: 2, label)
        }
    }

    // MARK: clocks

    func testAnOverlayAtRestHasNoClock() throws {
        var scene = CastScene(look: try look())
        stroke(&scene)
        XCTAssertEqual(scene.trailRestsAt, scene.sampledAt)
        XCTAssertEqual(scene.cardsRestAt, scene.sampledAt)
        scene.look = try look(cards: "armed = \"glow\"")
        XCTAssertGreaterThan(scene.cardsRestAt, 1e9)
    }
}

private func hex(_ color: NSColor) throws -> HexColor { try XCTUnwrap(HexColor(color)) }
