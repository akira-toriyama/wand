// wand is config.toml-driven, read-only from the daemon's
// perspective: the file is the source of truth, the CLI never writes
// it. Unknown / out-of-range values clamp to defaults — a typo can
// never break recognition. A file that is not TOML is refused whole.

import ConfigSchema
import Foundation
import Gesture
import Palette
import Toml

public struct WandConfig: Sendable {
    /// `[cast]` — the gesture trigger (button + modifiers). Other
    /// gesture-family knobs live in dedicated sub-blocks
    /// (`recognition` / `overlay` / `fire`).
    public var trigger: Trigger
    /// `[cast].intensity` — gesture-wide effect multiplier. Scope
    /// spans `[cast.overlay.cards]` (HUD card particle effects)
    /// AND `[cast.fire.burst]` (cursor-anchored explosion). Decal
    /// has its own size / duration knobs and is not scaled. Kept
    /// inline at the gesture level (next to button / modifiers)
    /// because moving it into either sub-block would mislead about
    /// the scope.
    public var intensity: EffectIntensity
    /// `[cast].theme` — the canonical theme name (sill's catalog +
    /// wand's `neon` / `splatoon` engine themes). The cast HUD palette
    /// is derived from it via `wandCastPalette`; individual colour keys
    /// still win when explicitly set in the TOML (non-empty string).
    public var theme: String
    /// `[cast.recognition]` — sample → direction tuning.
    public var recognition: GestureRecognitionSpec
    /// `[exclude].apps` — global bundle-id exclusion list. Applies
    /// to both gesture rules and tome items.
    public var excludeApps: [String]
    /// `[[cast.cursor.rule]]` + `[[cast.focused.rule]]` — gesture
    /// pattern → action mappings, tagged with their activation
    /// context (`RuleContext.cursor` / `.focused`).
    public var rules: [Rule]
    /// `[cast.overlay]` and sub-blocks — trail + badge + cards.
    public var overlay: CastOverlaySpec
    /// `[cast.fire]` and sub-blocks — burst + decal.
    public var fire: CastFireSpec
    /// `[tome]` and sub-blocks — trigger + items + row /
    /// animation / decoration cosmetics.
    public var tome: TomeSpec
    /// `[failsafe]` — mandatory safety-net block. See CLAUDE.md
    /// "Safety invariants" for the WHY of the missing-block policy.
    public var failsafe: FailsafeConfig
    /// `false` when the `[failsafe]` block was absent in the parsed
    /// TOML. The App layer refuses to start in that case.
    public var failsafeBlockPresent: Bool

    public static let `default` = WandConfig(
        trigger: Trigger(button: .right, modifiers: []),
        intensity: .normal,
        theme: wandDefaultThemeName,
        recognition: .default,
        excludeApps: [],
        rules: [],
        overlay: .default,
        fire: .default,
        tome: .default,
        failsafe: .default,
        failsafeBlockPresent: true
    )

    /// The single source-of-truth path. Shared by `load()` and the
    /// app's file watcher so both point at the same file.
    public static let path = NSString(string: "~/.config/wand/config.toml")
        .expandingTildeInPath

    /// Read the config file. Missing file → defaults, no error (same
    /// agent-friendly behaviour as facet). Throws `Toml.ParseError` when the
    /// file is not TOML: half of a file is never loaded, so the caller keeps
    /// the config it has, or does not start.
    public static func load(from path: String = WandConfig.path) throws -> WandConfig {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8)
        else {
            if FileManager.default.fileExists(atPath: path) {
                throw Toml.ParseError(line: 1, message: "cannot be read as UTF-8 text")
            }
            ConfigWarnings.warn("no file at \(path) — using built-in defaults")
            return .default
        }
        return try parse(text)
    }

    /// Structural validation against the SAME `configSpec` that drives decode
    /// + `--emit-schema`. The STRICT counterpart to `load()` / `parse()` (which
    /// clamp out-of-range values and drop typo'd keys): it surfaces the type /
    /// enum / range / unknown-name mismatches the loader accepts. Returns every
    /// violation (empty = structurally valid). Throws only if `text` is not
    /// TOML at all. One source for decode + emit + validate ⇒ they can't drift.
    public static func validate(_ text: String) throws -> [ValidationError] {
        let root = try Toml.parse(text)
        return configSpec.validate(root)
    }

    /// A1 (load-path validate): run the strict `validate` on the daemon's
    /// load path and surface each violation as a `ConfigWarnings` warning — it
    /// does NOT reject. `load()` / `parse()` already clamped out-of-range
    /// values and dropped typo'd keys; this only makes those mismatches visible
    /// in the log (matching facet/perch). A source that is not TOML yields zero
    /// warnings: `load()` is what refuses it.
    /// Returns the violation count (0 = clean).
    @discardableResult
    public static func warnSchemaViolations(_ text: String) -> Int {
        let errors = (try? validate(text)) ?? []
        for e in errors {
            ConfigWarnings.warn(e.message)
        }
        return errors.count
    }

    /// Decode a config text. Throws `Toml.ParseError` when it is not TOML.
    public static func parse(_ text: String) throws -> WandConfig {
        let tree = try Toml.parse(text)

        // Everything the declarative `configSpec` can say (Config+Spec.swift)
        // lands in a scratch `Decoded` seeded with the defaults. What follows
        // stays bespoke: palette inheritance on the `""` colour sentinel,
        // `[failsafe]` (block-present, empty → `esc`), and the trigger
        // collision. The spec still DESCRIBES those keys.
        var d = Decoded()
        warn(configSpec.decode(tree, into: &d))

        let cast = parseCast(d)
        let tome = parseTome(d, castTrigger: cast.trigger)
        let (failsafe, failsafeBlockPresent) = parseFailsafe(tree)

        return WandConfig(
            trigger: cast.trigger,
            intensity: cast.intensity,
            theme: cast.theme,
            recognition: cast.recognition,
            excludeApps: d.excludeApps,
            rules: d.rules,
            overlay: cast.overlay,
            fire: cast.fire,
            tome: tome,
            failsafe: failsafe,
            failsafeBlockPresent: failsafeBlockPresent
        )
    }

    /// What the rows' own checks said (`configSpec.decode`). `validate` never
    /// repeats it, so this is its only way to the log.
    static func warn(_ found: [ValidationError]) {
        for entry in found {
            ConfigWarnings.warn(
                entry.rule == .dropped ? "dropped \(entry.message)" : entry.message)
        }
    }
}

/// The `action-*` keys of a `[[cast.*.rule]]` or `[[tome.cursor.item]]` row, as
/// the file writes them:
///
///     action-type = "key"           # key | ax | shell | url
///     action-keys = "cmd+w"         # for type=key
///     action-verb = "close"         # for type=ax
///     action-cmd  = "open ..."      # for type=shell
///     action-url  = "https://..."   # for type=url
///
/// Convention, not a parser limit: an inline table would parse too, but every
/// row, doc and bundled config.toml is written this way.
struct ActionRow {
    var type: String?
    var keys: String?
    var verb: String?
    var cmd: String?
    var url: String?

    static let types = ["key", "ax", "shell", "url"]
    static let verbs = Action.axVerbs.sorted()

    /// nil when the type, or the key that type needs, is missing, empty or
    /// not one of its names.
    var action: Action? {
        func filled(_ text: String?) -> String? { text.flatMap { $0.isEmpty ? nil : $0 } }
        switch type {
        case "key":   return filled(keys).map(Action.key)
        case "ax":    return filled(verb).map(Action.ax)
        case "shell": return filled(cmd).map(Action.shell)
        case "url":   return filled(url).map(Action.url)
        default:      return nil
        }
    }

    static let missing = "invalid or missing action (need action-type + matching "
        + "action-keys / action-verb / action-cmd / action-url)"

    static func fields<Row>(
        _ row: WritableKeyPath<Row, ActionRow>, typeDoc: String
    ) -> [ConfigSchema.Field<Row>] {
        [
            .string("action-type", row.appending(path: \.type), domain: types, doc: typeDoc),
            .string("action-keys", row.appending(path: \.keys),
                    doc: "For `type=key` — e.g. `\"cmd+w\"`."),
            .string("action-verb", row.appending(path: \.verb), domain: verbs,
                    doc: "For `type=ax` — AX verb."),
            .string("action-cmd", row.appending(path: \.cmd),
                    doc: "For `type=shell` — shell command."),
            .string("action-url", row.appending(path: \.url),
                    doc: "For `type=url` — URL to open."),
        ]
    }
}

extension ConfigSchema.Entry {
    /// Tell the user something about this row, by the name they gave it.
    mutating func report(_ message: String, on name: String?) {
        guard let name, !name.isEmpty else { return report(message) }
        report("\"\(name)\" — \(message)")
    }
}
