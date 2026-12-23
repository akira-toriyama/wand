// The `[cast]` half of the config surface: the bespoke parse
// (`parseCast` — palette inheritance, fire) and the `configSpec`
// sections, the two rule arrays included. The `action-*` keys of a row
// (`ActionRow`) stay in Config.swift (shared with tome).

import ConfigSchema
import Foundation
import Gesture
import Palette
import Toml

extension WandConfig {
    /// Everything `parse` resolves from `[cast]` and its sub-blocks
    /// (recognition / overlay / fire), plus the cast
    /// trigger identity `parseTome` needs for the collision check.
    struct CastParse {
        let trigger: Trigger
        let intensity: EffectIntensity
        let theme: String
        let recognition: GestureRecognitionSpec
        let overlay: CastOverlaySpec
        let fire: CastFireSpec
    }

    static func parseCast(_ d: Decoded) -> CastParse {
        // [cast] — trigger identity + family-wide knobs (intensity,
        // theme).
        let button = d.button
        let mods = d.modifiers
        let intensity = d.intensity

        // `[cast].theme` — derived to a cast palette that supplies
        // defaults for trail + cards colour fields. Individual keys
        // still win when explicitly non-empty in the TOML.
        let theme = d.theme
        let palette = wandCastPalette(theme)

        // [cast.recognition] — sample → direction tuning.
        let recognition = GestureRecognitionSpec(
            minStrokePx: d.minStrokePx,
            maxSegmentMs: d.maxSegmentMs,
            cancelReversals: d.cancelReversals,
            cancelWindowMs: d.cancelWindowMs)

        // [cast.overlay] — shared overlay toggles (enabled + blur);
        // trail / badge / cards live in their own nested sub-blocks.
        let overlayEnabled = d.overlayEnabled
        let overlayBlurEnabled = d.overlayBlurEnabled
        let overlayColorCycleMs = d.overlayColorCycleMs

        // [cast.overlay.trail] — colour fields resolve their `""`
        // sentinel against the theme palette (bespoke; the spec stored
        // the raw value). Explicit non-empty user value wins; `""` /
        // unset inherits the active theme's palette (derived from sill).
        // An unset `[cast].theme` resolves to the native `system` theme.
        let trailColor = d.trailColorRaw.isEmpty
            ? palette.trailColor : d.trailColorRaw
        let trailColorNoMatch = d.trailColorNoMatchRaw.isEmpty
            ? palette.trailColorNoMatch : d.trailColorNoMatchRaw
        let trailColorOutline = d.trailColorOutlineRaw.isEmpty
            ? palette.trailColorOutline : d.trailColorOutlineRaw

        let trail = CastOverlayTrailSpec(
            color: trailColor,
            colorNoMatch: trailColorNoMatch,
            colorOutline: trailColorOutline,
            width: d.trailWidth,
            style: d.trailStyle,
            finalHoldMs: d.trailFinalHoldMs,
            straightenOnTurn: d.trailStraightenOnTurn)

        // [cast.overlay.badge]
        let badge = CastOverlayBadgeSpec(
            enabled: d.badgeEnabled,
            size: d.badgeSize,
            animEnabled: d.badgeAnimEnabled)

        // [cast.overlay.cards]
        let cards = CastOverlayCardsSpec(
            fire: d.cardsFire, cancel: d.cardsCancel,
            armed: d.cardsArmed,
            linePets: d.cardsLinePets,
            fontSize: d.cardsFontSize,
            firesAppIcon: d.cardsFiresAppIcon)

        // [cast.overlay.no-match]
        let noMatch = CastOverlayNoMatchSpec(kind: d.noMatchKind)

        let overlay = CastOverlaySpec(
            enabled: overlayEnabled,
            blurEnabled: overlayBlurEnabled,
            colorCycleMs: overlayColorCycleMs,
            trail: trail, badge: badge, cards: cards,
            noMatch: noMatch)

        // [cast.fire.burst] — `kind` resolved by the spec; the `color`
        // `""` sentinel is resolved against the theme palette bespoke
        // (the spec stored the raw value).
        let burstColor = d.burstColorRaw.isEmpty
            ? palette.burstColor : d.burstColorRaw
        let burst = CastFireBurstSpec(kind: d.burstKind,
                                          color: burstColor)

        // [cast.fire.decal]
        let decal = CastFireDecalSpec(
            kind: d.decalKind,
            durationMs: d.decalDurationMs,
            size: d.decalSize)

        let fire = CastFireSpec(burst: burst, decal: decal)

        return CastParse(
            trigger: Trigger(button: button, modifiers: mods),
            intensity: intensity,
            theme: theme,
            recognition: recognition,
            overlay: overlay,
            fire: fire)
    }

    /// A `[[cast.*.rule]]` row as the file writes it.
    struct RuleRow {
        var name: String?
        var pattern: String?
        var apps = ["*"]
        var icon = ""
        var filterTitle = ""
        var filterShell = ""
        var action = ActionRow()
    }

    /// The rule a row makes, or nil to drop it. The row's header is its
    /// activation context.
    private static func rule(
        _ row: RuleRow, _ context: RuleContext, _ entry: inout ConfigSchema.Entry
    ) -> Rule? {
        // `validate` answers for a rejected key, and says where the row goes.
        if entry[focusedFallback] != nil { return nil }
        let pattern = row.pattern ?? ""
        if let issue = Recognition.patternIssue(pattern) {
            entry.report(issue, on: row.name)
            return nil
        }
        guard let action = row.action.action else {
            entry.report(ActionRow.missing, on: row.name)
            return nil
        }
        let name = row.name.flatMap { $0.isEmpty ? nil : $0 } ?? pattern
        let apps = row.apps.isEmpty ? ["*"] : row.apps
        // Any app is allowed here, but surprising: the rule goes to whichever
        // app is frontmost when the stroke lands on a non-AX surface.
        if context == .focused, apps.contains("*") {
            entry.report("`apps = [\"*\"]` dispatches to whichever app happens to be "
                         + "frontmost on a non-AX surface. Tighten `apps` to specific "
                         + "bundle ids for predictable targeting.", on: name)
        }
        return Rule(name: name,
                    pattern: pattern,
                    apps: apps,
                    icon: row.icon,
                    filterTitle: row.filterTitle,
                    filterShell: row.filterShell,
                    context: context,
                    action: action)
    }

    private static let focusedFallback = "focused-fallback"

    /// `[cast]` … `[cast.fire.decal]` — the order `configSpec` emits them.
    static var castSpecSections: [ConfigSchema.Section<Decoded>] {
        [
            .init("cast",
                  doc: "Cast trigger (button + drag draws a shape) + "
                     + "cast-wide effect intensity + theme.",
                  fields: [
                .button("button", \.button, default: .right,
                        doc: "Mouse button that arms a cast stroke."),
                .modifiers("modifiers", \.modifiers,
                           doc: "Keyboard modifiers held with the button; "
                              + "`[]` = none. Unknown names dropped."),
                .enumField("intensity", \.intensity, section: "cast",
                           domain: EffectIntensity.allCases.map(\.rawValue),
                           default: .normal,
                           doc: "Effect-magnitude multiplier spanning "
                              + "`[cast.overlay.cards]` + `[cast.fire.burst]`."),
                .theme("theme", \.theme,
                       doc: "Cast HUD theme (sill catalog + `neon` / "
                          + "`splatoon` engine themes); `random` picks one "
                          + "per launch; `\"\"` = native `system`."),
                .rejected("rule", "is gone. Rename each row to "
                          + "`[[cast.cursor.rule]]` (the window under the cursor) or "
                          + "`[[cast.focused.rule]]` (the frontmost app, over the "
                          + "Desktop / Dock / menu bar)."),
            ]),

            .init("cast.recognition",
                  doc: "Sample → direction tuning (recognition quality "
                     + "only; no visual output).",
                  fields: [
                .clampInt("min-stroke-px", \.minStrokePx, min: 4, max: 200,
                          default: 16,
                          doc: "Min displacement (px) before a new "
                             + "direction is emitted. Clamped 4..200."),
                .clampMs("max-segment-ms", \.maxSegmentMs, min: 100, max: 60000,
                         default: 0,
                         doc: "Max time (ms) one segment may take; `0` = no "
                            + "limit. Clamped 100..60000 when set."),
                .clampMs("cancel-reversals", \.cancelReversals, min: 1, max: 20,
                         default: 2,
                         doc: "180° reversals that abandon the stroke; `0` = "
                            + "off. Clamped 1..20 when set."),
                .clampMs("cancel-window-ms", \.cancelWindowMs, min: 100, max: 5000,
                         default: 500,
                         doc: "Speed gate (ms) for the scribble cancel; `0` "
                            + "= any speed. Clamped 100..5000 when set."),
            ]),

            .init("cast.overlay",
                  doc: "Cast-trail HUD toggle + blur + colour-cycle "
                     + "period (trail / badge / cards live in sub-blocks).",
                  fields: [
                .bool("enabled", \.overlayEnabled, default: true,
                      doc: "Draw the trail HUD. `false` skips the overlay "
                         + "window entirely (restart to re-enable)."),
                .bool("blur-enabled", \.overlayBlurEnabled, default: true,
                      doc: "Frosted blur under the HUD cards + badge."),
                .clampInt("color-cycle-ms", \.overlayColorCycleMs,
                          min: 100, max: 10000, default: 2000,
                          doc: "Cycle period (ms) for `rainbow` / `neon` "
                             + "colour modes. Clamped 100..10000."),
            ]),

            .init("cast.overlay.trail",
                  doc: "The trail line itself.",
                  fields: [
                .rawColor("color", \.trailColorRaw,
                          doc: "Match-colour. `\"\"` inherits the theme "
                             + "palette; named / hex / `rainbow` / `neon` / "
                             + "`splatoon`."),
                .rawColor("color-no-match", \.trailColorNoMatchRaw,
                          doc: "Colour while the shape can't reach any rule. "
                             + "`\"\"` inherits the theme palette."),
                .rawColor("color-outline", \.trailColorOutlineRaw,
                          doc: "Underlay / outline colour. `\"\"` inherits "
                             + "the theme palette (or = no outline)."),
                .clampInt("width", \.trailWidth, min: 1, max: 40, default: 3,
                          doc: "Stroke width (px). Clamped 1..40."),
                .enumField("style", \.trailStyle, section: "cast.overlay.trail",
                           domain: TrailStyle.allCases.map(\.rawValue),
                           default: .normal,
                           doc: "Line-shape preset (shape only — colour stays "
                              + "from `color`)."),
                .clampInt("final-hold-ms", \.trailFinalHoldMs,
                          min: 0, max: 2000, default: 400,
                          doc: "How long (ms) the trail lingers after a fire. "
                             + "Clamped 0..2000."),
                .bool("straighten-on-turn", \.trailStraightenOnTurn,
                      default: false,
                      doc: "Snap each completed segment onto its axis "
                         + "(diagram look)."),
            ]),

            .init("cast.overlay.badge",
                  doc: "Origin badge showing the target app's icon at the "
                     + "stroke start point.",
                  fields: [
                .bool("enabled", \.badgeEnabled, default: true),
                .clampInt("size", \.badgeSize, min: 32, max: 96, default: 56,
                          doc: "Badge size (px). Clamped 32..96."),
                .bool("anim-enabled", \.badgeAnimEnabled, default: true,
                      doc: "Scale-in pop when the badge first appears."),
            ]),

            .init("cast.overlay.cards",
                  doc: "Assist-card cosmetics + exit effects.",
                  fields: [
                .enumField("fire", \.cardsFire, section: "cast.overlay.cards",
                           domain: ExitEffect.allCases.map(\.rawValue), default: .off,
                           doc: "Animation when the firing card fires."),
                .enumField("cancel", \.cardsCancel, section: "cast.overlay.cards",
                           domain: ExitEffect.allCases.map(\.rawValue), default: .off,
                           doc: "Animation when a card becomes unreachable."),
                .enumField("armed", \.cardsArmed, section: "cast.overlay.cards",
                           domain: ArmedEffect.allCases.map(\.rawValue),
                           default: .off,
                           doc: "Continuous cue on the currently-armed card."),
                .linePets("line-pets", \.cardsLinePets,
                          doc: "Arcade pets walking the firing card's "
                             + "outline; `[]` = none."),
                .clampInt("font-size", \.cardsFontSize, min: 8, max: 32,
                          default: 13,
                          doc: "Card-text base font size (px). Clamped 8..32."),
                .bool("fires-app-icon", \.cardsFiresAppIcon, default: true,
                      doc: "Prepend the target-app icon to the firing card."),
            ]),

            .init("cast.overlay.no-match",
                  doc: "Banner shown while the in-progress gesture is off "
                     + "every reachable rule.",
                  fields: [
                .enumField("kind", \.noMatchKind, section: "cast.overlay.no-match",
                           domain: NoMatchBanner.allCases.map(\.rawValue),
                           default: .off,
                           doc: "Banner kind; `off` = no banner."),
            ]),

            .init("cast.fire.burst",
                  doc: "Fire-moment particle burst at the cursor.",
                  fields: [
                .enumField("kind", \.burstKind, section: "cast.fire.burst",
                           domain: TrailEndKind.allCases.map(\.rawValue),
                           default: .off,
                           doc: "Burst kind; `off` = no burst."),
                .rawColor("color", \.burstColorRaw,
                          doc: "Particle colour. `\"\"` / `\"trail\"` inherits "
                             + "the trail accent; `\"splatoon\"` = random ink; "
                             + "else named / hex."),
            ]),

            .init("cast.fire.decal",
                  doc: "Post-fire ink decal at the cursor.",
                  fields: [
                .enumField("kind", \.decalKind, section: "cast.fire.decal",
                           domain: DecalKind.allCases.map(\.rawValue),
                           default: .off,
                           doc: "Decal kind; `off` = no decal."),
                .clampInt("duration-ms", \.decalDurationMs, min: 0, max: 10000,
                          default: 3000,
                          doc: "How long the decal stays (ms); `0` = off. "
                             + "Clamped 0..10000."),
                .clampInt("size", \.decalSize, min: 10, max: 500, default: 60,
                          doc: "Decal footprint (px). Clamped 10..500."),
            ]),
        ]
    }

    /// `[[cast.cursor.rule]]`, then `[[cast.focused.rule]]`: the order the
    /// rules land in.
    static var castRuleSpecSections: [ConfigSchema.Section<Decoded>] {
        [
            castRules("cast.cursor.rule", .cursor,
                      doc: "Cursor-anchored gesture rule (fires only when the "
                         + "cursor-AX walk resolves a target)."),

            castRules("cast.focused.rule", .focused,
                      doc: "Frontmost-app fallback gesture rule (fires when the "
                         + "cursor sits on a non-AX surface — Desktop / Dock / "
                         + "menu bar)."),
        ]
    }

    private static func castRules(
        _ header: String, _ context: RuleContext, doc: String
    ) -> ConfigSchema.Section<Decoded> {
        .rows(header, \.rules, seed: RuleRow(),
              row: ConfigSchema.Table(doc: doc, fields: castRuleFields)) { row, entry in
            rule(row, context, &entry)
        }
    }

    private static var castRuleFields: [ConfigSchema.Field<RuleRow>] {
        [
            .string("name", \.name, doc: "Assist-card label (defaults to the pattern)."),
            .string("pattern", \.pattern,
                    doc: "Direction string from `L` / `U` / `R` / `D` "
                       + "(e.g. `\"DR\"`). Required."),
            .strings("apps", \.apps, default: ["*"],
                     doc: "Bundle-id globs; empty = `[\"*\"]` (any app)."),
            .string("icon", \.icon, default: "",
                    doc: "Optional card icon (SF: / emoji / path / app:)."),
            .string("filter-title", \.filterTitle, default: "",
                    doc: "Optional title-glob filter."),
            .string("filter-shell", \.filterShell, default: "",
                    doc: "Optional shell predicate (exit 0 fires)."),
            .rejected(focusedFallback, "is gone. Move this row to "
                      + "`[[cast.focused.rule]]` and delete the line."),
        ] + ActionRow.fields(
            \.action, typeDoc: "Action kind; pairs with the matching `action-*`.")
    }
}
