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
    var isSeparator: Bool { part == .separator || part == .headerRule }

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
        // Not on a `dynamic` entry: the config says that its `state` is ignored.
        let mark = item.flatMap { $0.dynamic.isEmpty ? PanelLayout.stateMark($0.state) : nil }
        label = [mark, name].compactMap(\.self).joined(separator: " ")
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

    /// `isLit`: the pointer is on the row.
    func listItem(isLit: Bool) -> ListItem<TomeRowID> {
        let fill = ink.map { NSColor($0) } ?? look.accent
        let onFill = look.accentText(on: fill, isInk: ink != nil)
        // The list adds the ink of a mark to the blur. On the fill, where
        // nothing is added, a mark brings its color with it.
        let color = isLit ? onFill : nil
        let (trailing, markInk): (TrailingAccessory, NSColor) = switch kind {
        case .folder, .dynamic: (.custom(chevron(color)), .secondaryLabelColor)
        case .leaf where !shortcut.isEmpty:
            (.custom(shortcutMark(color?.withAlphaComponent(0.85))), .tertiaryLabelColor)
        case .leaf, .placeholder: (.none, .tertiaryLabelColor)
        }
        // The card of a dragged row is the lit row on its own, where the list adds
        // no ink to the fill, so a grey icon brings the sum of the two with it.
        let iconInk = isLit && look.isOnBlur
            ? look.sum(of: look.fixed(.secondaryLabelColor), and: fill) : nil
        let row = ListItem(id: id, image: icon.map { Self.listImage($0, ink: iconInk, look: look) },
                           primary: label,
                           secondary: subtitle.isEmpty ? nil : subtitle,
                           trailing: trailing)
            .accented(ink, ink: HexColor(onFill))
            .animatingIcon(iconEffect)
            // An icon without a color of its own is grey, under the pointer too.
            .inkingImages(leading: HexColor(look.fixed(.secondaryLabelColor)),
                          trailing: HexColor(look.fixed(markInk)))
        return isInteractive ? row : row.disabled(ink: HexColor(look.fixed(.tertiaryLabelColor)))
    }

    // The two marks at the end of a row, in the look of a macOS menu: sill's
    // own draw a frame around the shortcut and a Phosphor caret. They keep
    // their size at every `font-size`. Without a `color` they are templates,
    // which take the ink of the row's mark.

    private func shortcutMark(_ color: NSColor?) -> NSImage {
        let text = NSAttributedString(string: shortcut, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: color ?? .black,
        ])
        let image = mark(text.size(), fromTheEdge: 10) { text.draw(in: $0) }
        image.accessibilityDescription = shortcut
        image.isTemplate = color == nil
        return image
    }

    private func chevron(_ color: NSColor?) -> NSImage {
        let symbol = NSImage(systemSymbolName: "chevron.right",
                             accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        let size = symbol?.size ?? .zero
        let image = mark(size, fromTheEdge: 8 + (10 - size.width) / 2) { rect in
            symbol.map { IconResolver.draw($0, in: rect, color: color ?? .black) }
        }
        image.isTemplate = color == nil
        return image
    }

    /// A picture as high as the list shows it, so that it is drawn at its own
    /// size, with what `draw` puts in a box of `size`, `fromTheEdge` points from
    /// the end of the row.
    private func mark(_ size: NSSize, fromTheEdge edge: CGFloat,
                      draw: @escaping (NSRect) -> Void) -> NSImage {
        let metrics = look.listStyle.metrics
        // The list insets its rows by `roundedHInset` more than their highlight.
        let end = max(0, edge - (metrics.trailingInset - metrics.roundedHInset))
        return IconResolver.drawn(
            NSSize(width: size.width.rounded(.up) + end, height: metrics.badgeHeight)
        ) { rect in
            draw(NSRect(x: 0, y: (rect.height - size.height) / 2,
                        width: size.width, height: size.height))
        }
    }

    /// The icons of one tome are of one width, whatever the size of their images.
    private static func listImage(_ icon: NSImage, ink: NSColor? = nil,
                                  look: TomeLook) -> NSImage {
        let box = look.listStyle.metrics.imageBox
        return IconResolver.framed(
            icon, side: IconResolver.pt(forFontSize: look.fontSize),
            on: NSSize(width: box, height: box), x: TomeLook.iconMargin,
            ink: ink, in: look.inkAppearance)
    }

    /// `entries` as list rows: a header with the target app on top, a section
    /// header where the `header` of the entries changes (an entry without one
    /// stays in the section above it), and the separators.
    static func listItems(_ entries: [TomeEntry], header: HeaderSpec?,
                          lit: TomeRowID? = nil,
                          look: TomeLook) -> [ListItem<TomeRowID>] {
        var items: [ListItem<TomeRowID>] = []
        if let header {
            items.append(ListItem(id: TomeRowID(part: .header),
                                  image: header.icon.map { listImage($0, look: look) },
                                  primary: header.name, isDisabled: true)
                .inkingImages(leading: HexColor(look.fixed(.secondaryLabelColor))))
            items.append(ListItem(id: TomeRowID(part: .headerRule), primary: "",
                                  kind: .separator))
        }
        var section = ""
        for entry in entries {
            var id = entry.id
            if !entry.section.isEmpty, entry.section != section {
                section = entry.section
                id.part = .section
                // Disabled only for its ink, the quietest grey.
                items.append(ListItem(id: id, primary: section, kind: .sectionHeader())
                    .disabled(ink: HexColor(look.fixed(.tertiaryLabelColor))))
            }
            if entry.separatorBefore, !items.isEmpty {
                id.part = .separator
                items.append(ListItem(id: id, primary: "", kind: .separator))
            }
            items.append(entry.listItem(isLit: entry.id == lit))
        }
        return items
    }
}
