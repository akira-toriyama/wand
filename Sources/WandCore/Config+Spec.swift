// WandConfig+Spec — the ONE declarative description of wand's
// `config.toml` surface. sill's `ConfigSchema.Spec` turns this single
// source into:
//
//   • the decode (`WandConfig.parse` → `configSpec.decode` populates a
//     scratch `Decoded` value, rows included)
//   • the check (`WandConfig.validate`)
//   • the JSON Schema (`wand config --emit-schema`) taplo uses for editor
//     completion + validation
//
// so a key can never be in the parser but missing from the schema (or
// vice-versa).
//
// Enum DOMAINS come from the single sources of truth: sill's
// `canonicalLinePetNames` (pets) + the wand theme name set
// (`wandCanonicalThemeName` over sill's `canonicalThemeNames` + wand's
// engine themes) + `EffectIntensity.allCases`, and wand's own
// `CaseIterable` enums (`ExitEffect` / `ArmedEffect` / `TrailStyle` /
// `DecalKind` / `TomeBorder` / `TomeOpenAnim` /
// `TomeCloseAnim` / `NoMatchBanner` / `TrailEndKind` / `TomeLayout`
// / `Trigger.Button` / `Modifier`). Numeric `min`/`max` are what the
// decode clamps to.
//
// NOT finished here — `parse` does it after the decode, and the spec
// still DESCRIBES the keys so completion covers them:
//   • `[failsafe]` (block-present, empty → `esc`)
//   • `[cast.overlay.trail].color*` / `[cast.fire.burst].color`
//     (theme-palette inheritance on the empty-string sentinel)
//   • the gesture↔tome trigger-collision demotion

import ConfigSchema
import Foundation
import Palette
import Toml

// Per-surface theme keys (`[cast].theme` / `[tome].theme`) accept any
// wand-canonical theme (sill catalog + `neon` / `splatoon` engine
// themes), `random`, OR `""` (= the native `system` default). Including
// `""` keeps taplo from flagging the documented inherit/default sentinel.
let wandThemeDomain =
    canonicalThemeNames + wandLocalThemeNames + [""]

public extension WandConfig {

    /// Mutable scratch the spec decodes INTO — one stored property per plain
    /// scalar/table key, already at its final resolved type (clamped Int,
    /// parsed enum, …), seeded with the `parse` defaults, plus the rows.
    /// `parse` assembles the immutable `WandConfig` from it.
    struct Decoded {
        // [exclude]
        var excludeApps: [String] = []
        // [cast]
        var button: Trigger.Button = .right
        var modifiers: Set<Modifier> = []
        var intensity: EffectIntensity = .normal
        var theme: String = wandDefaultThemeName
        // [cast.recognition]
        var minStrokePx = 16
        var maxSegmentMs = 0
        var cancelReversals = 2
        var cancelWindowMs = 500
        // [cast.overlay]
        var overlayEnabled = true
        var overlayBlurEnabled = true
        var overlayColorCycleMs = 2000
        // [cast.overlay.trail] — raw colour fields (palette inheritance
        // is applied bespoke in `parse`); the rest resolve here.
        var trailColorRaw = ""
        var trailColorNoMatchRaw = ""
        var trailColorOutlineRaw = ""
        var trailWidth = 3
        var trailStyle: TrailStyle = .normal
        var trailFinalHoldMs = 400
        var trailStraightenOnTurn = false
        // [cast.overlay.badge]
        var badgeEnabled = true
        var badgeSize = 56
        var badgeAnimEnabled = true
        // [cast.overlay.cards]
        var cardsFire: ExitEffect = .off
        var cardsCancel: ExitEffect = .off
        var cardsArmed: ArmedEffect = .off
        var cardsLinePets: [LinePet] = []
        var cardsFontSize = 13
        var cardsFiresAppIcon = true
        // [cast.overlay.no-match]
        var noMatchKind: NoMatchBanner = .off
        // [cast.fire.burst] — raw colour applied bespoke.
        var burstKind: TrailEndKind = .off
        var burstColorRaw = ""
        // [cast.fire.decal]
        var decalKind: DecalKind = .off
        var decalDurationMs = 3000
        var decalSize = 60
        // [tome]
        var tomeEnabled = false
        var tomeButton: Trigger.Button = .middle
        var tomeModifiers: Set<Modifier> = []
        var tomeLayout: TomeLayout = .list
        var tomeTheme: String = wandDefaultThemeName
        // [tome.row]
        var rowShortcutBadge = true
        var rowIconChip = true
        var rowFontSize = 13
        // [tome.animation]
        var animOpen: TomeOpenAnim = .off
        var animClose: TomeCloseAnim = .off
        // [tome.decoration] + [tome.decoration.border]
        var decorBorder: TomeBorder = .off
        var decorCycleMs = 4000
        var decorBorderWidth = 2
        var decorShadow = false
        var decorLinePets: [LinePet] = []
        // [[cast.cursor.rule]], then [[cast.focused.rule]]
        var rules: [Rule] = []
        // [[tome.cursor.item]]
        var items: [TomeItem] = []
        public init() {}
    }

    /// The single declarative spec. Drives `parse(_:)`, `validate(_:)` and
    /// `--emit-schema`. Sections mirror the `[blocks]`
    /// in `config.toml`. Computed (not a stored `let`) so it needn't be
    /// `Sendable` — the `apply` closures capture keypaths; rebuilding it on
    /// the rare config (re)load is free.
    static var configSpec: ConfigSchema.Spec<Decoded> {
        ConfigSchema.Spec<Decoded>(
        title: "wand config.toml",
        sections: [
            .init("exclude",
                  doc: "Global: bundle ids where wand is fully disabled "
                     + "(applies to BOTH cast rules and tome items).",
                  fields: [
                .strArray("apps", \.excludeApps,
                          doc: "Bundle-id globs (`*` / `?`); `[]` = exclude "
                             + "nothing."),
            ]),
        ]
        + failsafeSpecSections
        + castSpecSections
        + tomeSpecSections
        + castRuleSpecSections
        + tomeItemSpecSections
        )
    }

    /// The `config.toml` JSON Schema (Draft-07). Drives `wand config
    /// --emit-schema` and the sidecar install — generated from the one
    /// `configSpec`, so it can never drift from the decode.
    ///
    /// sill's shared `ConfigSchema.Spec.jsonSchema()` folds wand's deep
    /// dotted headers (`[cast.overlay.trail]`) and dotted
    /// `[[array-of-tables]]` (`[[cast.cursor.rule]]`) into the nested
    /// object tree taplo validates the raw TOML against — intermediate
    /// objects strict so typo'd section names are flagged. The decode is
    /// unaffected; one source (`configSpec`) drives both (generalised in
    /// sill 0.9.1 — wand's former local re-nester is retired).
    static var jsonSchema: String { configSpec.jsonSchema() }

    /// Where the schema sidecar lives — next to the user config, so a
    /// `#:schema ./config.schema.json` directive resolves on the user's
    /// machine (taplo reads it relative to the .toml's own directory).
    static var schemaPath: String {
        (path as NSString).deletingLastPathComponent + "/config.schema.json"
    }

    /// Write the schema next to the user config. IDEMPOTENT (writes only
    /// when the content differs) so it never churns the file. The config
    /// watcher reloads on `config.toml` alone, so this sibling never trips
    /// it. Creates
    /// `~/.config/wand/` if absent. Best-effort: a failure is non-fatal
    /// (completion just won't resolve), so the daemon never fails to
    /// start over it. Returns true if it actually wrote.
    @discardableResult
    static func installSchema() -> Bool {
        let p = schemaPath
        let dir = (p as NSString).deletingLastPathComponent
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let want = jsonSchema
        if let current = try? String(contentsOfFile: p, encoding: .utf8),
           current == want {
            return false
        }
        return (try? want.write(toFile: p, atomically: true, encoding: .utf8)) != nil
    }
}

// Each builder answers whether it used the value; one it refuses leaves the
// scratch at its seed, exactly as if the key were absent. It is never handed a
// value of another type. Names match as sill's `validate` matches them, with
// case and surrounding spaces ignored, so neither accepts what the other
// refuses.

extension ConfigSchema.Field where Root == WandConfig.Decoded {

    /// `[lo, hi]` integer clamp — logs when the written value differs from
    /// the parsed one.
    static func clampInt(_ key: String,
                         _ kp: WritableKeyPath<WandConfig.Decoded, Int>,
                         min lo: Double, max hi: Double, default def: Int,
                         doc: String? = nil) -> Self {
        let loI = Int(lo), hiI = Int(hi)
        return .init(key: key, kind: .scalar(.integer),
              apply: { c, v in
                  guard let raw = v.asInt else { return false }
                  let clamped = Swift.max(loI, Swift.min(hiI, raw))
                  if raw != clamped {
                      ConfigWarnings.warn("\(key) = \(raw) clamped to \(clamped) "
                                          + "(allowed \(loI)..\(hiI))")
                  }
                  c[keyPath: kp] = clamped
                  return true
              },
              def: .int(def), min: lo, max: hi, doc: doc)
    }

    /// `clampInt` where `<= 0` means "feature off" (→ 0) rather than
    /// clamping up to `lo`.
    static func clampMs(_ key: String,
                        _ kp: WritableKeyPath<WandConfig.Decoded, Int>,
                        min lo: Double, max hi: Double, default def: Int,
                        doc: String? = nil) -> Self {
        let loI = Int(lo), hiI = Int(hi)
        return .init(key: key, kind: .scalar(.integer),
              apply: { c, v in
                  guard let raw = v.asInt else { return false }
                  if raw <= 0 { c[keyPath: kp] = 0; return true }
                  let clamped = Swift.max(loI, Swift.min(hiI, raw))
                  if raw != clamped {
                      ConfigWarnings.warn("\(key) = \(raw) clamped to \(clamped) "
                                          + "(allowed 0 or \(loI)..\(hiI))")
                  }
                  c[keyPath: kp] = clamped
                  return true
              },
              // `min`/`max` are advisory in the schema; `0` is also valid
              // (feature-off), so the editor min is left at 0.
              def: .int(def), min: 0, max: hi, doc: doc)
    }

    static func bool(_ key: String,
                     _ kp: WritableKeyPath<WandConfig.Decoded, Bool>,
                     default def: Bool, doc: String? = nil) -> Self {
        .init(key: key, kind: .scalar(.boolean),
              apply: { c, v in
                  guard let b = v.asBool else { return false }
                  c[keyPath: kp] = b
                  return true
              },
              def: .bool(def), doc: doc)
    }

    /// A raw colour/string field whose empty-string sentinel is resolved
    /// bespoke later (palette inheritance) — `apply` just stores the raw
    /// value verbatim. The default-empty sentinel is documented.
    static func rawColor(_ key: String,
                         _ kp: WritableKeyPath<WandConfig.Decoded, String>,
                         doc: String? = nil) -> Self {
        .init(key: key, kind: .scalar(.string),
              apply: { c, v in
                  guard let s = v.asString else { return false }
                  c[keyPath: kp] = s
                  return true
              },
              def: .string(""), doc: doc)
    }

    static func strArray(_ key: String,
                         _ kp: WritableKeyPath<WandConfig.Decoded, [String]>,
                         doc: String? = nil) -> Self {
        .init(key: key, kind: .stringArray(item: nil),
              apply: { c, v in
                  guard let a = v.asStringArray else { return false }
                  c[keyPath: kp] = a
                  return true
              },
              doc: doc)
    }

    /// `line-pets` — an unknown entry is logged and dropped, the rest stay.
    /// The schema constrains items to the pet vocabulary.
    static func linePets(_ key: String,
                         _ kp: WritableKeyPath<WandConfig.Decoded, [LinePet]>,
                         doc: String? = nil) -> Self {
        return .init(key: key, kind: .stringArray(item: canonicalLinePetNames),
              apply: { c, v in
                  guard let raw = v.asStringArray else { return false }
                  c[keyPath: kp] = raw.compactMap { entry in
                      if let pet = LinePet(rawValue: configName(entry)) { return pet }
                      let valid = canonicalLinePetNames
                          .sorted().joined(separator: ", ")
                      ConfigWarnings.warn("line-pets contains unrecognised entry "
                                          + "\"\(entry)\" — dropped (valid: \(valid))")
                      return nil
                  }
                  return true
              },
              doc: doc)
    }

    /// `Trigger.Button`. No log on a typo; `validate` reports it.
    static func button(_ key: String,
                       _ kp: WritableKeyPath<WandConfig.Decoded, Trigger.Button>,
                       default def: Trigger.Button, doc: String? = nil) -> Self {
        .init(key: key, kind: .scalar(.string),
              apply: { c, v in
                  guard let button = v.asString.flatMap({
                      Trigger.Button(rawValue: configName($0))
                  }) else { return false }
                  c[keyPath: kp] = button
                  return true
              },
              domain: Trigger.Button.allCases.map(\.rawValue),
              def: .string(def.rawValue), doc: doc)
    }

    /// `modifiers` — unknown names are dropped without a log; `validate`
    /// reports them.
    static func modifiers(_ key: String,
                          _ kp: WritableKeyPath<WandConfig.Decoded, Set<Modifier>>,
                          doc: String? = nil) -> Self {
        .init(key: key, kind: .stringArray(item: Modifier.allCases.map(\.rawValue)),
              apply: { c, v in
                  guard let a = v.asStringArray else { return false }
                  c[keyPath: kp] = Set(a.compactMap {
                      Modifier(rawValue: configName($0))
                  })
                  return true
              },
              doc: doc)
    }

    /// A `CaseIterable & RawRepresentable<String>` enum: empty → silent
    /// default, unknown → log + default. The schema carries the full
    /// vocabulary.
    static func enumField<E>(
        _ key: String, _ kp: WritableKeyPath<WandConfig.Decoded, E>,
        section: String, domain: [String], default def: E, doc: String? = nil
    ) -> Self where E: RawRepresentable & CaseIterable, E.RawValue == String {
        .init(key: key, kind: .scalar(.string),
              apply: { c, v in
                  guard let s = v.asString else { return false }
                  let raw = configName(s)
                  if raw.isEmpty { return false }   // keep seeded default
                  if let parsed = E(rawValue: raw) {
                      c[keyPath: kp] = parsed
                      return true
                  }
                  let valid = E.allCases.map(\.rawValue).sorted()
                      .joined(separator: ", ")
                  ConfigWarnings.warn("[\(section)].\(key) = \"\(raw)\" not "
                                      + "recognised — falling back to \"\(def.rawValue)\" "
                                      + "(valid: \(valid))")
                  return false
              },
              domain: domain, def: .string(def.rawValue), doc: doc)
    }

    /// A `[section].theme` field: empty → default, unknown → log + default,
    /// with the wand did-you-mean hint.
    static func theme(_ key: String,
                      _ kp: WritableKeyPath<WandConfig.Decoded, String>,
                      doc: String? = nil) -> Self {
        .init(key: key, kind: .scalar(.string),
              apply: { c, v in
                  guard let s = v.asString else { return false }
                  let raw = s.trimmingCharacters(in: .whitespaces)
                  if raw.isEmpty { return false }   // keep seeded wandDefaultThemeName
                  if let name = wandCanonicalThemeName(raw) {
                      c[keyPath: kp] = name
                      return true
                  }
                  // A retired catalog member gets its death certificate
                  // (sill tombstone) — the truthful story, not the
                  // Levenshtein guess `suggest` would fabricate from a
                  // name that was once perfectly correct.
                  if let tomb = retiredTheme(raw) {
                      let alt = tomb.tryInstead.map { " — try \"\($0)\"" } ?? ""
                      ConfigWarnings.warn("\(key) = \"\(raw)\" was retired from the "
                                          + "sill catalog in \(tomb.retiredIn) (\(tomb.reason))"
                                          + alt + "; falling back to \"\(wandDefaultThemeName)\"")
                      return false
                  }
                  let hint = wandThemeNameSuggestion(raw)
                      .map { " (did you mean \"\($0)\"?)" } ?? ""
                  ConfigWarnings.warn("\(key) = \"\(raw)\" not recognised — "
                                      + "falling back to \"\(wandDefaultThemeName)\"" + hint)
                  return false
              },
              domain: wandThemeDomain,
              def: .string(wandDefaultThemeName), doc: doc)
    }
}

/// How a name in the file is compared with wand's vocabularies.
private func configName(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespaces).lowercased()
}
