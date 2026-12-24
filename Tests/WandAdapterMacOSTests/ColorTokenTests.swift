import AppKit
import XCTest
@testable import WandAdapterMacOS
import WandCore

/// The color tokens of the config, read through the cast and the tome. A
/// color name is the macOS system color itself, which differs between light
/// and dark, and not a fixed value of the same name.
@MainActor
final class ColorTokenTests: XCTestCase {

    private let names: [(name: String, color: NSColor)] = [
        ("blue", .systemBlue), ("red", .systemRed), ("green", .systemGreen),
        ("orange", .systemOrange), ("purple", .systemPurple),
        ("pink", .systemPink), ("yellow", .systemYellow),
        ("teal", .systemTeal), ("indigo", .systemIndigo),
        ("brown", .systemBrown), ("gray", .systemGray), ("grey", .systemGray),
    ]

    /// The color the cast takes from `token`; nil when it took the fallback.
    private func cast(_ token: String) -> NSColor? {
        let fallback = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 0.4)
        let mode = TrailColorMode.parse(token, fallback: fallback)
        guard case .static(let color) = mode, color != fallback else { return nil }
        return color
    }

    /// The accent the tome takes from `token`; nil when it took the default.
    private func tome(_ token: String) -> NSColor? {
        // Not `system`, whose default is the macOS accent.
        let primary = { TomeLook(theme: TomeThemePalette(accentColor: $0), named: "terminal").palette.primary }
        let color = primary(token)
        return color == primary("") ? nil : color
    }

    func testColorNamesAreTheSystemColors() {
        let others: [(name: String, color: NSColor)] = [
            ("white", .white), ("black", .black),
            ("accent", .controlAccentColor), ("system", .controlAccentColor),
            (" SystemRed ", .systemRed),
        ]
        let system = names.map { (name: "system" + $0.name, color: $0.color) }
        for (name, color) in names + system + others {
            XCTAssertEqual(cast(name), color, name)
            XCTAssertEqual(tome(name), color, name)
        }
    }

    /// Theme colors reach the adapter as `#RRGGBB` and `#RRGGBBAA`.
    func testHexTokensAndFixedNames() {
        let fixed: [(token: String, rgba: [CGFloat])] = [
            ("#3b82f6", [0x3B, 0x82, 0xF6, 0xFF]),
            ("3b82f6", [0x3B, 0x82, 0xF6, 0xFF]),
            ("#FA5", [0xFF, 0xAA, 0x55, 0xFF]),
            ("#11223344", [0x11, 0x22, 0x33, 0x44]),
            ("cyan", [0x00, 0xFF, 0xFF, 0xFF]),
            ("magenta", [0xFF, 0x00, 0xFF, 0xFF]),
        ]
        for (token, rgba) in fixed {
            let c = rgba.map { $0 / 255 }
            let color = NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3])
            XCTAssertEqual(cast(token), color, token)
            XCTAssertEqual(tome(token), color, token)
        }
    }

    /// A typo in a hex color takes the caller's default, not a color made of
    /// the digits that could be read.
    func testAHexColorWithABadDigitIsNotAColor() {
        for token in ["#xyzxyz", "#3b82fg", "#12", "notacolor"] {
            XCTAssertNil(cast(token), token)
            XCTAssertNil(tome(token), token)
        }
    }
}
