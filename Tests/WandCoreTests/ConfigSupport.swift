import XCTest
@testable import WandCore

// Configs and items files written in the test itself.

extension WandConfig {
    static func load(text: String) -> LoadedConfig {
        LoadedConfig(file().load(text: text))
    }

    /// What wand runs on. The `[failsafe]` block it insists on is added to a text
    /// that has none.
    static func parse(_ text: String) throws -> WandConfig {
        let whole = text.contains("[failsafe]") ? text : text + "\n[failsafe]\n"
        return try XCTUnwrap(load(text: whole).config)
    }

    static func parseItems(_ text: String) throws -> TomeItemsFile {
        try XCTUnwrap(loadItems(text: text).file)
    }

    static func loadItems(text: String) -> LoadedItems {
        LoadedItems(LoadedItems.file(at: "items.toml").load(text: text))
    }
}
