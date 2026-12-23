// One open panel of the tome cascade: its window, the child panel of the
// hovered entry, the edits of its rows, and the way it closes. The root panel
// closes the whole tree.

import AppKit
import PaletteKit
import SwiftUI
import ThemeKit     // makeWindowShell, ShellFade
import ThemeKitUI   // ThemedMenu — the row context menu (wand#128)
import WandCore

/// What the panels of one cascade share.
@MainActor
final class TomeSession {
    let look: TomeLook
    let target: Target
    /// The sorts and deletes so far. An open level and one that opens later
    /// both show their rows through this.
    var edits: TomeEdits
    /// (panel path, the level's new order). nil: no DnD sort.
    let onReorder: ((String, [String]) -> Void)?
    /// (panel path, deleted row). nil: no row context menu.
    let onDelete: ((String, String) -> Void)?
    let onSelect: (TomeItem, Target) -> Void
    /// The root panel starts to close.
    let onClose: () -> Void

    init(look: TomeLook, target: Target, edits: TomeEdits = TomeEdits(),
         onReorder: ((String, [String]) -> Void)? = nil,
         onDelete: ((String, String) -> Void)? = nil,
         onSelect: @escaping (TomeItem, Target) -> Void,
         onClose: @escaping () -> Void = {}) {
        self.look = look
        self.target = target
        self.edits = edits
        self.onReorder = onReorder
        self.onDelete = onDelete
        self.onSelect = onSelect
        self.onClose = onClose
    }
}

@MainActor
final class PanelController {
    let panel: ShellPanel
    let level: TomeLevel
    private let session: TomeSession
    /// The level as it opened. What it shows now is `session.edits` on top.
    private let nodes: [PanelNode]
    /// The key of this level in `session.edits`: "" = root, folder names joined
    /// by `PanelTree.childPath`. nil for the lines of a `dynamic` entry, which
    /// are made on every hover: nothing to sort or delete.
    private let path: String?
    private weak var parent: PanelController?
    /// The open child panel (one at a time per level) and the entry it is for.
    private(set) var child: PanelController?
    private var childAnchor: TomeRowID?
    private var contextMenu: ThemedMenu?
    /// Set once and for good: a click or a hover can still land on a panel that
    /// is fading out.
    private var isClosing = false
    private var globalMonitors: [Any] = []

    private var root: PanelController { parent?.root ?? self }

    init(_ nodes: [PanelNode], path: String?, layout: TomeLayout = .list,
         header: HeaderSpec? = nil, session: TomeSession,
         parent: PanelController? = nil) {
        self.nodes = nodes
        self.path = path
        self.session = session
        self.parent = parent
        level = TomeLevel(nodes, layout: layout, look: session.look, header: header)
        // The app below keeps key and main, and its first responder.
        panel = makeWindowShell(WindowShellSpec(
            keyMode: .never, level: .popUpMenu,
            collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .transient],
            hasShadow: session.look.shadow))
        panel.appearance = TomeLook.appearance
        // wand is never the active app, and AppKit has tooltips for no other.
        panel.allowsToolTipsWhenApplicationIsInactive = true

        level.onHover = { [weak self] in self?.hover($0) }
        level.onClick = { [weak self] in self?.click($0) }
        if layout == .list, path != nil {
            if session.onReorder != nil {
                level.onMove = { [weak self] in self?.move($0, above: $1) }
            }
            if session.onDelete != nil {
                // The list tells from inside an event monitor. The menu puts up
                // its own, which must not see this same click.
                level.onSecondaryClick = { [weak self] id, point in
                    DispatchQueue.main.async { self?.showContextMenu(for: id, at: point) }
                }
            }
        }

        let host = NSHostingView(rootView: TomeLevelView(level: level))
        // The window's size is set from outside, `contentSize` and the screen.
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
    }

    // MARK: - Open and close

    func show(at frame: NSRect) {
        panel.setFrame(frame, display: false)
        let (duration, pops): (Double, Bool) = switch session.look.openAnim {
        case .off:  (0, false)
        case .fade: (0.14, false)
        case .pop:  (0.18, true)
        }
        if pops { scale(from: 0.92, to: 1, duration: duration, .easeOut) }
        ShellFade(duration: duration).fadeIn(panel, animated: duration > 0)
        if parent == nil { installDismissMonitors() }
    }

    /// Close the whole tree, from any of its levels.
    func dismiss() { root.close() }

    private func close() {
        guard !isClosing else { return }
        isClosing = true
        contextMenu?.dismiss(animated: false)
        contextMenu = nil
        closeChild()    // fades along with this one
        globalMonitors.forEach(NSEvent.removeMonitor)
        globalMonitors = []
        // Before the fade, so that a click during it opens a new tome.
        if parent == nil { session.onClose() }

        let (duration, pops): (Double, Bool) = switch session.look.closeAnim {
        case .off:  (0, false)
        case .fade: (0.12, false)
        case .pop:  (0.14, true)
        }
        if pops { scale(from: 1, to: 0.92, duration: duration, .easeIn) }
        ShellFade(duration: duration).fadeOut(panel, animated: duration > 0) { [panel] in
            // The clocks of the pets and of the rainbow run for as long as the
            // view is in a window, on screen or not.
            panel.contentView = nil
            return true
        }
    }

    /// The `pop`: scales what is in the window, around its middle. Not with
    /// `scaleEffect`: SwiftUI draws each step on the main thread, and in a VM
    /// the panel was not there 300 ms after the click.
    private func scale(from: CGFloat, to: CGFloat, duration: Double,
                       _ curve: CAMediaTimingFunctionName) {
        panel.contentView?.wantsLayer = true
        guard let layer = panel.contentView?.layer else { return }
        let x = (0.5 - layer.anchorPoint.x) * layer.bounds.width
        let y = (0.5 - layer.anchorPoint.y) * layer.bounds.height
        let scaled = { (scale: CGFloat) in
            NSValue(caTransform3D: CATransform3DTranslate(
                CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1),
                -x, -y, 0))
        }
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = scaled(from)
        animation.toValue = scaled(to)
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: curve)
        // A closing panel stays small until its window is gone.
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = to == 1
        layer.add(animation, forKey: "pop")
    }

    private func installDismissMonitors() {
        // wand is never the active app, so a click outside the panels belongs
        // to another app. A global monitor sees only those, and only observes:
        // the app gets the click, and the Esc, as well.
        let handlers: [(NSEvent.EventTypeMask, @Sendable (NSEvent) -> Bool)] = [
            ([.leftMouseDown, .rightMouseDown, .otherMouseDown], { _ in true }),
            (.keyDown, { $0.keyCode == 53 }),   // kVK_Escape
        ]
        globalMonitors = handlers.compactMap { mask, closes in
            NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
                guard closes(event) else { return }
                Task { @MainActor in self?.dismiss() }
            }
        }
    }

    // MARK: - Hover and click

    func hover(_ id: TomeRowID?) {
        guard !isClosing else { return }
        let entry = id.flatMap(level.entry)
        level.highlight = entry?.id
        // Off the rows, or on a section header: the child panel stays open for
        // the pointer to get there.
        guard let entry, entry.id != childAnchor else { return }
        closeChild()
        switch entry.kind {
        case .folder(let name, let children):
            // `children` are as this level opened. Without the edits made since,
            // a deleted row would be back, and a sorted one in its old place.
            let childPath = PanelTree.childPath(path ?? "", name)
            openChild(session.edits.applied(to: children, path: childPath),
                      path: childPath, for: entry, name: name)
        case .dynamic(let item):
            openChild(PanelLayout.expandDynamic(item), path: nil, for: entry,
                      name: "\(item.name) (dynamic)")
        case .leaf, .placeholder:
            break
        }
    }

    func click(_ id: TomeRowID) {
        guard !isClosing, case .leaf(let item)? = level.entry(id)?.kind else { return }
        session.onSelect(item, session.target)
        dismiss()
    }

    private func openChild(_ nodes: [PanelNode], path: String?, for entry: TomeEntry,
                           name: String) {
        guard let rect = level.rowRects[entry.id] else {
            log.line("tome-panel: openChild \"\(name)\": the row has no frame — skip")
            return
        }
        // A child is a list below a toolbar too: a second strip of buttons
        // would be hard to follow.
        let child = PanelController(nodes, path: path, session: session, parent: self)
        self.child = child
        childAnchor = entry.id
        child.show(at: PanelLayout.placeChild(
            rowFrameOnScreen: NSRect(x: panel.frame.minX + rect.minX,
                                     y: panel.frame.maxY - rect.maxY,
                                     width: rect.width, height: rect.height),
            parentPanelFrame: panel.frame, parentLayout: level.layout,
            contentSize: child.level.contentSize))
        log.line("tome-panel: opened submenu \"\(name)\" (\(nodes.count) items)")
    }

    private func closeChild() {
        child?.close()
        child = nil
        childAnchor = nil
    }

    // MARK: - DnD sort and delete

    func move(_ id: TomeRowID, above next: TomeRowID?) {
        guard let path, let entry = level.entry(id),
              let rows = TomeRowID.entries(of: level.listItems.map(\.id),
                                           moving: id, above: next) else { return }
        let order = rows.map(\.node)
        log.line("tome-panel: DnD sort \"\(entry.label)\" "
                 + "at \"\(PanelTree.displayPath(path))\" — "
                 + "\(order.count) row(s) reordered (session-only)")
        session.edits.order[path] = order
        session.onReorder?(path, order)
        root.showEdits()
    }

    func delete(_ id: TomeRowID) {
        guard let path, let entry = level.entry(id) else { return }
        log.line("tome-panel: deleted \"\(entry.label)\" at "
                 + "\"\(PanelTree.displayPath(path))\" (session-only)")
        session.edits.hidden[path, default: []].insert(id.node)
        session.onDelete?(path, id.node)
        root.showEdits()
    }

    /// Bring this level, and the ones open from it, in line with the edits. The
    /// panel keeps its top edge. No panel is left empty: a folder without rows
    /// is gone from the level above, and the panel it opened goes with it.
    private func showEdits() {
        if let path { level.show(session.edits.applied(to: nodes, path: path)) }
        guard !level.entries.isEmpty else { return dismiss() }
        let height = level.contentSize.height
        if height < panel.frame.height {
            panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.maxY - height,
                                  width: panel.frame.width, height: height),
                           display: true)
        }
        if let childAnchor, level.entry(childAnchor) == nil { closeChild() }
        child?.showEdits()
    }

    /// `ThemedMenu` never takes key or main either, so it leaves the app below
    /// its focus.
    private func showContextMenu(for id: TomeRowID, at point: CGPoint) {
        guard !isClosing, let path, let entry = level.entry(id) else { return }
        let menu = contextMenu ?? ThemedMenu(palette: session.look.menuPalette)
        contextMenu = menu
        menu.items = [ThemedMenu.MenuItem(
            "Delete",
            icon: NSImage(systemSymbolName: "trash",
                          accessibilityDescription: "Delete"),
            isDestructive: true) { [weak self] in self?.delete(id) }]
        log.line("tome-panel: context menu on \"\(entry.label)\" "
                 + "at \"\(PanelTree.displayPath(path))\"")
        menu.present(at: panel.convertPoint(fromScreen: point), in: panel)
    }
}
