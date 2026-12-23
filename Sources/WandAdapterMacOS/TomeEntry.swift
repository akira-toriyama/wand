// The rows of one tome level, before any view: what each entry shows, and the
// list around them with its header, section headers and separators.

import AppKit
import ListCore
import Palette
import ThemeKit     // TrailingAccessory
import ThemeKitUI
import WandCore

/// The identity of a row. An entry is found again by its name
/// (`PanelNode.orderID`), so a row keeps its identity through a DnD sort and
/// a delete; two entries of one name count up, as neither edit tells them
/// apart. The decorations around an entry borrow its identity.
struct TomeRowID: Hashable, Sendable {
    enum Part { case entry, separator, section, header, headerRule }
    var part: Part = .entry
    var node = ""
    var twin = 0

    var isEntry: Bool { part == .entry }

    static func entries(of nodes: [PanelNode]) -> [TomeRowID] {
        var seen: [String: Int] = [:]
        return nodes.map { node in
            let name = node.orderID ?? ""
            defer { seen[name, default: 0] += 1 }
            return TomeRowID(node: name, twin: seen[name, default: 0])
        }
    }

    /// The entries of `rows` with `source` moved to the gap above `target`
    /// (nil: below the last row). nil when nothing moves. A gap above a
    /// separator or a section header is the gap above their entry: they belong
    /// to it, and the next entry down gets them.
    static func entries(of rows: [TomeRowID], moving source: TomeRowID,
                        above target: TomeRowID?) -> [TomeRowID]? {
        let entries = rows.filter(\.isEntry)
        let next = target.flatMap { target in
            rows.drop { $0 != target }.first(where: \.isEntry)
        }
        guard entries.contains(source), next != source else { return nil }
        var moved = entries.filter { $0 != source }
        moved.insert(source, at: next.flatMap(moved.firstIndex) ?? moved.endIndex)
        return moved == entries ? nil : moved
    }
}

/// App-header data flowed into the root panel.
struct HeaderSpec {
    let name: String
    let icon: NSImage?
}

/// One entry of a level. Built once per opened level: `state = "shell:…"`
/// runs a command.
@MainActor
struct TomeEntry {
    enum Kind {
        case leaf(TomeItem)
        /// Opens a child panel on hover.
        case folder(name: String, children: [PanelNode])
        /// Opens a child panel on hover; its rows are made at that time, by
        /// `PanelLayout.expandDynamic`.
        case dynamic(TomeItem)
        /// An expansion without a result, "(no items)".
        case placeholder
    }

    let id: TomeRowID
    let kind: Kind
    let label: String
    let subtitle: String
    /// The keys of a `key` action, for the eye only: wand does not listen to them.
    let shortcut: String
    let section: String
    let separatorBefore: Bool
    let iconSpec: String
    let iconEffect: ListIconEffect?
    /// This entry's own accent; nil for the theme's.
    let ink: HexColor?
    /// The icon as `IconResolver` has it now. A web icon that is not cached is a
    /// placeholder until `resolveIcon` runs again.
    private(set) var icon: NSImage?

    private let tint: String
    private let tintColors: [String]
    private let look: TomeLook

    init(_ node: PanelNode, id: TomeRowID, layout: TomeLayout, look: TomeLook) {
        self.id = id
        self.look = look
        ink = look.rollsInk ? HexColor(Inks.randomSplatoon()) : nil
        let name: String
        let item: TomeItem?
        switch node {
        case .item(let i):
            (name, item) = (i.name, i)
            kind = i.dynamic.isEmpty ? .leaf(i) : .dynamic(i)
        case .folder(let folder, let children):
            (name, item) = (folder, nil)
            kind = .folder(name: folder, children: children)
        case .placeholder(let text):
            (name, item) = (text, nil)
            kind = .placeholder
        }
        label = [item.flatMap { PanelLayout.stateMark($0.state) }, name]
            .compactMap(\.self).joined(separator: " ")
        // The toolbars have no room for a second line, a badge or a band.
        subtitle = layout == .list ? item?.subtitle ?? "" : ""
        section = layout == .list ? item?.header ?? "" : ""
        separatorBefore = layout == .list && item?.separatorBefore == true
        if case .key(let keys)? = item?.action, item?.dynamic.isEmpty == true,
           layout == .list, look.shortcutBadge {
            shortcut = KeyCombo.format(keys) ?? ""
        } else {
            shortcut = ""
        }
        let declared = item?.icon ?? ""
        // A button without an icon would be a blank square.
        iconSpec = declared.isEmpty && layout.isHorizontal
            ? String(name.prefix(2)) : declared
        iconEffect = item.flatMap(Self.iconEffect)
        tint = item?.tint ?? ""
        tintColors = item?.tintColors ?? []
        resolveIcon()
    }

    mutating func resolveIcon() {
        icon = iconSpec.isEmpty ? nil : IconResolver.resolve(
            iconSpec, fontSize: look.fontSize,
            tint: tint, tintColors: tintColors, iconChip: look.iconChip)
    }

    /// `icon-anim` is for SF Symbols; the config says so when it is set on
    /// another icon.
    private static func iconEffect(of item: TomeItem) -> ListIconEffect? {
        guard !item.iconAnim.isEmpty, item.icon.hasPrefix("SF:") else { return nil }
        let effect = ListIconEffect(rawValue: item.iconAnim.lowercased())
        if effect == nil {
            log.line("tome-panel: unknown icon-anim \"\(item.iconAnim)\" "
                     + "(supported: bounce, pulse) — skipped")
        }
        return effect
    }

    var isInteractive: Bool {
        if case .placeholder = kind { return false }
        return true
    }

    // MARK: - In a list

    var listItem: ListItem<TomeRowID> {
        let trailing: TrailingAccessory = switch kind {
        case .folder, .dynamic: .chevron
        case .leaf where !shortcut.isEmpty: .shortcut(shortcut)
        case .leaf, .placeholder: .none
        }
        return ListItem(id: id, image: icon.map { Self.listImage($0, look: look) },
                        primary: label,
                        secondary: subtitle.isEmpty ? nil : subtitle,
                        trailing: trailing, isDisabled: !isInteractive)
            .accented(ink)
            .animatingIcon(iconEffect)
    }

    /// The list draws a template image a size smaller than one with colors of
    /// its own. The icons of one tome are of one size, so give the latter a rim.
    private static func listImage(_ icon: NSImage, look: TomeLook) -> NSImage {
        icon.isTemplate ? icon : IconResolver.framed(
            icon, side: IconResolver.pt(forFontSize: look.fontSize),
            box: look.listStyle.metrics.imageBox)
    }

    /// `entries` as list rows: a header with the target app on top, a section
    /// header where the `header` of the entries changes (an entry without one
    /// stays in the section above it), and the separators.
    static func listItems(_ entries: [TomeEntry], header: HeaderSpec?,
                          look: TomeLook) -> [ListItem<TomeRowID>] {
        var items: [ListItem<TomeRowID>] = []
        if let header {
            items.append(ListItem(id: TomeRowID(part: .header),
                                  image: header.icon.map { listImage($0, look: look) },
                                  primary: header.name, isDisabled: true))
            items.append(ListItem(id: TomeRowID(part: .headerRule), primary: "",
                                  kind: .separator))
        }
        var section = ""
        for entry in entries {
            var id = entry.id
            if !entry.section.isEmpty, entry.section != section {
                section = entry.section
                id.part = .section
                items.append(ListItem(id: id, primary: section, kind: .sectionHeader()))
            }
            if entry.separatorBefore, !items.isEmpty {
                id.part = .separator
                items.append(ListItem(id: id, primary: "", kind: .separator))
            }
            items.append(entry.listItem)
        }
        return items
    }
}
