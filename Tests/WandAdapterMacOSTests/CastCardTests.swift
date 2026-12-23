import AppKit
import XCTest
@testable import WandAdapterMacOS
import WandCore

/// The assist cards and the badge, laid out by the overlay from a config and
/// a stroke. The overlay is disabled in the config, so its window stays off
/// the screen; the layout is the same.
@MainActor
final class CastCardTests: XCTestCase {

    private func overlay(theme: String, blur: Bool = true,
                         trail: String = "") -> CastOverlay {
        let overlay = CastOverlay(WandConfig.parse("""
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
    private let hint = CastHint(shape: "↓", rows: [
        .init(suffix: "", name: "Minimize", icon: "SF:square.fill", fires: true),
        .init(suffix: "→", name: "Close tab", icon: "SF:square.fill", fires: false),
        .init(suffix: "→↑", name: "Close window", icon: "", fires: false),
    ])

    private func stroke(_ overlay: CastOverlay) {
        for y in stride(from: 100, through: 200, by: 20) {
            overlay.addPoint(CGPoint(x: 400, y: y), valid: true,
                             hint: y > 100 ? hint : nil)
        }
    }

    func testAStrokeDuringTheHoldShowsItsIcon() {
        let overlay = overlay(theme: "system", trail: "final-hold-ms = 2000")
        overlay.setOriginIcon(NSImage(size: NSSize(width: 8, height: 8)))
        stroke(overlay)
        overlay.clear()
        XCTAssertTrue(overlay.view.holdingFinal, "the fire holds its trail")

        let icon = NSImage(size: NSSize(width: 16, height: 16))
        overlay.setOriginIcon(icon)
        stroke(overlay)
        XCTAssertFalse(overlay.view.holdingFinal)
        XCTAssertTrue(overlay.view.badgeLayout?.icon === icon)
        XCTAssertTrue(overlay.view.corners.isEmpty, "the held trail is gone")
    }
}
