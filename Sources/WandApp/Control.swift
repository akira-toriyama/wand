// The daemon's link to its own CLI: sill DaemonKit (sill
// docs/daemon-link.md). A client verb (`wand daemon --reload`, `wand tome
// --open`, …) checks that a daemon holds `/tmp/wand.lock`, then posts one
// command; the daemon's `Controller.installCLIControl` reacts on the main
// actor, and the daemon rewrites `/tmp/wand.status` for `daemon --show`.

import DaemonKit
import Foundation

extension WandApp {
    /// The one link both halves use. The DNC name and the status path are
    /// FROZEN wire (the lock path is DaemonKit's default, `/tmp/wand.lock`).
    /// The name is deliberately distinct from the bundle id
    /// (`com.wand.wand`), so the bundle id can change without breaking
    /// installed clients.
    static let link = DaemonLink(app: "wand", controlName: "com.wand.app.control")
}

/// The commands a client posts to the running daemon, and the vocabulary
/// the daemon's control observer switches over — one list, so a command the
/// daemon does not handle cannot compile. `rawValue` is the wire string,
/// FROZEN: a new CLI drives an old daemon and back.
enum ControlCommand: String, CaseIterable, Sendable {
    /// `daemon --reload`.
    case reload
    /// `daemon --quit`.
    case quit
    /// `tome --open`; its arguments travel as a `TomeOpenRequest`.
    case showMenu = "show-menu"
}

/// What `tome --open` asks the daemon to show: the `show-menu` command's
/// userInfo. The keys (`items`, `x`, `y`, `selection`, `title`) are FROZEN
/// wire, like the command.
struct TomeOpenRequest: Equatable, Sendable {
    /// Absolute path of the items file (the daemon may run from another
    /// working directory).
    var itemsPath: String
    /// Where the panel opens, in Cocoa screen coordinates (Y-up).
    var x: Double
    var y: Double
    /// `$WAND_SELECTION` for the actions; nil when the caller gave none.
    var selection: String?
    /// The window title to use instead of the daemon's AX fetch; nil when
    /// the caller gave none.
    var title: String?

    /// The userInfo the client posts. An absent selection or title travels
    /// as "", which an older daemon reads as absent too.
    var userInfo: [String: Any] {
        ["items": itemsPath, "x": x, "y": y,
         "selection": selection ?? "", "title": title ?? ""]
    }

    init(itemsPath: String, x: Double, y: Double, selection: String?, title: String?) {
        self.itemsPath = itemsPath
        self.x = x
        self.y = y
        self.selection = selection
        self.title = title
    }

    /// The request a daemon received, or nil when `items`, `x` or `y` is
    /// missing.
    init?(_ message: DaemonLink.Message) {
        guard let items = message.strings["items"],
              let x = message.numbers["x"], let y = message.numbers["y"] else { return nil }
        let given = { (key: String) in message.strings[key].flatMap { $0.isEmpty ? nil : $0 } }
        self.init(itemsPath: items, x: x, y: y,
                  selection: given("selection"), title: given("title"))
    }
}
