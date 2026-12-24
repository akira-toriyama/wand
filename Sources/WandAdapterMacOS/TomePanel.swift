// The tome UI surface. A non-activating NSPanel that does NOT
// take keyboard focus from the underlying app — the user keeps typing
// in their editor while picking an item with the mouse. Used for
// both the native middle-click trigger and the
// `wand tome --open` external trigger.
//
// Behaviour notes:
//   - No keyboard navigation (panel cannot become key by design);
//     Esc dismisses the whole tree.
//   - Submenus open as adjacent child panels on hover. The gap
//     between panels is zero so moving the cursor straight right
//     from the folder row into the child works reliably; the native
//     NSMenu diagonal-cursor tolerance is NOT reproduced — hovering
//     a non-folder row inside the parent closes the child.
//   - State markers (✓ / –) prefix the row title.
//   - Right-click on a row opens a themed context menu (sill
//     ThemedMenu) with Delete — session-only, discarded on config
//     reload / restart. Native middle-click tome only.
//
// Spec contract:
//   - `present(...)` returns **immediately** (unlike `NSMenu.popUp`,
//     which blocks). Callers must not assume synchronous selection.
//   - `onSelect` fires asynchronously on click and is followed by
//     the whole panel tree closing.
//   - Only one panel tree is visible at a time. A second
//     `present(...)` dismisses the first.

import AppKit
import Effects   // LinePet (re-exports Palette)
import Foundation
import WandCore

@MainActor
public enum TomePanel {

    /// Strong reference holder for the currently-visible root panel —
    /// nothing else retains the tree once `present` returns.
    private static var current: PanelController?

    /// Draws a small tome once in a window that nobody sees, before the event
    /// taps are there. The first drawing of a process loads SwiftUI and takes
    /// the main thread long enough, in a VM over a second, for macOS to switch
    /// off a tap that waits for it.
    public static func warmUp() {
        let item = TomeItem(name: "A", header: "B", subtitle: "C", icon: "SF:circle",
                            action: .key("cmd+a"))
        let controller = PanelController(
            [.item(item), .folder(name: "D", children: [])], path: "",
            header: HeaderSpec(name: "E", icon: nil),
            session: TomeSession(
                look: TomeLook(),
                target: Target(pid: 0, bundleID: "", title: "", frame: .zero),
                onSelect: { _, _ in }))
        controller.panel.alphaValue = 0
        controller.panel.setContentSize(controller.level.contentSize)
        controller.panel.orderFrontRegardless()
        controller.panel.displayIfNeeded()
        CATransaction.flush()
        controller.panel.orderOut(nil)
    }

    public static func present(filteredItems items: [TomeItem],
                                target: Target,
                                cocoaPoint: NSPoint,
                                layout: TomeLayout = .list,
                                shortcutBadge: Bool = true,
                                iconChip: Bool = true,
                                fontSize: Int = 13,
                                openAnim: TomeOpenAnim = .off,
                                closeAnim: TomeCloseAnim = .off,
                                border: TomeBorder = .off,
                                borderCycleMs: Int = 4000,
                                borderWidth: Int = 2,
                                shadow: Bool = false,
                                linePets: [LinePet] = [],
                                palette: TomeThemePalette = TomeThemePalette(),
                                themeName: String = "system",
                                orderOverride: [String: [String]] = [:],
                                onReorder: ((String, [String]) -> Void)? = nil,
                                hiddenOverride: [String: Set<String>] = [:],
                                onDelete: ((String, String) -> Void)? = nil,
                                onSelect: @escaping (TomeItem, Target) -> Void) {
        current?.dismiss()
        guard !items.isEmpty else {
            log.line("tome-panel: no items for \(target.bundleID) — "
                     + "panel suppressed")
            return
        }
        // The caller has counted the tome as shown already
        // (`counterTomeShown`), so the rare tome whose every visible entry
        // was deleted counts one too many.
        let edits = TomeEdits(order: orderOverride, hidden: hiddenOverride)
        let nodes = edits.applied(to: PanelTree.build(from: items), path: "")
        guard !nodes.isEmpty else {
            log.line("tome-panel: all items session-deleted for "
                     + "\(target.bundleID) — panel suppressed")
            return
        }
        var look = TomeLook(theme: palette, named: themeName)
        look.fontSize = fontSize
        look.shortcutBadge = shortcutBadge
        look.iconChip = iconChip
        look.openAnim = openAnim
        look.closeAnim = closeAnim
        look.border = border
        look.borderCycleMs = borderCycleMs
        look.borderWidth = borderWidth
        look.shadow = shadow
        look.linePets = linePets
        // A toolbar is a single row, with no place for the app's icon and name.
        let header = layout == .list
            ? PanelLayout.makeHeaderSpec(for: target, fontSize: fontSize)
            : nil
        let controller = PanelController(
            nodes, path: "", layout: layout, header: header,
            session: TomeSession(
                look: look, target: target, edits: edits,
                onReorder: onReorder, onDelete: onDelete, onSelect: onSelect,
                onClose: { current = nil }))
        current = controller
        controller.show(at: PanelLayout.placeRoot(
            atCursor: cocoaPoint, contentSize: controller.level.contentSize))
    }
}
