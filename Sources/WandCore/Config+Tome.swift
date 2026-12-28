// The `[tome]` half of the config surface: the `configSpec` sections, what
// an item row turns into, what wand says about `[tome]` keys that have no
// effect, and the standalone items file of `tome --open`.

import ConfigSchema
import Palette

extension WandConfig {
    /// Turn the tome off when it wants the trigger of the cast, and say which
    /// keys have no effect.
    mutating func settleTome() -> [String] {
        var notes = unshownFields(of: tome.items, in: tome.layout)
        if tome.enabled, tome.trigger == trigger {
            // Two event taps on one trigger would fight over the same down.
            tome.enabled = false
            notes.append("[tome] has the button and the modifiers of [cast] "
                + "(\"\(trigger.button.rawValue)\" + "
                + "\(trigger.modifierList.map(\.rawValue))), so it is disabled. "
                + "Pick another button, or add a modifier to one of them "
                + "(e.g. `modifiers = [\"ctrl\"]`).")
        } else if !tome.enabled {
            let dead = [
                ("[tome.animation].open", tome.animation.open.rawValue),
                ("[tome.animation].close", tome.animation.close.rawValue),
                ("[tome.decoration.border].effect", tome.decoration.border.rawValue),
            ].filter { $1 != "off" }
            if !dead.isEmpty {
                notes.append(dead.map { "\($0) = \"\($1)\"" }.joined(separator: ", ")
                    + " has no effect while [tome].enabled = false: no panel opens.")
            }
        }
        return notes
    }

    /// A `[[tome.cursor.item]]` row as the file writes it.
    struct ItemRow {
        var name = ""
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
        let action: Action
        let template: TomeTemplate?
        if row.dynamic.isEmpty {
            // Static item — need a regular action.
            template = nil
            guard let parsed = row.action.action else {
                return entry.drop(ActionRow.missing, on: row.name)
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
            // dynamic-folder render path ignores `state`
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
                    + " silence this warning.", on: row.name)
            }
            guard let parsed = childTemplate(row) else {
                return entry.drop("`dynamic` is set but no valid template-* fields "
                    + "found (need template-action-type + matching "
                    + "template-action-keys / template-action-verb / "
                    + "template-action-cmd / template-action-url)", on: row.name)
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
                    + " these fields are ignored.", on: row.name)
            }
        }
        return TomeItem(
            name: row.name, group: row.group, separatorBefore: row.separatorBefore,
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
    static func tomeSections(_ seed: TomeSpec) -> [ConfigSchema.Section<WandConfig>] {
        [
            .init("tome",
                  doc: "Tome trigger (a button-press pops a contextual "
                     + "menu) + layout + theme.",
                  fields: [
                .bool("enabled", \.tome.enabled,
                    default: seed.enabled,
                    doc: "Install the tome tap. `false` = no menu "
                       + "(restart to flip)."),
                .enumeration("button", \.tome.trigger.button,
                    default: seed.trigger.button,
                    doc: "Mouse button that pops the menu."),
                .enumerations("modifiers", \.tome.trigger.modifierList,
                    default: seed.trigger.modifierList,
                    doc: "Modifiers held with the button; `[]` = none. "
                       + "Must differ from `[cast]` or the tome is "
                       + "demoted (collision)."),
                layoutField(\.tome.layout, default: seed.layout),
                .theme(\.tome.theme,
                    default: seed.theme,
                    doc: "Tome panel theme (independent of `[cast].theme`); "
                       + "`\"\"` = native `system`."),
            ]),

            .init("tome.row",
                  doc: "Per-row visual conventions applied to every item.",
                  fields: [
                .bool("shortcut-badge", \.tome.row.shortcutBadge,
                    default: seed.row.shortcutBadge,
                    doc: "Auto `⌘W`-style glyph badge on `.list` key rows."),
                .bool("icon-chip", \.tome.row.iconChip,
                    default: seed.row.iconChip,
                    doc: "Rounded chip behind emoji / text-glyph icons."),
                .int("font-size", \.tome.row.fontSize,
                    min: 11, max: 32, default: seed.row.fontSize,
                    doc: "Title font size (px); drives row height. "
                       + "Clamped 11..32."),
            ]),

            .init("tome.animation",
                  doc: "Panel open / close transitions.",
                  fields: [
                .enumeration("open", \.tome.animation.open,
                    default: seed.animation.open,
                    doc: "Open animation; `off` = instant."),
                .enumeration("close", \.tome.animation.close,
                    default: seed.animation.close,
                    doc: "Close animation; `off` = instant."),
            ]),

            .init("tome.decoration",
                  doc: "Static panel decoration (shadow + line-pets); the "
                     + "border rim is its own sub-block.",
                  fields: [
                .bool("shadow", \.tome.decoration.shadow,
                    default: seed.decoration.shadow,
                    doc: "macOS window drop shadow under the panel."),
                .enumerations("line-pets", \.tome.decoration.linePets,
                    default: seed.decoration.linePets,
                    doc: "Arcade pets walking the panel outline; "
                       + "`[]` = none."),
            ]),

            .init("tome.decoration.border",
                  doc: "Decorative border rim (effect / width / cycle).",
                  fields: [
                .enumeration("effect", \.tome.decoration.border,
                    default: seed.decoration.border,
                    doc: "Border decoration; `off` = no rim."),
                .int("color-cycle-ms", \.tome.decoration.cycleMs,
                    min: 500, max: 10000, default: seed.decoration.cycleMs,
                    doc: "Cycle period (ms) for the `rainbow` outline. "
                       + "Clamped 500..10000."),
                .int("width", \.tome.decoration.borderWidth,
                    min: 1, max: 10, default: seed.decoration.borderWidth,
                    doc: "Border stroke width (px). Clamped 1..10."),
            ]),
        ]
    }

    // What an items file shares with the main config.

    static func layoutField<Root>(
        _ path: WritableKeyPath<Root, TomeLayout>, default def: TomeLayout
    ) -> ConfigSchema.Field<Root> {
        .enumeration("layout", path, default: def,
                     doc: "Panel orientation for the native trigger.")
    }

    static func itemRows<Root>(
        _ path: WritableKeyPath<Root, [TomeItem]>
    ) -> ConfigSchema.Section<Root> {
        .rows("tome.cursor.item", path, seed: ItemRow(),
              row: ConfigSchema.Table(doc: "One tome menu row.", fields: tomeItemFields),
              finish: item)
    }

    /// The static-action, dynamic-producer, and presentation fields.
    private static var tomeItemFields: [ConfigSchema.Field<ItemRow>] {
        [
            .string("name", \.name, default: "", doc: "Menu label (required).",
                    parse: { $0.isEmpty ? nil : $0 })
                .required()
                .hint { _ in "the menu shows it. The item is dropped" },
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

/// What `tome --open` and `tome --validate` read: `[[tome.cursor.item]]` rows
/// like those of the main config, and the `[tome].layout` of this one panel.
/// The layout in config.toml is for the native trigger only.
public struct LoadedItems: Sendable {
    /// Nil when the file gives no item, and then `messages` says why.
    public let file: TomeItemsFile?
    /// One line for each thing the user should know.
    public let messages: [String]

    public init(path: String) {
        self.init(Self.file(at: path).load())
    }

    init(_ load: ConfigLoad<TomeItemsFile>) {
        guard load.status != .missing else {
            file = nil
            messages = ["no file at \(load.path)"]
            return
        }
        guard let file = load.root, !file.items.isEmpty else {
            self.file = nil
            let empty = "no `[[tome.cursor.item]]` row that can be used in \(load.path)"
            messages = (load.root == nil ? [] : [empty]) + load.messages
            return
        }
        self.file = file
        messages = load.messages + unshownFields(of: file.items, in: file.layout)
    }

    static func file(at path: String) -> ConfigFile<TomeItemsFile> {
        let seed = TomeItemsFile()
        return ConfigFile(path, seed: seed, spec: ConfigSchema.Spec(
            title: "wand tome items file",
            sections: [
                .init("tome", fields: [WandConfig.layoutField(\.layout, default: seed.layout)]),
                WandConfig.itemRows(\.items),
            ]))
    }
}

/// One line for each item with fields that only `layout = "list"` shows: a
/// toolbar has no room for a header, a second line or a separator.
private func unshownFields(of items: [TomeItem], in layout: TomeLayout) -> [String] {
    guard layout != .list else { return [] }
    return items.compactMap { item in
        var fields: [String] = []
        if !item.header.isEmpty { fields.append("`header`") }
        if !item.subtitle.isEmpty { fields.append("`subtitle`") }
        if item.separatorBefore { fields.append("`separator-before`") }
        guard !fields.isEmpty else { return nil }
        return "tome.cursor.item \"\(item.name)\" — \(fields.joined(separator: ", ")) "
            + "only shows with [tome].layout = \"list\", and the layout is "
            + "\"\(layout.rawValue)\"."
    }
}
