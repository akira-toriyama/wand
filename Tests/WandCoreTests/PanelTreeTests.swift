import XCTest
@testable import WandCore

/// The tome panel's tree: `build` nests rows by their `group` path, and
/// `applyHidden` (wand#128) and `applyOrder` (wand#127) re-apply the
/// session's deletes and drags to every level. What happens inside one
/// level is pinned by `TomeHiddenTests` and `TomeOrderTests`; these
/// tests pin the walk between levels.
final class PanelTreeTests: XCTestCase {

    private func item(_ name: String, in group: String...) -> TomeItem {
        TomeItem(name: name, group: group, action: .shell("true"))
    }

    /// The panel path of a nested folder, root first.
    private func path(_ folders: String...) -> String {
        folders.reduce("", PanelTree.childPath)
    }

    /// One line per row, indented by depth, so a failure prints the
    /// whole tree.
    private func outline(_ nodes: [PanelNode], depth: Int = 0) -> [String] {
        nodes.flatMap { node -> [String] in
            let indent = String(repeating: "  ", count: depth)
            switch node {
            case .item(let i):
                return [indent + i.name]
            case .folder(let name, let children):
                return [indent + name + "/"]
                    + outline(children, depth: depth + 1)
            case .placeholder(let label):
                return [indent + "(" + label + ")"]
            }
        }
    }

    // MARK: build

    func testBuildKeepsConfigOrder() {
        // "Zed" comes first because the config mentions it first, and the
        // folder keeps that slot when a later item joins it.
        let tree = PanelTree.build(from: [
            item("z1", in: "Zed"), item("top"),
            item("a1", in: "Abc"), item("z2", in: "Zed"),
        ])
        XCTAssertEqual(outline(tree),
                       ["Zed/", "  z1", "  z2", "top", "Abc/", "  a1"])
    }

    func testBuildKeepsSameNamedFoldersOfDifferentParentsApart() {
        let tree = PanelTree.build(from: [
            item("one", in: "A", "Sub"), item("two", in: "B", "Sub"),
        ])
        XCTAssertEqual(outline(tree),
                       ["A/", "  Sub/", "    one", "B/", "  Sub/", "    two"])
    }

    // MARK: panel paths

    func testNestedPathKeying() {
        // The key a depth-3 panel reports is its parents' names folded
        // through `childPath`; an override saved under it must reach that
        // level and no other.
        let tree = PanelTree.build(from: [
            item("x", in: "A", "B", "C"), item("y", in: "A", "B", "C"),
            item("x", in: "A", "B"), item("y", in: "A", "B"),
        ])
        let deep = path("A", "B", "C")
        XCTAssertEqual(
            outline(PanelTree.applyHidden(tree, path: "",
                                          hidden: [deep: ["item:x"]])),
            ["A/", "  B/", "    C/", "      y", "    x", "    y"])
        XCTAssertEqual(
            outline(PanelTree.applyOrder(tree, path: "",
                                         override: [deep: ["item:y", "item:x"]])),
            ["A/", "  B/", "    C/", "      y", "      x", "    x", "    y"])
    }

    func testFolderNamesCannotForgeAnotherPanelsPath() {
        // Folder names are free-form user strings.
        XCTAssertNotEqual(path("a/b"), path("a", "b"))
        XCTAssertNotEqual(path(""), "")
    }

    func testDisplayPath() {
        XCTAssertEqual(PanelTree.displayPath(""), "(root)")
        XCTAssertEqual(PanelTree.displayPath(path("Edit", "More")), "Edit/More")
    }

    // MARK: applyHidden

    func testAppliedHiddenPrunesEmptiedFolder() {
        let tree = PanelTree.build(from: [
            item("a", in: "F"), item("b", in: "F"), item("top"),
        ])
        XCTAssertEqual(
            outline(PanelTree.applyHidden(
                tree, path: "", hidden: [path("F"): ["item:a", "item:b"]])),
            ["top"])
    }

    func testAppliedHiddenPrunesEveryFolderTheDeleteEmptied() {
        // "Outer" holds nothing but "Inner", so it goes with it.
        let tree = PanelTree.build(from: [
            item("only", in: "Outer", "Inner"), item("top"),
        ])
        XCTAssertEqual(
            outline(PanelTree.applyHidden(
                tree, path: "",
                hidden: [path("Outer", "Inner"): ["item:only"]])),
            ["top"])
    }

    func testAppliedHiddenLeavesPartialFolder() {
        let tree = PanelTree.build(from: [
            item("a", in: "F"), item("b", in: "F"),
        ])
        XCTAssertEqual(
            outline(PanelTree.applyHidden(tree, path: "",
                                          hidden: [path("F"): ["item:a"]])),
            ["F/", "  b"])
    }

    func testHiddenLevelsAreIndependent() {
        let tree = PanelTree.build(from: [item("Foo"), item("Foo", in: "A")])
        XCTAssertEqual(
            outline(PanelTree.applyHidden(tree, path: "",
                                          hidden: ["": ["item:Foo"]])),
            ["A/", "  Foo"])
    }

    func testHidingAFolderDropsItsWholeSubtree() {
        // The ids carry the kind, so the item named "A" stays.
        let tree = PanelTree.build(from: [item("x", in: "A"), item("A")])
        XCTAssertEqual(
            outline(PanelTree.applyHidden(tree, path: "",
                                          hidden: ["": ["folder:A"]])),
            ["A"])
    }

    func testHiddenStartsFromAChildPanelsOwnPath() {
        // `PanelController.openChild` filters one folder's children again
        // on every hover, so the walk starts below the root.
        guard case .folder(_, let children)? = PanelTree.build(from: [
            item("a", in: "F"), item("b", in: "F"), item("c", in: "F", "G"),
        ]).first else { return XCTFail("no folder F") }
        XCTAssertEqual(
            outline(PanelTree.applyHidden(
                children, path: path("F"),
                hidden: [path("F"): ["item:a"], path("F", "G"): ["item:c"]])),
            ["b"])
    }

    // MARK: applyOrder

    func testOrderReachesOnlyItsOwnLevel() {
        let tree = PanelTree.build(from: [
            item("a"), item("b"), item("a", in: "F"), item("b", in: "F"),
        ])
        XCTAssertEqual(
            outline(PanelTree.applyOrder(tree, path: "",
                                         override: ["": ["item:b", "item:a"]])),
            ["b", "a", "F/", "  a", "  b"])
    }

    func testOrderMovesAFolderWithItsChildren() {
        let tree = PanelTree.build(from: [
            item("a"), item("x", in: "F"), item("y", in: "F"),
        ])
        XCTAssertEqual(
            outline(PanelTree.applyOrder(
                tree, path: "",
                override: ["": ["folder:F", "item:a"],
                           path("F"): ["item:y", "item:x"]])),
            ["F/", "  y", "  x", "a"])
    }

    func testHiddenThenOrderComposition() {
        // `TomePanel.show` filters first, then orders. The order was saved
        // before the delete, so it still names the deleted row ("b") and
        // the pruned folder ("F"); both are no-ops.
        let tree = PanelTree.build(from: [
            item("a"), item("b"), item("x", in: "F"), item("c"),
        ])
        let shown = PanelTree.applyHidden(
            tree, path: "", hidden: ["": ["item:b"], path("F"): ["item:x"]])
        XCTAssertEqual(
            outline(PanelTree.applyOrder(
                shown, path: "",
                override: ["": ["item:c", "item:b", "folder:F", "item:a"],
                           path("F"): ["item:x"]])),
            ["c", "a"])
    }

    // MARK: orderID

    func testPlaceholderIsNeverDeletedOrMoved() {
        let nodes: [PanelNode] = [
            .placeholder(label: "no items"), .item(item("a")), .item(item("b")),
        ]
        XCTAssertNil(nodes[0].orderID)
        let shown = PanelTree.applyHidden(nodes, path: "",
                                          hidden: ["": ["item:a", "no items"]])
        XCTAssertEqual(
            outline(PanelTree.applyOrder(
                shown, path: "", override: ["": ["item:b", "no items"]])),
            ["(no items)", "b"])
    }
}
