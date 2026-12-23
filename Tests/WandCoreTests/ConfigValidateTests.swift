import XCTest
@testable import WandCore

/// `WandConfig.validate` — structural validation against the SAME `configSpec`
/// that drives decode + `--emit-schema` (sill 1.29.0's `Spec.validate` bridge,
/// t-0029). The strict counterpart to the lenient `parse()`/`load()`: it
/// surfaces the type / enum / range / unknown-key mismatches the loader
/// silently clamps or drops.
final class ConfigValidateTests: XCTestCase {

    // No regression: the shipped template validates clean.

    /// The committed `config.toml` template MUST validate with zero errors —
    /// the keys it uses are exactly the keys the spec declares. Guards against
    /// the spec drifting from the template (a key renamed in one, not the other).
    func testCommittedTemplateValidatesClean() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/WandCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
        let url = repoRoot.appendingPathComponent("config.toml")
        let source = try String(contentsOf: url, encoding: .utf8)
        let errors = try WandConfig.validate(source)
        XCTAssertEqual(errors, [],
                       "shipped config.toml should validate clean; got: "
                           + errors.map(\.message).joined(separator: "; "))
    }

    func testEmptyDocumentIsValid() throws {
        XCTAssertEqual(try WandConfig.validate(""), [])
    }

    // It catches what load() silently accepts.

    func testUnknownKeyIsReported() throws {
        let errors = try WandConfig.validate("""
        [cast.overlay]
        enabled = true
        bogus-key = 1
        """)
        XCTAssertTrue(errors.contains {
            if case .unknownKey(let k) = $0.rule { return k == "bogus-key" }
            return false
        }, "unknown key should be reported; got \(errors.map(\.rule))")
    }

    /// `[tomee]` for `[tome]`: a whole table nobody reads. With no key under
    /// it, too.
    func testUnknownTopLevelTableIsReported() throws {
        for text in ["[tomee]\nenabled = true\n", "[tomee]\n"] {
            XCTAssertEqual(try WandConfig.validate(text).map(\.rule),
                           [.unknownKey(key: "tomee")], text)
        }
    }

    /// The names wand gave up say what to write instead, and their rows are
    /// dropped.
    func testRetiredNamesSayWhereTheRowsGo() throws {
        let text = """
        [[cast.rule]]
        pattern = "DR"

        [[cast.cursor.rule]]
        pattern = "L"
        focused-fallback = true
        action-type = "ax"
        action-verb = "minimize"

        [[tome.item]]
        name = "Old"
        """
        let errors = try WandConfig.validate(text)
        XCTAssertEqual(errors.map(\.rule), [
            .rejectedKey(key: "rule"), .rejectedKey(key: "focused-fallback"),
            .rejectedKey(key: "item"),
        ])
        for (error, target) in zip(errors, [
            "[[cast.cursor.rule]]", "[[cast.focused.rule]]", "[[tome.cursor.item]]",
        ]) {
            XCTAssertTrue(error.message.contains(target), error.message)
        }
        let config = try WandConfig.parse(text)
        XCTAssertEqual(config.rules.count, 0)
        XCTAssertEqual(config.tome.items.count, 0)
    }

    /// `validate` and the decode read a name the same way: case and
    /// surrounding spaces do not matter to either.
    func testNamesMatchInValidateAndDecodeAlike() throws {
        let text = """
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
        XCTAssertEqual(try WandConfig.validate(text), [])
        let config = try WandConfig.parse(text)
        XCTAssertEqual(config.trigger, Trigger(button: .right, modifiers: [.cmd]))
        XCTAssertEqual(config.intensity, .bold)
        XCTAssertEqual(config.overlay.cards.linePets, [.ghost])
        XCTAssertEqual(config.rules.map(\.action), [.ax("zoom")])
    }

    func testChompTableIsAnUnknownTable() throws {
        // Compared with a made-up table, so a warning written for this
        // name alone fails here.
        func warnings(_ table: String) throws -> [String] {
            try ConfigWarnings.collect {
                let text = "[cast]\ntheme = \"chomp\"\n[cast.\(table)]\nsize = \"l\"\n"
                _ = try WandConfig.parse(text)
                WandConfig.warnSchemaViolations(text)
            }.warnings
        }
        let chomp = try warnings("chomp")
        XCTAssertFalse(chomp.isEmpty)
        XCTAssertEqual(chomp, try warnings("bogus").map {
            $0.replacingOccurrences(of: "bogus", with: "chomp")
        })
    }

    func testWrongTypeIsReported() throws {
        // `[cast.overlay] enabled` is a boolean; a string is a type mismatch.
        let errors = try WandConfig.validate("""
        [cast.overlay]
        enabled = "yes"
        """)
        XCTAssertTrue(errors.contains {
            if case .typeMismatch(let k, _) = $0.rule { return k == "enabled" }
            return false
        }, "type mismatch should be reported; got \(errors.map(\.rule))")
    }

    /// A genuine TOML syntax error throws (distinct from a schema violation),
    /// and the load refuses the same file whole: nothing above the bad line
    /// is used.
    func testUnparseableSourceThrows() {
        let text = "[failsafe]\n[cast]\nbutton = \"left\"\n[cast.overlay\nbad"
        XCTAssertThrowsError(try WandConfig.validate(text))
        XCTAssertThrowsError(try WandConfig.parse(text))
        XCTAssertThrowsError(try WandConfig.parseItems(text))
    }

    // A1: the daemon LOAD path warns on a schema violation (no reject).

    func testLoadPathWarnsOnSchemaViolation() throws {
        // `bogus-key` is an unknown key the lenient load()/parse() silently
        // drops; the load-path validate must surface it as a WARNING.
        let (count, warnings) = ConfigWarnings.collect {
            WandConfig.warnSchemaViolations("""
            [cast.overlay]
            enabled = true
            bogus-key = 1
            """)
        }
        XCTAssertGreaterThanOrEqual(count, 1,
            "a schema violation on the load path must produce a warning")
        XCTAssertEqual(warnings.count, count,
            "each violation must be one config warning (the daemon warning channel)")
        XCTAssertTrue(warnings.contains { $0.contains("bogus-key") }, "\(warnings)")
    }

    func testLoadPathIsSilentOnCleanConfig() throws {
        let (count, warnings) = ConfigWarnings.collect {
            WandConfig.warnSchemaViolations("""
            [cast.overlay]
            enabled = true
            """)
        }
        XCTAssertEqual(count, 0)
        XCTAssertEqual(warnings, [])
    }

    func testLoadPathDoesNotRejectUnparseableSource() {
        // `load()` has refused such a file already; this helper only reports.
        XCTAssertEqual(WandConfig.warnSchemaViolations("[cast.overlay\nbad"), 0)
    }
}
