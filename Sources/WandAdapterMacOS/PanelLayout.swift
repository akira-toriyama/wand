// Where the panels of the tome cascade go on the screen, and what their rows
// ask a shell for: the lines of a `dynamic` entry and the mark of a `state`.

import AppKit
import WandCore

@MainActor
enum PanelLayout {

    /// Width of an entry in a list. Wide enough for typical
    /// breadcrumbed labels without wrapping; narrow enough not to feel
    /// like a dialog.
    static let contentWidth: CGFloat = 240
    static let cornerRadius: CGFloat = 8

    static func makeHeaderSpec(for target: Target, fontSize: Int) -> HeaderSpec? {
        let (name, icon) = AppIconCache.shared.lookup(
            bundleID: target.bundleID,
            iconSize: IconResolver.pt(forFontSize: fontSize))
        if name.isEmpty && icon == nil { return nil }
        return HeaderSpec(name: name, icon: icon)
    }

    /// Frame for the ROOT panel: cursor at top-left, clamped to the
    /// screen containing the cursor.
    static func placeRoot(atCursor cursor: NSPoint,
                           contentSize: NSSize) -> NSRect {
        let visible = visibleFrame(for: cursor)
        let size = fitted(contentSize, in: visible)
        // Top-left at cursor → bottom-left = (cursor.x, cursor.y - h)
        var origin = NSPoint(x: cursor.x, y: cursor.y - size.height)
        if origin.x + size.width > visible.maxX {
            origin.x = visible.maxX - size.width
        }
        if origin.x < visible.minX { origin.x = visible.minX }
        if origin.y < visible.minY {
            // Falls off bottom — open above the cursor instead.
            origin.y = cursor.y
        }
        if origin.y + size.height > visible.maxY {
            origin.y = visible.maxY - size.height
        }
        return NSRect(origin: origin, size: size)
    }

    /// Frame for a CHILD panel anchored to a row in the parent panel.
    /// Placement direction depends on the parent panel's orientation:
    /// list parent opens the child to the RIGHT (top-aligned with the
    /// hovered row); any horizontal-toolbar variant opens it BELOW
    /// (left-aligned with the hovered button). In both cases we flip
    /// to the opposite side if the preferred side would clip.
    static func placeChild(rowFrameOnScreen rowFrame: NSRect,
                            parentPanelFrame parent: NSRect,
                            parentLayout: TomeLayout,
                            contentSize: NSSize) -> NSRect {
        let visible = visibleFrame(for: NSPoint(x: rowFrame.midX,
                                                  y: rowFrame.midY))
        let size = fitted(contentSize, in: visible)
        if !parentLayout.isHorizontal {
            // List parent: right of parent panel, child top = row top.
            var originX = rowFrame.maxX
            if originX + size.width > visible.maxX {
                // Flip to the left of the parent panel (NOT just
                // left of the row — we want the cursor-traversal
                // gap to stay zero on the side we end up on).
                originX = parent.minX - size.width
            }
            if originX < visible.minX { originX = visible.minX }
            var originY = rowFrame.maxY - size.height
            if originY < visible.minY { originY = visible.minY }
            if originY + size.height > visible.maxY {
                originY = visible.maxY - size.height
            }
            return NSRect(origin: NSPoint(x: originX, y: originY), size: size)
        }
        // Horizontal parent (toolbar or labeled-toolbar) → child
        // opens below the hovered button. Child top edge at button's
        // bottom (no gap, so cursor moves smoothly down into the
        // child); left-aligned with the button, clamped horizontally
        // if it would clip.
        var originX = rowFrame.minX
        if originX + size.width > visible.maxX {
            originX = visible.maxX - size.width
        }
        if originX < visible.minX { originX = visible.minX }
        var originY = rowFrame.minY - size.height
        if originY < visible.minY {
            // No room below the toolbar — flip above the panel
            // (child bottom = panel top).
            originY = parent.maxY
            if originY + size.height > visible.maxY {
                originY = visible.maxY - size.height
            }
        }
        return NSRect(origin: NSPoint(x: originX, y: originY), size: size)
    }

    /// `frame` in the size its rows have after an edit, with its top left corner
    /// where it is. It ends at the bottom of the screen: a list scrolls there.
    static func resized(_ frame: NSRect, to contentSize: NSSize) -> NSRect {
        let room = frame.maxY - visibleFrame(for: NSPoint(x: frame.midX, y: frame.midY)).minY
        let height = room > 0 ? min(contentSize.height, room) : contentSize.height
        return NSRect(x: frame.minX, y: frame.maxY - height,
                      width: contentSize.width, height: height)
    }

    /// A list with more rows than the screen has room for scrolls.
    private static func fitted(_ size: NSSize, in visible: NSRect) -> NSSize {
        guard visible.height > 0 else { return size }
        return NSSize(width: size.width, height: min(size.height, visible.height))
    }

    private static func visibleFrame(for point: NSPoint) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(point) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        return screen?.visibleFrame ?? .zero
    }

    /// Run `item.dynamic` under `/bin/sh -c`, kill it after 500 ms,
    /// and convert each non-empty stdout line into a synthetic leaf
    /// `TomeItem` via `item.template`. Errors (timeout, spawn
    /// fail, non-zero exit, empty stdout) become a single
    /// `.placeholder` node so the user always sees something. Called
    /// at hover time, not present time, so the cost is paid only when
    /// the user actually opens the dynamic submenu.
    static func expandDynamic(_ item: TomeItem) -> [PanelNode] {
        guard !item.dynamic.isEmpty, let template = item.template else {
            return [.placeholder(label: "(invalid dynamic)")]
        }
        switch BoundedShell.run(item.dynamic, timeoutMs: 500) {
        case .timeout:
            return [.placeholder(label: "(timeout)")]
        case .spawnFailed:
            return [.placeholder(label: "(spawn failed)")]
        case .exited(_, let exit) where exit != 0:
            return [.placeholder(label: "(error: exit \(exit))")]
        case .exited(let stdout, _):
            let lines = stdout
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if lines.isEmpty { return [.placeholder(label: "(no items)")] }
            return lines.map { line in
                .item(synthesizeChild(template: template, line: line,
                                       parent: item))
            }
        }
    }

    /// Build one synthetic leaf `TomeItem` from a template + a
    /// stdout line. `{line}` placeholders in the template's name,
    /// icon and payload are substituted. Inherits `apps` from the
    /// parent dynamic item so app-filter behaviour matches.
    /// `{line}` content is untrusted — same caveat as
    /// `WAND_TARGET_TITLE`; template authors must quote it when it
    /// reaches a shell command.
    private static func synthesizeChild(template: TomeTemplate,
                                         line: String,
                                         parent: TomeItem) -> TomeItem {
        let name = template.name.replacingOccurrences(of: "{line}", with: line)
        let icon = template.icon.replacingOccurrences(of: "{line}", with: line)
        let payload = template.payload.replacingOccurrences(of: "{line}",
                                                              with: line)
        let action: Action
        switch template.kind {
        case .key:   action = .key(payload)
        case .ax:    action = .ax(payload)
        case .shell: action = .shell(payload)
        case .url:   action = .url(payload)
        }
        return TomeItem(
            name: name,
            group: [],
            separatorBefore: false,
            apps: parent.apps,
            icon: icon,
            filterTitle: "",
            filterShell: "",
            state: "",
            dynamic: "",
            template: nil,
            action: action)
    }

    /// The mark in front of an entry's name. A toolbar button carries it in
    /// its tooltip.
    static func stateMark(_ state: String) -> String? {
        switch state {
        case "on":    return "✓"
        case "mixed": return "–"
        default:
            guard state.hasPrefix("shell:"),
                  case .exited(_, 0) = BoundedShell.run(
                    String(state.dropFirst("shell:".count)), timeoutMs: 100)
            else { return nil }
            return "✓"
        }
    }
}
