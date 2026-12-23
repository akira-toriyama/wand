import AppKit
import Palette
import XCTest
@testable import WandAdapterMacOS
import WandCore

/// The assist cards and the badge, laid out by the overlay from a config and
/// a stroke. The overlay is disabled in the config, so its window stays off
/// the screen; the layout is the same.
@MainActor
final class CastCardTests: XCTestCase {

    private func overlay(theme: String, blur: Bool = true,
                         trail: String = "") throws -> CastOverlay {
        let overlay = CastOverlay(try WandConfig.parse("""
            [failsafe]
            [cast]
            theme = "\(theme)"
            [cast.overlay]
            enabled = false
            blur-enabled = \(blur)
            [cast.overlay.trail]
            \(trail)
            """))
        overlay.view.setFrameSize(CGSize(width: 900, height: 600))
        return overlay
    }

    /// One rule fires here, one is a single arrow away and one is two away.
    /// The icon is a filled square, so its middle pixel has its color.
    private let hint = CastHint(shape: "↓", rows: [
        .init(suffix: [], name: "Minimize", icon: "SF:square.fill", fires: true),
        .init(suffix: [.right], name: "Close tab", icon: "SF:square.fill", fires: false),
        .init(suffix: [.right, .up], name: "Close window", icon: "", fires: false),
    ])

    private func stroke(_ overlay: CastOverlay) {
        for y in stride(from: 100, through: 200, by: 20) {
            overlay.addPoint(CGPoint(x: 400, y: y), valid: true,
                             hint: y > 100 ? hint : nil)
        }
    }

    // MARK: contrast

    /// One color on one card, and what is under it.
    private struct Ink {
        let what: String
        var color: HexColor
        let fill: HexColor, over: HexColor
        var ratio: Double { CardContrast.ratio(of: color, onFill: fill, over: over) }
    }

    /// What is written on the cards that `overlay` shows: the rule names, the
    /// icons, and the arrows after the first. The first is in the match color.
    private func inks(_ overlay: CastOverlay, blur: Bool) throws -> [Ink] {
        let view = overlay.view
        var inks: [Ink] = [], failure: Error?
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            do {
                for card in view.cardLayouts {
                    let kind = card.kind == .fires ? "firing" : "direction"
                    let body = view.cardBodyMode?.currentColor(
                        at: 0, strokeSeed: 0, cyclePeriod: 1)
                    let fill = try hex(card.fill ?? body ?? .clear)
                    let over = blur ? CardContrast.blurOverBlack : HexColor(0x000000)
                    func add(_ what: String, _ color: HexColor) {
                        inks.append(Ink(what: "\(kind) \(what)", color: color,
                                        fill: fill, over: over))
                    }
                    let string = card.text.string as NSString
                    func color(at i: Int) throws -> HexColor {
                        try hex(XCTUnwrap(card.text.attribute(
                            .foregroundColor, at: i, effectiveRange: nil) as? NSColor))
                    }
                    for name in ["Minimize", "Close tab", "Close window"] {
                        let at = string.range(of: name).location
                        if at != NSNotFound { add("name", try color(at: at)) }
                    }
                    let second = string.range(of: "↑").location
                    if second != NSNotFound { add("arrow", try color(at: second)) }
                    for i in 0..<card.text.length {
                        if let icon = card.text.attribute(
                            .attachment, at: i, effectiveRange: nil) as? NSTextAttachment {
                            add("icon", try middlePixel(XCTUnwrap(icon.image)))
                        }
                    }
                }
            } catch { failure = error }
        }
        if let failure { throw failure }
        XCTAssertEqual(Set(inks.map(\.what)),
                       ["firing name", "firing icon", "direction name",
                        "direction icon", "direction arrow"])
        return inks
    }

    /// Every color on the cards of `theme`: readable, or the one the theme has.
    private func check(_ theme: String, blur: Bool, inkOfSplatoon: Int = 0) throws {
        let overlay = try overlay(theme: theme, blur: blur)
        overlay.view.strokeSeed = UInt64(inkOfSplatoon)
        stroke(overlay)
        let own = wandCastPalette(theme).cardsTextColor
        let themeText = own.isEmpty ? HexColor(0xFFFFFF) : try XCTUnwrap(parseColorToken(own))
        let inks = try inks(overlay, blur: blur)
        let firingName = try XCTUnwrap(inks.first { $0.what == "firing name" })
        for ink in inks {
            let label = "\(theme) \(inkOfSplatoon), blur \(blur): \(ink.what)"
            if ink.what.hasSuffix("name") {
                var before = ink
                before.color = themeText
                if theme == "neon" || before.ratio >= CardContrast.minimum {
                    XCTAssertEqual(ink.color, themeText, label)
                    continue
                }
            }
            // The firing card's icon follows its text, and stays with it.
            if ink.what == "firing icon" {
                if firingName.color == themeText { continue }
                XCTAssertEqual(ink.color, firingName.color, label)
            }
            XCTAssertGreaterThanOrEqual(ink.ratio, CardContrast.minimum, label)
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
            let overlay = try overlay(theme: "system", blur: false, trail: "color = \"\(color)\"")
            stroke(overlay)
            let firing = try inks(overlay, blur: false).first { $0.what == "firing name" }
            XCTAssertEqual(firing?.color, name, color)
        }
    }

    // MARK: badge

    func testAStrokeDuringTheHoldShowsItsIcon() throws {
        let overlay = try overlay(theme: "system", trail: "final-hold-ms = 2000")
        overlay.setOriginIcon(NSImage(size: NSSize(width: 8, height: 8)))
        stroke(overlay)
        overlay.clear()
        XCTAssertTrue(overlay.view.holdingFinal, "the fire holds its trail")

        let icon = NSImage(size: NSSize(width: 16, height: 16))
        overlay.setOriginIcon(icon)
        stroke(overlay)
        XCTAssertFalse(overlay.view.holdingFinal)
        XCTAssertTrue(overlay.view.badgeLayout?.icon === icon)
        XCTAssertTrue(overlay.view.trail.corners.isEmpty, "the held trail is gone")
    }

    /// The first fire's hold is over when the next stroke starts, so the end
    /// scheduled for it must not cut the second fire's hold short.
    func testAFireDuringTheHoldHoldsForItsWholeTime() async throws {
        let overlay = try overlay(theme: "system", trail: "final-hold-ms = 300")
        stroke(overlay)
        overlay.clear()
        try await Task.sleep(for: .milliseconds(150))
        stroke(overlay)
        let start = ContinuousClock.now
        overlay.clear()
        while overlay.view.holdingFinal { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - start, .milliseconds(300))
    }
}

/// `color` in sRGB, in the current drawing appearance.
private func hex(_ color: NSColor) throws -> HexColor {
    let c = try XCTUnwrap(color.usingColorSpace(.sRGB))
    let rgb = [c.redComponent, c.greenComponent, c.blueComponent]
        .reduce(UInt32(0)) { $0 << 8 | UInt32(($1 * 255).rounded()) }
    return HexColor(rgb, Double(c.alphaComponent))
}

private func middlePixel(_ image: NSImage) throws -> HexColor {
    let rep = try XCTUnwrap(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 9, pixelsHigh: 9, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
        .retagging(with: .sRGB))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: 9, height: 9))
    NSGraphicsContext.restoreGraphicsState()
    return try hex(XCTUnwrap(rep.colorAt(x: 4, y: 4)))
}
