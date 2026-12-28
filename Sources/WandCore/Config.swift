// wand is config.toml-driven, read-only from the daemon's
// perspective: the file is the source of truth, the CLI never writes
// it. Unknown / out-of-range values clamp to defaults — a typo can
// never break recognition. A file that is not TOML is refused whole.

import ConfigSchema
import Foundation
import Gesture
import Palette

/// What wand runs on. The values here are the defaults: `configSpec`
/// (Config+Spec.swift) starts from them, and shows them in the schema.
public struct WandConfig: Sendable {
    /// `[cast]` — the gesture trigger (button + modifiers). Other
    /// gesture-family knobs live in dedicated sub-blocks
    /// (`recognition` / `overlay` / `fire`).
    public var trigger = Trigger(button: .right)
    /// `[cast].intensity` — gesture-wide effect multiplier. Scope
    /// spans `[cast.overlay.cards]` (HUD card particle effects)
    /// AND `[cast.fire.burst]` (cursor-anchored explosion). Decal
    /// has its own size / duration knobs and is not scaled. Kept
    /// inline at the gesture level (next to button / modifiers)
    /// because moving it into either sub-block would mislead about
    /// the scope.
    public var intensity = EffectIntensity.normal
    /// `[cast].theme` — the canonical theme name (sill's catalog +
    /// wand's `neon` / `splatoon` engine themes). The cast HUD palette
    /// is derived from it via `wandCastPalette`; individual colour keys
    /// still win when explicitly set in the TOML (non-empty string).
    public var theme = wandDefaultThemeName
    /// `[cast.recognition]` — sample → direction tuning.
    public var recognition = GestureRecognitionSpec.default
    /// `[exclude].apps` — global bundle-id exclusion list. Applies
    /// to both gesture rules and tome items.
    public var excludeApps: [String] = []
    /// `[[cast.cursor.rule]]` + `[[cast.focused.rule]]` — gesture
    /// pattern → action mappings, tagged with their activation
    /// context (`RuleContext.cursor` / `.focused`).
    public var rules: [Rule] = []
    /// `[cast.overlay]` and sub-blocks — trail + badge + cards.
    public var overlay = CastOverlaySpec()
    /// `[cast.fire]` and sub-blocks — burst + decal.
    public var fire = CastFireSpec()
    /// `[tome]` and its `[[tome.cursor.item]]` rows.
    public var tome = TomeSpec()
    /// `[failsafe]` — mandatory safety-net block. See CLAUDE.md
    /// "Safety invariants" for the WHY of the missing-block policy.
    public var failsafe = FailsafeConfig()

    init() {}

    /// The single source-of-truth path. Shared by `load(from:)` and the
    /// app's file watcher so both point at the same file.
    public static let path = NSString(string: "~/.config/wand/config.toml")
        .expandingTildeInPath

    /// sill's `ConfigFile` reads and checks the file, and writes the schema for
    /// the editor beside it. `load(from:)` adds what only wand can judge.
    public static func file(at path: String = path) -> ConfigFile<WandConfig> {
        ConfigFile(path, seed: WandConfig(), spec: configSpec)
    }

    public static func load(from path: String = path) -> LoadedConfig {
        LoadedConfig(file(at: path).load())
    }
}

/// What one read of `config.toml` gave.
public struct LoadedConfig: Sendable {
    /// What wand runs on: the defaults when there is no file, and nil when the
    /// file is not one to run on. The daemon then does not start, or keeps the
    /// config it has.
    public let config: WandConfig?
    /// One line for each thing the user should know. The first one says why
    /// there is no config, when there is none.
    public let messages: [String]
    /// Whether every value in the file is one wand can use. What wand says about
    /// values that do not fit together does not count against it.
    public let isValid: Bool

    init(_ load: ConfigLoad<WandConfig>) {
        guard var config = load.root else {
            self.config = nil
            messages = load.messages
            isValid = false
            return
        }
        // The one block that no default stands in for: see its comment in the
        // bundled config.toml. `failsafe = 1` is no block either.
        let noBlock: [ValidationError.Rule] = [
            .requiredMissing(key: "failsafe"), .typeMismatch(key: "failsafe", expected: "table"),
        ]
        let others = load.errors.filter { !noBlock.contains($0.rule) }
        guard others.count == load.errors.count else {
            let file = (load.path as NSString).lastPathComponent
            self.config = nil
            messages = [Self.noFailsafe] + others.map { $0.message(in: file) }
            isValid = false
            return
        }
        let raised = config.raiseLimits()
        // Without a file the trail has a color of its own, not the theme's.
        if load.status == .missing { config.overlay.trail.color = "#3b82f6" }
        config.inheritColors()
        let notes = config.settleTome()
        self.config = config
        messages = load.messages + raised + notes
        isValid = load.isValid && raised.isEmpty
    }

    static let noFailsafe = "config.toml has no [failsafe] block, and wand does not run "
        + "without one: it intercepts the mouse, so the safety net has to be set "
        + "explicitly. Copy the block from "
        + "https://raw.githubusercontent.com/akira-toriyama/wand/main/config.toml"
}

// What the declaration of one key cannot do.
private extension WandConfig {
    /// An empty color takes the one of the theme.
    mutating func inheritColors() {
        let palette = wandCastPalette(theme)
        for (color, inherited) in [
            (\WandConfig.overlay.trail.color, palette.trailColor),
            (\.overlay.trail.colorNoMatch, palette.trailColorNoMatch),
            (\.overlay.trail.colorOutline, palette.trailColorOutline),
            (\.fire.burst.color, palette.burstColor),
        ] where self[keyPath: color].isEmpty {
            self[keyPath: color] = inherited
        }
    }

    /// Two limits are 0, which is off, or at least 100 ms. The bounds of a key
    /// cannot leave out the values between. Answers what it raised.
    mutating func raiseLimits() -> [String] {
        let least = 100
        return [
            ("max-segment-ms", GestureRecognitionSpec.Key.maxSegmentMs),
            ("cancel-window-ms", .cancelWindowMs),
        ].compactMap { name, key in
            let written = recognition[key]
            guard (1..<least).contains(written) else { return nil }
            recognition[key] = least
            return "cast.recognition.\(name): must be 0 or ≥ \(least) (got \(written)), "
                + "so \(least) is used"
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
    mutating func report(_ message: String, on name: String) {
        report("\"\(name)\" — \(message)")
    }

    /// Refuse this row, and tell the user why.
    mutating func drop<Element>(_ reason: String, on name: String?) -> Element? {
        let named = name.flatMap { $0.isEmpty ? nil : "\"\($0)\" " } ?? ""
        report("\(named)is dropped: \(reason)")
        return nil
    }
}
