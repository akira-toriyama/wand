// The `[cast]` half of the config surface: the `configSpec` sections, and
// what a row of the two rule arrays turns into. The `action-*` keys of a row
// (`ActionRow`) are in Config.swift, shared with tome.

import ConfigSchema
import Gesture
import Palette

extension WandConfig {
    /// A `[[cast.*.rule]]` row as the file writes it.
    struct RuleRow {
        var name: String?
        var pattern = ""
        var apps = ["*"]
        var icon = ""
        var filterTitle = ""
        var filterShell = ""
        var action = ActionRow()
    }

    /// The rule a row makes, or nil to drop it. The row's header is its
    /// activation context. A row whose pattern cannot be drawn does not get
    /// here.
    private static func rule(
        _ row: RuleRow, _ context: RuleContext, _ entry: inout ConfigSchema.Entry
    ) -> Rule? {
        guard let action = row.action.action else {
            return entry.drop(ActionRow.missing, on: row.name)
        }
        let name = row.name.flatMap { $0.isEmpty ? nil : $0 } ?? row.pattern
        let apps = row.apps.isEmpty ? ["*"] : row.apps
        // Any app is allowed here, but surprising: the rule goes to whichever
        // app is frontmost when the stroke lands on a non-AX surface.
        if context == .focused, apps.contains("*") {
            entry.report("`apps = [\"*\"]` dispatches to whichever app happens to be "
                         + "frontmost on a non-AX surface. Tighten `apps` to specific "
                         + "bundle ids for predictable targeting.", on: name)
        }
        return Rule(name: name,
                    pattern: row.pattern,
                    apps: apps,
                    icon: row.icon,
                    filterTitle: row.filterTitle,
                    filterShell: row.filterShell,
                    context: context,
                    action: action)
    }

    /// `[cast]` … `[cast.fire.decal]` — the order `configSpec` emits them.
    static func castSections(_ seed: WandConfig) -> [ConfigSchema.Section<WandConfig>] {
        [
            .init("cast",
                  doc: "Cast trigger (button + drag draws a shape) + "
                     + "cast-wide effect intensity + theme.",
                  fields: [
                .enumeration("button", \.trigger.button,
                    default: seed.trigger.button,
                    doc: "Mouse button that arms a cast stroke."),
                .enumerations("modifiers", \.trigger.modifierList,
                    default: seed.trigger.modifierList,
                    doc: "Keyboard modifiers held with the button; "
                       + "`[]` = none. Unknown names dropped."),
                .enumeration("intensity", \.intensity,
                    default: seed.intensity,
                    doc: "Effect-magnitude multiplier spanning "
                       + "`[cast.overlay.cards]` + `[cast.fire.burst]`."),
                .theme(\.theme,
                    default: seed.theme,
                    doc: "Cast HUD theme (sill catalog + `neon` / "
                       + "`splatoon` engine themes); `random` picks one "
                       + "each time this file is read; `\"\"` = native "
                       + "`system`."),
            ]),

            .init("cast.recognition",
                  doc: "Sample → direction tuning (recognition quality "
                     + "only; no visual output).",
                  fields: [
                .int("min-stroke-px", \.recognition[.minStrokePx],
                    min: 4, max: 200, default: seed.recognition[.minStrokePx],
                    doc: "Min displacement (px) before a new "
                       + "direction is emitted. Clamped 4..200."),
                .int("max-segment-ms", \.recognition[.maxSegmentMs],
                    min: 0, max: 60000, default: seed.recognition[.maxSegmentMs],
                    doc: "Max time (ms) one segment may take; `0` = no "
                       + "limit. Clamped 100..60000 when set."),
                .int("cancel-reversals", \.recognition[.cancelReversals],
                    min: 0, max: 20, default: seed.recognition[.cancelReversals],
                    doc: "180° reversals that abandon the stroke; `0` = "
                       + "off. Clamped 1..20 when set."),
                .int("cancel-window-ms", \.recognition[.cancelWindowMs],
                    min: 0, max: 5000, default: seed.recognition[.cancelWindowMs],
                    doc: "Speed gate (ms) for the scribble cancel; `0` "
                       + "= any speed. Clamped 100..5000 when set."),
            ]),

            .init("cast.overlay",
                  doc: "Cast-trail HUD toggle + blur + colour-cycle "
                     + "period (trail / badge / cards live in sub-blocks).",
                  fields: [
                .bool("enabled", \.overlay.enabled,
                    default: seed.overlay.enabled,
                    doc: "Draw the trail HUD. `false` skips the overlay "
                       + "window entirely (restart to re-enable)."),
                .bool("blur-enabled", \.overlay.blurEnabled,
                    default: seed.overlay.blurEnabled,
                    doc: "Frosted blur under the HUD cards + badge."),
                .int("color-cycle-ms", \.overlay.colorCycleMs,
                    min: 100, max: 10000, default: seed.overlay.colorCycleMs,
                    doc: "Cycle period (ms) for `rainbow` / `neon` "
                       + "colour modes. Clamped 100..10000."),
            ]),

            .init("cast.overlay.trail",
                  doc: "The trail line itself.",
                  fields: [
                .string("color", \.overlay.trail.color,
                    default: seed.overlay.trail.color,
                    doc: "Match-colour. `\"\"` inherits the theme "
                       + "palette; named / hex / `rainbow` / `neon` / "
                       + "`splatoon`."),
                .string("color-no-match", \.overlay.trail.colorNoMatch,
                    default: seed.overlay.trail.colorNoMatch,
                    doc: "Colour while the shape can't reach any rule. "
                       + "`\"\"` inherits the theme palette."),
                .string("color-outline", \.overlay.trail.colorOutline,
                    default: seed.overlay.trail.colorOutline,
                    doc: "Underlay / outline colour. `\"\"` inherits "
                       + "the theme palette (or = no outline)."),
                .int("width", \.overlay.trail.width,
                    min: 1, max: 40, default: seed.overlay.trail.width,
                    doc: "Stroke width (px). Clamped 1..40."),
                .enumeration("style", \.overlay.trail.style,
                    default: seed.overlay.trail.style,
                    doc: "Line-shape preset (shape only — colour stays "
                       + "from `color`)."),
                .int("final-hold-ms", \.overlay.trail.finalHoldMs,
                    min: 0, max: 2000, default: seed.overlay.trail.finalHoldMs,
                    doc: "How long (ms) the trail lingers after a fire. "
                       + "Clamped 0..2000."),
                .bool("straighten-on-turn", \.overlay.trail.straightenOnTurn,
                    default: seed.overlay.trail.straightenOnTurn,
                    doc: "Snap each completed segment onto its axis "
                       + "(diagram look)."),
            ]),

            .init("cast.overlay.badge",
                  doc: "Origin badge showing the target app's icon at the "
                     + "stroke start point.",
                  fields: [
                .bool("enabled", \.overlay.badge.enabled,
                    default: seed.overlay.badge.enabled),
                .int("size", \.overlay.badge.size,
                    min: 32, max: 96, default: seed.overlay.badge.size,
                    doc: "Badge size (px). Clamped 32..96."),
                .bool("anim-enabled", \.overlay.badge.animEnabled,
                    default: seed.overlay.badge.animEnabled,
                    doc: "Scale-in pop when the badge first appears."),
            ]),

            .init("cast.overlay.cards",
                  doc: "Assist-card cosmetics + exit effects.",
                  fields: [
                .enumeration("fire", \.overlay.cards.fire,
                    default: seed.overlay.cards.fire,
                    doc: "Animation when the firing card fires."),
                .enumeration("cancel", \.overlay.cards.cancel,
                    default: seed.overlay.cards.cancel,
                    doc: "Animation when a card becomes unreachable."),
                .enumeration("armed", \.overlay.cards.armed,
                    default: seed.overlay.cards.armed,
                    doc: "Continuous cue on the currently-armed card."),
                .enumerations("line-pets", \.overlay.cards.linePets,
                    default: seed.overlay.cards.linePets,
                    doc: "Arcade pets walking the firing card's "
                       + "outline; `[]` = none."),
                .int("font-size", \.overlay.cards.fontSize,
                    min: 8, max: 32, default: seed.overlay.cards.fontSize,
                    doc: "Card-text base font size (px). Clamped 8..32."),
                .bool("fires-app-icon", \.overlay.cards.firesAppIcon,
                    default: seed.overlay.cards.firesAppIcon,
                    doc: "Prepend the target-app icon to the firing card."),
            ]),

            .init("cast.overlay.no-match",
                  doc: "Banner shown while the in-progress gesture is off "
                     + "every reachable rule.",
                  fields: [
                .enumeration("kind", \.overlay.noMatch.kind,
                    default: seed.overlay.noMatch.kind,
                    doc: "Banner kind; `off` = no banner."),
            ]),

            .init("cast.fire.burst",
                  doc: "Fire-moment particle burst at the cursor.",
                  fields: [
                .enumeration("kind", \.fire.burst.kind,
                    default: seed.fire.burst.kind,
                    doc: "Burst kind; `off` = no burst."),
                .string("color", \.fire.burst.color,
                    default: seed.fire.burst.color,
                    doc: "Particle colour. `\"\"` / `\"trail\"` inherits "
                       + "the trail accent; `\"splatoon\"` = random ink; "
                       + "else named / hex."),
            ]),

            .init("cast.fire.decal",
                  doc: "Post-fire ink decal at the cursor.",
                  fields: [
                .enumeration("kind", \.fire.decal.kind,
                    default: seed.fire.decal.kind,
                    doc: "Decal kind; `off` = no decal."),
                .int("duration-ms", \.fire.decal.durationMs,
                    min: 0, max: 10000, default: seed.fire.decal.durationMs,
                    doc: "How long the decal stays (ms); `0` = off. "
                       + "Clamped 0..10000."),
                .int("size", \.fire.decal.size,
                    min: 10, max: 500, default: seed.fire.decal.size,
                    doc: "Decal footprint (px). Clamped 10..500."),
            ]),
        ]
    }

    /// `[[cast.cursor.rule]]`, then `[[cast.focused.rule]]`: the order the
    /// rules land in.
    static var ruleSections: [ConfigSchema.Section<WandConfig>] {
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
    ) -> ConfigSchema.Section<WandConfig> {
        .rows(header, \.rules, seed: RuleRow(),
              row: ConfigSchema.Table(doc: doc, fields: castRuleFields)) { row, entry in
            rule(row, context, &entry)
        }
    }

    private static var castRuleFields: [ConfigSchema.Field<RuleRow>] {
        [
            .string("name", \.name, doc: "Assist-card label (defaults to the pattern)."),
            .string("pattern", \.pattern, default: "",
                    doc: "Direction string from `L` / `U` / `R` / `D` "
                       + "(e.g. `\"DR\"`). Required.",
                    parse: { Recognition.patternIssue($0) == nil ? $0 : nil })
                .required()
                .hint { Recognition.patternIssue($0).map { "\($0). The rule is dropped" } },
            .strings("apps", \.apps, default: ["*"],
                     doc: "Bundle-id globs; empty = `[\"*\"]` (any app)."),
            .string("icon", \.icon, default: "",
                    doc: "Optional card icon (SF: / emoji / path / app:)."),
            .string("filter-title", \.filterTitle, default: "",
                    doc: "Optional title-glob filter."),
            .string("filter-shell", \.filterShell, default: "",
                    doc: "Optional shell predicate (exit 0 fires)."),
        ] + ActionRow.fields(
            \.action, typeDoc: "Action kind; pairs with the matching `action-*`.")
    }
}
