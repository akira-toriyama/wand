// WandConfig+Spec — the ONE declarative description of wand's
// `config.toml` surface. sill's `ConfigSchema.Spec` turns this single
// source into the decode, the check (`config --validate`, and what the
// daemon logs) and the JSON Schema (`config --emit-schema`), so a key can
// never be in the parser but missing from the schema (or vice-versa).
//
// Enum DOMAINS come from the single sources of truth: sill's vocabularies
// and theme catalog, wand's engine themes, and wand's own `CaseIterable`
// enums. A `default:` cites the value `WandConfig()` starts from; it is never
// written here.
//
// NOT finished here: what takes more than one key. `LoadedConfig` does it
// after the decode.

import ConfigSchema
import Gesture
import Palette

public extension WandConfig {
    /// Sections mirror the `[blocks]` in `config.toml`.
    static var configSpec: ConfigSchema.Spec<WandConfig> {
        let seed = WandConfig()
        return ConfigSchema.Spec(
            title: "wand config.toml",
            sections: [
                .init("exclude",
                      doc: "Global: bundle ids where wand is fully disabled "
                         + "(applies to BOTH cast rules and tome items).",
                      fields: [
                    .strings("apps", \.excludeApps, default: seed.excludeApps,
                             doc: "Bundle-id globs (`*` / `?`); `[]` = exclude "
                                + "nothing."),
                ]),
                failsafeSection(seed.failsafe),
            ]
            + castSections(seed)
            + tomeSections(seed.tome)
            + ruleSections
            + [itemRows(\.tome.items)])
    }

    /// Why the block is required is written once, in config.toml's
    /// `[failsafe]` comment.
    private static func failsafeSection(
        _ seed: FailsafeConfig
    ) -> ConfigSchema.Section<WandConfig> {
        .init("failsafe", required: true,
              doc: "Mandatory safety net for low-level mouse "
                 + "interception. wand refuses to start if this block "
                 + "is absent.",
              fields: [
            .int("mouse-hold-timeout-seconds", \.failsafe.mouseHoldTimeoutSec,
                 min: 5, max: 300, default: seed.mouseHoldTimeoutSec,
                 doc: "Auto-release a held button after this many "
                    + "seconds (runaway-drag guard). Clamped 5..300."),
            .string("emergency-release-key", \.failsafe.emergencyReleaseKey,
                    default: seed.emergencyReleaseKey,
                    doc: "Key that force-releases a stuck button "
                       + "mid-stroke. Empty = `esc`.",
                    parse: { $0.isEmpty ? seed.emergencyReleaseKey : $0.lowercased() }),
        ])
    }
}

extension ConfigSchema.Field {
    /// A `theme` key: any canonical wand theme, `random`, or `""` for the
    /// default. `""` is in the domain so that the editor does not mark it.
    static func theme(
        _ path: WritableKeyPath<Root, String>, default def: String, doc: String
    ) -> Self {
        .string("theme", path, domain: canonicalThemeNames + wandLocalThemeNames + [""],
                default: def, doc: doc,
                parse: { $0.allSatisfy(\.isWhitespace) ? def : wandCanonicalThemeName($0) })
            .hint { themeNameHint($0, extras: wandLocalThemeNames) }
    }
}

// Where a value cannot be set as the file writes it, the key gets a property
// that can.

extension Trigger {
    /// `modifiers` as a list, in the order `Modifier` declares them.
    var modifierList: [Modifier] {
        get { Modifier.allCases.filter(modifiers.contains) }
        set { modifiers = Set(newValue) }
    }
}

/// sill's value is immutable, so setting one key replaces the whole of it.
extension GestureRecognitionSpec {
    enum Key: Int { case minStrokePx, maxSegmentMs, cancelReversals, cancelWindowMs }

    subscript(key: Key) -> Int {
        get { [minStrokePx, maxSegmentMs, cancelReversals, cancelWindowMs][key.rawValue] }
        set {
            var values = [minStrokePx, maxSegmentMs, cancelReversals, cancelWindowMs]
            values[key.rawValue] = newValue
            self = Self(minStrokePx: values[0], maxSegmentMs: values[1],
                        cancelReversals: values[2], cancelWindowMs: values[3])
        }
    }
}
