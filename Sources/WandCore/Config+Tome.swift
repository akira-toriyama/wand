// The `[tome]` half of the config surface: `parseTome` (panel knobs,
// dead-config + trigger-collision warnings), the standalone `--items`
// file parser, what an item row turns into, and the `configSpec`
// sections.

import ConfigSchema
import Foundation
import Palette
import Toml

extension WandConfig {
    /// Parse a TOML document containing `[[tome.cursor.item]]` entries
    /// (and optionally `[tome].layout`) — the schema `wand
    /// tome --open --items <PATH>` expects. The rows are the main
    /// config's own (`tomeItemSpecSections`). Throws `Toml.ParseError` when
    /// the file is not TOML; everything else wrong with it is a warning, so a
    /// client that screws up the file gets a diagnostic.
    ///
    /// The items file's `[tome].layout` declaration is what
    /// controls the visual orientation for this particular show-menu
    /// call — independent of `~/.config/wand/config.toml`'s
    /// `[tome].layout` (which only applies to the native middle-
    /// click trigger). Default `.list` when missing or unknown.
    public static func parseItems(_ text: String) throws -> TomeItemsFile {
        let tree = try Toml.parse(text)
        var d = Decoded()
        let found = itemsSpec.decode(tree, into: &d)
        warn(itemsSpec.validate(tree) + found)
        warnToolbarOnlyFields(items: d.items, layout: d.tomeLayout)
        return TomeItemsFile(layout: d.tomeLayout, items: d.items)
    }

    /// What an items file may hold: the part of `configSpec` it shares.
    private static var itemsSpec: ConfigSchema.Spec<Decoded> {
        ConfigSchema.Spec(
            title: "wand tome items file",
            sections: [.init("tome", fields: [tomeLayoutField, retiredItemField])]
                + tomeItemSpecSections)
    }

    /// `[tome]` and its sub-blocks + `[[tome.cursor.item]]`, ending in
    /// the trigger-collision check against `castTrigger` (declaration
    /// order wins: cast keeps the button, tome is demoted).
    static func parseTome(_ d: Decoded, castTrigger: Trigger) -> TomeSpec {
        // [tome.*] — middle-click (or other configured button) menu.
        // Tap not installed when `enabled = false` (default).
        let tomeEnabled = d.tomeEnabled
        let tomeButton = d.tomeButton
        let tomeMods = d.tomeModifiers
        let tomeLayout = d.tomeLayout
        let tomeTheme = d.tomeTheme

        // [tome.row] — per-row visual cosmetics.
        let tomeRow = TomeRowSpec(
            shortcutBadge: d.rowShortcutBadge,
            iconChip: d.rowIconChip,
            fontSize: d.rowFontSize)

        // [tome.animation]
        let tomeAnimOpen = d.animOpen
        let tomeAnimClose = d.animClose
        let tomeAnimation = TomeAnimationSpec(
            open: tomeAnimOpen, close: tomeAnimClose)

        // [tome.decoration] + [tome.decoration.border] — panel statics +
        // the border rim (the family block shape shared with facet/halo
        // [border] and perch [overlay.border]).
        let tomeDecorBorder = d.decorBorder
        let tomeDecoration = TomeDecorationSpec(
            border: tomeDecorBorder,
            cycleMs: d.decorCycleMs,
            borderWidth: d.decorBorderWidth,
            shadow: d.decorShadow,
            linePets: d.decorLinePets)

        // Warn when the user opted out of tome but still
        // configured non-default panel cosmetics — those only fire
        // when a panel actually opens, so they're dead config until
        // `[tome].enabled = true`. Default values stay silent;
        // the log lists exactly what's dead. Skipped when tome
        // is enabled — the collision check below handles demotion.
        if !tomeEnabled {
            var nonDefault: [String] = []
            if tomeAnimOpen != .off {
                nonDefault.append("[tome.animation].open = \"\(tomeAnimOpen.rawValue)\"")
            }
            if tomeAnimClose != .off {
                nonDefault.append("[tome.animation].close = \"\(tomeAnimClose.rawValue)\"")
            }
            if tomeDecorBorder != .off {
                nonDefault.append("[tome.decoration.border].effect = \"\(tomeDecorBorder.rawValue)\"")
            }
            if !nonDefault.isEmpty {
                ConfigWarnings.warn("\(nonDefault.joined(separator: ", "))"
                    + " is set but [tome].enabled = false — these"
                    + " knobs only fire when a tome panel actually"
                    + " opens. Either set [tome].enabled = true,"
                    + " or remove the offending lines.")
            }
        }

        warnToolbarOnlyFields(items: d.items, layout: tomeLayout)

        // Trigger collision detection.
        // Two trigger families sharing the same (button, modifiers)
        // would have their CGEventTaps fight over the same down
        // event. Declaration-order wins (gesture > tome > future
        // families); the loser is forced enabled = false. A different
        // button OR a non-empty modifier difference resolves it.
        let tomeTrigger = Trigger(button: tomeButton,
                                       modifiers: tomeMods)
        var effectiveTomeEnabled = tomeEnabled
        if tomeEnabled && tomeTrigger == castTrigger {
            ConfigWarnings.warn("[tome].button = \"\(tomeButton.rawValue)\""
                + " + modifiers=\(modifierList(tomeMods)) collides"
                + " with [cast] — [tome] disabled for this"
                + " session. Pick a distinct button, or add a"
                + " modifier (e.g. `modifiers = [\"ctrl\"]`) to one"
                + " side. (Declaration-order policy: gesture wins,"
                + " later families lose.)")
            effectiveTomeEnabled = false
        }

        let tome = TomeSpec(
            enabled: effectiveTomeEnabled,
            trigger: tomeTrigger,
            layout: tomeLayout,
            items: d.items,
            row: tomeRow,
            animation: tomeAnimation,
            decoration: tomeDecoration,
            theme: tomeTheme)
        return tome
    }

    /// Warn once per row when an item carries fields that only render
    /// in `[tome].layout = "list"`. Toolbar variants are short
    /// horizontal strips with no room for a section header, a 2nd-line
    /// subtitle, or a row separator — those fields parse cleanly but
    /// never appear, leaving dead config in the file.
    ///
    /// `shortcut-badge` at `[tome]` level is intentionally not
    /// surfaced here: it's a global default with a true/false value
    /// that doesn't change toolbar's behaviour either way, so warning
    /// about it would just add noise.
    private static func warnToolbarOnlyFields(items: [TomeItem],
                                               layout: TomeLayout) {
        guard layout != .list else { return }
        for item in items {
            var ignored: [String] = []
            if !item.header.isEmpty {
                ignored.append("`header = \"\(item.header)\"`")
            }
            if !item.subtitle.isEmpty {
                ignored.append("`subtitle = \"\(item.subtitle)\"`")
            }
            if item.separatorBefore {
                ignored.append("`separator-before = true`")
            }
            guard !ignored.isEmpty else { continue }
            ConfigWarnings.warn("tome.cursor.item \"\(item.name)\" — "
                + "\(ignored.joined(separator: ", ")) only apply to"
                + " `[tome].layout = \"list\"`. Current layout is"
                + " \"\(layout.rawValue)\", so these fields are"
                + " ignored.")
        }
    }

    /// Render a Modifier set as a stable, sorted, bracketed string
    /// for log lines — `[]` for empty, `["cmd", "shift"]` for two.
    /// Sort by rawValue so the same set always renders the same way
    /// (Swift's Set has no inherent order, and log diffability beats
    /// the natural-language order).
    private static func modifierList(_ mods: Set<Modifier>) -> String {
        if mods.isEmpty { return "[]" }
        let names = mods.map(\.rawValue).sorted()
            .map { "\"\($0)\"" }
            .joined(separator: ", ")
        return "[\(names)]"
    }

    /// A `[[tome.cursor.item]]` row as the file writes it.
    struct ItemRow {
        var name: String?
        var group: [String] = []
        var separatorBefore = false
        var apps = ["*"]
        var header = ""
        var subtitle = ""
        var icon = ""
        var tint = ""
        var tintColors: [String] = []
        var iconAnim = ""
        var filterTitle = ""
        var filterShell = ""
        var state = ""
        var dynamic = ""
        var action = ActionRow()
        /// The `template-action-*` keys. The verb may hold a `{line}`, so it
        /// has no domain here.
        var template = ActionRow()
        var templateName = "{line}"
        var templateIcon = ""
    }

    /// The menu entry a row makes, or nil to drop it.
    private static func item(
        _ row: ItemRow, _ entry: inout ConfigSchema.Entry
    ) -> TomeItem? {
        guard let name = row.name, !name.isEmpty else {
            entry.report("`name` is required (it's the menu label)")
            return nil
        }
        let action: Action
        let template: TomeTemplate?
        if row.dynamic.isEmpty {
            // Static item — need a regular action.
            template = nil
            guard let parsed = row.action.action else {
                entry.report(ActionRow.missing, on: name)
                return nil
            }
            action = parsed
        } else {
            // Dynamic producer — needs a template for children. The
            // parent's own `action` is unused (a sentinel keeps the
            // type total — `.shell("")` doubles as a no-op marker;
            // expansion paths never call it).
            //
            // Warn if the user also set action-* / state fields on
            // the parent: those rows parse cleanly but are silently
            // dropped because the dynamic branch renders the parent
            // as a folder (no action, no selectability), and the
            // dynamic-folder render path bypasses `renderItemLabel`
            // entirely (so `state = "on"` / `state = "shell:..."`
            // never produces a checkmark or runs the shell).
            //
            // A `[[cast.*.rule]]` drops on a bad action; the
            // dynamic-tome parent keeps working but tells the
            // user exactly which lines are dead.
            let stray = [
                "action-type", "action-keys", "action-verb",
                "action-cmd", "action-url", "state",
            ].filter { !(entry[$0]?.asString ?? "").isEmpty }
            if !stray.isEmpty {
                entry.report("`dynamic` is set, so the"
                    + " parent's own "
                    + "\(stray.joined(separator: " / "))"
                    + " is ignored (the row renders as a folder for"
                    + " the dynamic children, not as a selectable"
                    + " leaf). Remove these lines from this row to"
                    + " silence this warning.", on: name)
            }
            guard let parsed = childTemplate(row) else {
                entry.report("`dynamic` is set "
                             + "but no valid template-* fields found "
                             + "(need template-action-type + matching "
                             + "template-action-keys / template-action-verb / "
                             + "template-action-cmd / template-action-url)", on: name)
                return nil
            }
            template = parsed
            action = .shell("")  // unused for dynamic items
        }

        // `icon-anim` / `tint` / `tint-colors` only apply to SF
        // Symbol icons — the adapter's symbol-effect and palette
        // paths gate on the `SF:` prefix, so an emoji / file path /
        // `app:` icon (or no icon at all) silently ignores them.
        // Warn once per offending row so the dead config is visible
        // in the log. Default-empty fields stay silent.
        if !row.icon.hasPrefix("SF:") {
            var ignored: [String] = []
            if !row.iconAnim.isEmpty {
                ignored.append("icon-anim = \"\(row.iconAnim)\"")
            }
            if !row.tint.isEmpty {
                ignored.append("tint = \"\(row.tint)\"")
            }
            if !row.tintColors.isEmpty {
                ignored.append("tint-colors = "
                    + "[\(row.tintColors.map { "\"\($0)\"" }.joined(separator: ", "))]")
            }
            if !ignored.isEmpty {
                let iconDescription = row.icon.isEmpty
                    ? "no icon set"
                    : "a non-SF-Symbol icon (\"\(row.icon)\")"
                entry.report("\(ignored.joined(separator: ", ")) only apply"
                    + " to SF Symbol icons (icon = \"SF:...\")."
                    + " Current item has \(iconDescription), so"
                    + " these fields are ignored.", on: name)
            }
        }
        return TomeItem(
            name: name, group: row.group, separatorBefore: row.separatorBefore,
            apps: row.apps.isEmpty ? ["*"] : row.apps,
            header: row.header,
            subtitle: row.subtitle,
            icon: row.icon,
            tint: row.tint,
            tintColors: row.tintColors,
            iconAnim: row.iconAnim,
            filterTitle: row.filterTitle, filterShell: row.filterShell,
            state: row.state,
            dynamic: row.dynamic, template: template,
            action: action)
    }

    /// The `template-*` keys of a dynamic row — sibling of
    /// `ActionRow.action`, but the body stays a raw string: it may contain
    /// `{line}` placeholders that the adapter substitutes at expansion time.
    private static func childTemplate(_ row: ItemRow) -> TomeTemplate? {
        guard let kind = row.template.type.flatMap(TomeTemplate.Kind.init(rawValue:))
        else { return nil }
        let payload: String
        switch kind {
        case .key:   payload = row.template.keys ?? ""
        case .ax:
            let verb = (row.template.verb ?? "").lowercased()
            guard Action.axVerbs.contains(verb) || verb.contains("{line}")
            else { return nil }
            payload = verb
        case .shell: payload = row.template.cmd ?? ""
        case .url:   payload = row.template.url ?? ""
        }
        guard !payload.isEmpty else { return nil }
        return TomeTemplate(
            kind: kind,
            payload: payload,
            name: row.templateName.isEmpty ? "{line}" : row.templateName,
            icon: row.templateIcon)
    }

    /// `[tome]` … `[tome.decoration.border]` — the order `configSpec` emits them.
    static var tomeSpecSections: [ConfigSchema.Section<Decoded>] {
        [
            .init("tome",
                  doc: "Tome trigger (a button-press pops a contextual "
                     + "menu) + layout + theme.",
                  fields: [
                .bool("enabled", \.tomeEnabled, default: false,
                      doc: "Install the tome tap. `false` = no menu "
                         + "(restart to flip)."),
                .button("button", \.tomeButton, default: .middle,
                        doc: "Mouse button that pops the menu."),
                .modifiers("modifiers", \.tomeModifiers,
                           doc: "Modifiers held with the button; `[]` = none. "
                              + "Must differ from `[cast]` or the tome is "
                              + "demoted (collision)."),
                tomeLayoutField,
                .theme("theme", \.tomeTheme,
                       doc: "Tome panel theme (independent of `[cast].theme`); "
                          + "`\"\"` = native `system`."),
                retiredItemField,
            ]),

            .init("tome.row",
                  doc: "Per-row visual conventions applied to every item.",
                  fields: [
                .bool("shortcut-badge", \.rowShortcutBadge, default: true,
                      doc: "Auto `⌘W`-style glyph badge on `.list` key rows."),
                .bool("icon-chip", \.rowIconChip, default: true,
                      doc: "Rounded chip behind emoji / text-glyph icons."),
                .clampInt("font-size", \.rowFontSize, min: 11, max: 32,
                          default: 13,
                          doc: "Title font size (px); drives row height. "
                             + "Clamped 11..32."),
            ]),

            .init("tome.animation",
                  doc: "Panel open / close transitions.",
                  fields: [
                .enumField("open", \.animOpen, section: "tome.animation",
                           domain: TomeOpenAnim.allCases.map(\.rawValue),
                           default: .off, doc: "Open animation; `off` = instant."),
                .enumField("close", \.animClose, section: "tome.animation",
                           domain: TomeCloseAnim.allCases.map(\.rawValue),
                           default: .off, doc: "Close animation; `off` = instant."),
            ]),

            .init("tome.decoration",
                  doc: "Static panel decoration (shadow + line-pets); the "
                     + "border rim is its own sub-block.",
                  fields: [
                .bool("shadow", \.decorShadow, default: false,
                      doc: "macOS window drop shadow under the panel."),
                .linePets("line-pets", \.decorLinePets,
                          doc: "Arcade pets walking the panel outline; "
                             + "`[]` = none."),
            ]),

            .init("tome.decoration.border",
                  doc: "Decorative border rim (effect / width / cycle).",
                  fields: [
                .enumField("effect", \.decorBorder,
                           section: "tome.decoration.border",
                           domain: TomeBorder.allCases.map(\.rawValue),
                           default: .off,
                           doc: "Border decoration; `off` = no rim."),
                .clampInt("color-cycle-ms", \.decorCycleMs, min: 500, max: 10000,
                          default: 4000,
                          doc: "Cycle period (ms) for the `rainbow` outline. "
                             + "Clamped 500..10000."),
                .clampInt("width", \.decorBorderWidth, min: 1, max: 10,
                          default: 2,
                          doc: "Border stroke width (px). Clamped 1..10."),
            ]),
        ]
    }

    /// Shared with an items file, which reports through `validate` alone.
    private static var tomeLayoutField: ConfigSchema.Field<Decoded> {
        .enumeration("layout", \.tomeLayout, default: .list,
                     doc: "Panel orientation for the native trigger.")
    }

    private static var retiredItemField: ConfigSchema.Field<Decoded> {
        .rejected("item", "is gone. Rename each row to `[[tome.cursor.item]]`.")
    }

    /// `[[tome.cursor.item]]`, in the main config and in an items file.
    static var tomeItemSpecSections: [ConfigSchema.Section<Decoded>] {
        [
            .rows("tome.cursor.item", \.items, seed: ItemRow(),
                  row: ConfigSchema.Table(doc: "One tome menu row.", fields: tomeItemFields),
                  finish: item),
        ]
    }

    /// The static-action, dynamic-producer, and presentation fields.
    private static var tomeItemFields: [ConfigSchema.Field<ItemRow>] {
        [
            .string("name", \.name, doc: "Menu label (required)."),
            .strings("group", \.group, default: [],
                     doc: "Parent submenu path; empty = top level."),
            .bool("separator-before", \.separatorBefore, default: false,
                  doc: "Draw a separator above this row."),
            .strings("apps", \.apps, default: ["*"],
                     doc: "Bundle-id globs; empty = `[\"*\"]`."),
            .string("header", \.header, default: "",
                    doc: "Section header (`.list` layout only)."),
            .string("subtitle", \.subtitle, default: "",
                    doc: "Second line under the name (`.list` layout only)."),
            .string("icon", \.icon, default: "",
                    doc: "Icon spec (SF: / emoji / path / app:)."),
            .string("tint", \.tint, default: "",
                    doc: "SF Symbol tint colour (named / hex)."),
            .strings("tint-colors", \.tintColors, default: [],
                     doc: "SF Symbol multi-colour palette."),
            .string("icon-anim", \.iconAnim, default: "",
                    doc: "SF Symbol hover animation (`bounce` / `pulse`)."),
            .string("filter-title", \.filterTitle, default: "", doc: "Title-glob filter."),
            .string("filter-shell", \.filterShell, default: "",
                    doc: "Shell predicate (exit 0 keeps)."),
            .string("state", \.state, default: "",
                    doc: "Checkmark spec (`on` / `off` / `mixed` / "
                       + "`shell:<cmd>`)."),
            .string("dynamic", \.dynamic, default: "",
                    doc: "Shell command whose stdout lines become child "
                       + "rows (folder producer)."),
        ] + ActionRow.fields(\.action, typeDoc: "Static-row action kind.") + [
            .string("template-action-type", \.template.type, domain: ActionRow.types,
                    doc: "Child-row action kind for a `dynamic` item."),
            .string("template-action-keys", \.template.keys),
            .string("template-action-verb", \.template.verb),
            .string("template-action-cmd", \.template.cmd),
            .string("template-action-url", \.template.url),
            .string("template-name", \.templateName, default: "{line}",
                    doc: "Child label template ({line})."),
            .string("template-icon", \.templateIcon, default: "",
                    doc: "Child icon template ({line})."),
        ]
    }
}
