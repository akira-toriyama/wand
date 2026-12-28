import XCTest
@testable import WandCore

/// What `WandConfig.load` tells the user about a file. The daemon logs it, and
/// `config --validate` prints it.
final class ConfigValidateTests: XCTestCase {

    /// The messages about `lines`, below a `[failsafe]` header on line 1.
    private func messages(_ lines: String) -> [String] {
        WandConfig.load(text: "[failsafe]\n" + lines).messages
    }

    /// The bundled config.toml uses exactly the keys the spec declares.
    func testTheBundledConfigIsValid() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/WandCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
        let loaded = WandConfig.load(from: root.appendingPathComponent("config.toml").path)
        XCTAssertEqual(loaded.messages, [])
        XCTAssertTrue(loaded.isValid)
    }

    /// Each mistake is said once, with its place, and the file is not valid.
    func testAMistakeIsSaidOnceWithItsPlace() {
        for (lines, message) in [
            // A whole table nobody reads, also with no key under it.
            ("[tomee]\nenabled = true", "tomee (config.toml:2:1): unknown table 'tomee'"),
            ("[tomee]", "tomee (config.toml:2:1): unknown table 'tomee'"),
            // The names wand gave up are names like any other.
            ("[[cast.rule]]\npattern = \"DR\"",
             "cast.rule (config.toml:2:1): unknown table 'rule'"),
            ("[cast.overlay]\nenabled = \"yes\"",
             "cast.overlay.enabled (config.toml:3:11): expected boolean, so the default is used"),
            ("[cast.overlay.trail]\nwidth = 99",
             "cast.overlay.trail.width (config.toml:3:9): must be ≤ 40 (got 99), so 40 is used"),
            ("[cast.recognition]\nmax-segment-ms = 50",
             "cast.recognition.max-segment-ms: must be 0 or ≥ 100 (got 50), so 100 is used"),
            ("[cast]\ntheme = \"splatoo\"",
             "cast.theme (config.toml:3:9): 'splatoo' is not accepted: did you mean 'splatoon'?"),
            ("[[cast.cursor.rule]]\npattern = \"DD\"\naction-type = \"ax\"\naction-verb = \"zoom\"",
             "cast.cursor.rule[0].pattern (config.toml:3:11): 'DD' is not accepted: "
                + "consecutive duplicate direction 'DD' — the recogniser coalesces "
                + "same-direction segments, so this pattern can never be drawn. "
                + "The rule is dropped"),
            ("[[cast.cursor.rule]]\npattern = \"DR\"",
             "cast.cursor.rule[0] (config.toml:2:1): is dropped: \(ActionRow.missing)"),
            ("[[tome.cursor.item]]\naction-type = \"ax\"\naction-verb = \"zoom\"",
             "tome.cursor.item[0] (config.toml:2:1): required key 'name' is missing"),
            ("[[tome.cursor.item]]\nname = \"\"\naction-type = \"ax\"\naction-verb = \"zoom\"",
             "tome.cursor.item[0].name (config.toml:3:8): '' is not accepted: "
                + "the menu shows it. The item is dropped"),
        ] {
            XCTAssertEqual(messages(lines), [message])
            XCTAssertFalse(WandConfig.load(text: "[failsafe]\n" + lines).isValid, lines)
        }
    }

    /// Values that do not fit together are said too, and the file stays valid.
    func testAValueWithoutEffectLeavesTheFileValid() {
        for (lines, start) in [
            ("[tome]\nenabled = true\nbutton = \"right\"",
             "[tome] has the button and the modifiers of [cast] (\"right\" + [])"),
            ("[tome.animation]\nopen = \"pop\"\n[tome.decoration.border]\neffect = \"neon\"",
             "[tome.animation].open = \"pop\", [tome.decoration.border].effect = \"neon\" "
                + "has no effect while [tome].enabled = false"),
            ("[tome]\nlayout = \"toolbar\"\n[[tome.cursor.item]]\nname = \"Zoom\"\n"
                + "header = \"Window\"\nseparator-before = true\n"
                + "action-type = \"ax\"\naction-verb = \"zoom\"",
             "tome.cursor.item \"Zoom\" — `header`, `separator-before` only shows"),
        ] {
            let loaded = WandConfig.load(text: "[failsafe]\n" + lines)
            XCTAssertEqual(loaded.messages.count, 1, "\(loaded.messages)")
            XCTAssertTrue(loaded.messages.first?.hasPrefix(start) ?? false, "\(loaded.messages)")
            XCTAssertTrue(loaded.isValid, lines)
        }
    }

    /// Case and surrounding spaces do not matter in a name.
    func testNamesMatchWhateverTheirCase() throws {
        let text = """
        [failsafe]

        [cast]
        button = " Right "
        modifiers = ["CMD "]
        intensity = " Bold"

        [cast.overlay.cards]
        line-pets = [" Ghost"]

        [[cast.cursor.rule]]
        pattern = "L"
        action-type = "AX"
        action-verb = " Zoom "
        """
        XCTAssertEqual(WandConfig.load(text: text).messages, [])
        let config = try WandConfig.parse(text)
        XCTAssertEqual(config.trigger, Trigger(button: .right, modifiers: [.cmd]))
        XCTAssertEqual(config.intensity, .bold)
        XCTAssertEqual(config.overlay.cards.linePets, [.ghost])
        XCTAssertEqual(config.rules.map(\.action), [.ax("zoom")])
    }

    /// A file that is not TOML is refused whole: nothing above the bad line is
    /// used.
    func testAFileThatIsNotTOMLIsRefused() {
        let text = "[failsafe]\n[cast]\nbutton = \"left\"\n[cast.overlay\nbad"
        let config = WandConfig.load(text: text)
        XCTAssertNil(config.config)
        XCTAssertFalse(config.isValid)
        XCTAssertEqual(config.messages.count, 1)
        let items = WandConfig.loadItems(text: text)
        XCTAssertNil(items.file)
        XCTAssertEqual(items.messages.count, 1)
    }
}
