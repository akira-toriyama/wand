import XCTest
@testable import WandCore

/// The whole decoded config of a few files, compared with the text committed
/// beside each of them in `DecodedConfigs/`. A change of the decode shows there
/// as a diff: a default, a bound, a key that lands somewhere else.
///
/// After a change on purpose, write the texts anew and read the diff:
/// `WAND_WRITE_DECODED=1 swift test --filter ConfigDecodeTests`.
final class ConfigDecodeTests: XCTestCase {

    // bite-exempt: records what the decode gives before it moves to sill's ConfigFile, so it passes on the old source too
    func testEachConfigDecodesAsRecorded() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let bundled = tests.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("config.toml")
        let samples = tests.appendingPathComponent("DecodedConfigs")
        for name in ["every-key", "below-range", "above-range", "unusable-values", "collision"] {
            try check(samples.appendingPathComponent("\(name).toml"), as: name, in: samples)
        }
        try check(bundled, as: "bundled", in: samples)
    }

    private func check(_ config: URL, as name: String, in samples: URL) throws {
        let text = try String(contentsOf: config, encoding: .utf8)
        var decoded = ""
        dump(try WandConfig.parse(text), to: &decoded)
        let recorded = samples.appendingPathComponent("\(name).txt")
        if ProcessInfo.processInfo.environment["WAND_WRITE_DECODED"] != nil {
            try decoded.write(to: recorded, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(decoded, try String(contentsOf: recorded, encoding: .utf8), name)
    }
}
