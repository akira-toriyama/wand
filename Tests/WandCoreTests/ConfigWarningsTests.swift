import XCTest
@testable import WandCore

/// `ConfigWarnings` — the parser's warnings reach the log always, and the
/// caller of `collect` too, which is what `config --validate` and
/// `tome --validate` print and count.
final class ConfigWarningsTests: XCTestCase {

    /// A clamped value and a dropped rule are each one warning, in parse
    /// order, and the parse result is handed back untouched.
    func testCollectReturnsTheParsersWarningsInOrder() {
        let (cfg, warnings) = ConfigWarnings.collect {
            WandConfig.parse("""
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
        XCTAssertTrue(warnings[1].hasPrefix("dropped [[cast.cursor.rule]]"), warnings[1])
    }

    /// A clean config raises nothing.
    func testCleanConfigCollectsNothing() {
        let (_, warnings) = ConfigWarnings.collect {
            WandConfig.parse("""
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
