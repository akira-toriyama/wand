import XCTest
@testable import WandCore

/// The DnD sorts and the deletes of a session, as a level shows them.
final class TomeEditsTests: XCTestCase {

    private func item(_ name: String) -> PanelNode {
        .item(TomeItem(name: name, group: [], separatorBefore: false, apps: ["*"],
                       icon: "", filterTitle: "", filterShell: "", state: "",
                       dynamic: "", template: nil, action: .shell("true")))
    }

    private var sort: String { PanelTree.childPath("", "Sort") }

    func testSortsAndDeletesReachEveryLevel() {
        let nodes = [item("A"), .folder(name: "Sort", children: [item("x"), item("y"), item("z")]),
                     item("B")]
        let edits = TomeEdits(order: ["": ["item:B", "item:A", "folder:Sort"],
                                      sort: ["item:z", "item:y", "item:x"]],
                              hidden: [sort: ["item:y"]])
        let shown = edits.applied(to: nodes, path: "")
        XCTAssertEqual(shown, [item("B"), item("A"),
                               .folder(name: "Sort", children: [item("z"), item("x")])])
        XCTAssertEqual(edits.applied(to: shown, path: ""), shown, "applied twice")
    }

    func testAFolderWithoutRowsIsGone() {
        let edits = TomeEdits(hidden: [sort: ["item:x"]])
        XCTAssertEqual(edits.applied(to: [.folder(name: "Sort", children: [item("x")])],
                                     path: ""), [])
    }
}
