import XCTest
@testable import WandCore

final class FailsafeConfigTests: XCTestCase {

    func testTheTimeoutStaysInItsRange() throws {
        for (written, used) in [(4, 5), (150, 150), (301, 300)] {
            XCTAssertEqual(
                try WandConfig.parse("[failsafe]\nmouse-hold-timeout-seconds = \(written)")
                    .failsafe,
                FailsafeConfig(mouseHoldTimeoutSec: used))
        }
    }

    func testAnEmptyReleaseKeyIsEsc() throws {
        XCTAssertEqual(
            try WandConfig.parse("[failsafe]\nemergency-release-key = \"\"").failsafe,
            FailsafeConfig())
    }

    /// A bare header is the block, and nothing else is.
    func testWandRunsOnlyOnAFileWithTheBlock() {
        XCTAssertEqual(WandConfig.load(text: "[failsafe]\n").config?.failsafe, FailsafeConfig())
        for text in ["", "[cast]\nbutton = \"right\"\n", "failsafe = 1\n", "[[failsafe]]\n"] {
            let loaded = WandConfig.load(text: text)
            XCTAssertNil(loaded.config, text)
            XCTAssertFalse(loaded.isValid, text)
            XCTAssertEqual(loaded.messages, [LoadedConfig.noFailsafe], text)
        }
    }

    /// Without a file there is nothing the user left out: wand runs on its defaults.
    func testWandRunsWithoutAFile() {
        let loaded = WandConfig.load(from: "/nonexistent/config.toml")
        XCTAssertEqual(loaded.config?.failsafe, FailsafeConfig())
        XCTAssertEqual(loaded.config?.overlay.trail.color, "#3b82f6")
        XCTAssertTrue(loaded.isValid)
        XCTAssertEqual(loaded.messages.count, 1)
    }
}
