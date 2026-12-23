import XCTest
@testable import WandCore

/// `ConfigWarnings` — the parser's warnings reach the log always, and the
/// caller of `collect` too, which is what `config --validate` and
/// `tome --validate` print and count.
final class ConfigWarningsTests: XCTestCase {

    /// A clamped value and a dropped rule are each one warning, in parse
    /// order, and the parse result is handed back untouched.
    func testCollectReturnsTheParsersWarningsInOrder() throws {
        let (cfg, warnings) = try ConfigWarnings.collect {
            try WandConfig.parse("""
            [cast.recognition]
            min-stroke-px = 1

            [[cast.cursor.rule]]
            name = "no action"
            pattern = "DR"
            """)
        }
        XCTAssertEqual(cfg.recognition.minStrokePx, 4)
        XCTAssertEqual(cfg.rules.count, 0)
        XCTAssertEqual(warnings.count, 2, "\(warnings)")
        XCTAssertTrue(warnings[0].contains("min-stroke-px = 1 clamped to 4"), warnings[0])
        XCTAssertTrue(
            warnings[1].hasPrefix("dropped cast.cursor.rule[0]: \"no action\" — "), warnings[1])
    }

    /// Each row speaks for itself: its place in the file, the name the user
    /// gave it, and whether it was dropped or only commented on.
    func testRowWarningsNameTheRow() throws {
        let (cfg, warnings) = try ConfigWarnings.collect {
            try WandConfig.parse("""
            [[cast.cursor.rule]]
            pattern = "DD"
            action-type = "key"
            action-keys = "cmd+w"

            [[cast.focused.rule]]
            pattern = "R"
            action-type = "key"
            action-keys = "cmd+space"

            [[tome.cursor.item]]
            action-type = "key"
            action-keys = "cmd+t"

            [[tome.cursor.item]]
            name = "Emoji"
            icon = "🌐"
            tint = "red"
            action-type = "key"
            action-keys = "cmd+t"
            """)
        }
        XCTAssertEqual(cfg.rules.map(\.name), ["R"])
        XCTAssertEqual(cfg.tome.items.map(\.name), ["Emoji"])
        let starts = [
            "dropped cast.cursor.rule[0]: ",
            "cast.focused.rule[0]: \"R\" — `apps = [\"*\"]` dispatches",
            "dropped tome.cursor.item[0]: `name` is required",
            "tome.cursor.item[1]: \"Emoji\" — tint = \"red\" only apply",
        ]
        XCTAssertEqual(warnings.count, starts.count, "\(warnings)")
        for (warning, start) in zip(warnings, starts) {
            XCTAssertTrue(warning.hasPrefix(start), warning)
        }
    }

    /// A clean config raises nothing.
    func testCleanConfigCollectsNothing() throws {
        let (_, warnings) = try ConfigWarnings.collect {
            try WandConfig.parse("""
            [cast.recognition]
            min-stroke-px = 20
            """)
        }
        XCTAssertEqual(warnings, [])
    }

    /// The collector is bound only while `collect` runs: a warning raised
    /// outside it lands in the log alone, and a nested `collect` keeps its
    /// warnings to itself.
    func testCollectorIsScopedToCollect() {
        ConfigWarnings.warn("before any collect")
        let (inner, outer) = ConfigWarnings.collect { () -> [String] in
            ConfigWarnings.warn("outer 1")
            let nested = ConfigWarnings.collect { ConfigWarnings.warn("nested") }
            ConfigWarnings.warn("outer 2")
            return nested.warnings
        }
        XCTAssertEqual(inner, ["nested"])
        XCTAssertEqual(outer, ["outer 1", "outer 2"])
        XCTAssertEqual(ConfigWarnings.collect {}.warnings, [])
    }

    /// The process logger is sill LogKit's family default for wand: the file
    /// every wand doc, script and capsule driver names, switched by
    /// `WAND_DEBUG` (presence is the signal; there is no `--debug` flag).
    func testProcessLoggerIsTheWandLog() {
        XCTAssertEqual(log.path, "/tmp/wand.log")
        XCTAssertEqual(log.debugEnabled,
                       ProcessInfo.processInfo.environment["WAND_DEBUG"] != nil)
    }
}
