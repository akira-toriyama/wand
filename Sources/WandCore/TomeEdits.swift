// What the user changed by hand in the tomes of this session: the DnD sorts
// (wand#127) and the context-menu deletes (wand#128), per panel level.

/// Every tome level is shown through `applied(to:path:)`, when it opens and
/// again after each edit, so that a level opened twice cannot show two states.
public struct TomeEdits: Sendable, Equatable {
    /// Panel path (`PanelTree.childPath`, "" = root) → the order of its rows.
    public var order: [String: [String]]
    /// Panel path → the deleted rows.
    public var hidden: [String: Set<String>]

    public init(order: [String: [String]] = [:],
                hidden: [String: Set<String>] = [:]) {
        self.order = order
        self.hidden = hidden
    }

    /// `nodes`, the level at `path` and all below it, with the edits: deleted
    /// rows and emptied folders gone, the rest in the user's order.
    public func applied(to nodes: [PanelNode], path: String) -> [PanelNode] {
        PanelTree.applyOrder(
            PanelTree.applyHidden(nodes, path: path, hidden: hidden),
            path: path, override: order)
    }
}
