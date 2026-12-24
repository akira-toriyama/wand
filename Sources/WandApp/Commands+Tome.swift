// The client verbs that post to the daemon over the link (Control.swift):
// `tome --open`, `daemon --reload` / `--quit`. And `daemon --resign`, which
// the link does without a daemon.

import Foundation
import CLIKit
import DaemonKit
import WandCore

extension WandApp {

    /// `wand tome --open --items PATH --at X Y [--selection TEXT]
    /// [--title TEXT]` — external trigger entry to the tome menu. CLIKit
    /// has already required `--items` and `--at` and taken their values
    /// verbatim (so `--at` accepts negative Cocoa coords). Checks what the
    /// values mean (exit 2), reads and parses the items file here so a bad
    /// one fails at the client (exit 1) instead of silently at the daemon,
    /// checks daemon liveness (exit 3), then posts a DNC notification and
    /// exits 0. The daemon does the rest async — resolves the frontmost app
    /// as the target, builds the menu, pops it up.
    @MainActor
    static func tomeOpen(_ inv: CLIKit.Invocation) -> CLIKit.Outcome {
        let at = inv.values("--at")
        guard at.count == 2, let x = Double(at[0]), let y = Double(at[1]),
              x.isFinite, y.isFinite else {
            return .fail(CLIKit.ExitCode.usage,
                         "wand: --at needs two numbers (X Y: Cocoa screen coords, Y-up), "
                         + "got '\(at.joined(separator: " "))'. See `wand tome --help`.")
        }
        // Absolute, so the daemon — which may run from a different working
        // dir — can find the file.
        let absPath = absolutePath(inv.value("--items") ?? "")
        guard let text = try? String(contentsOfFile: absPath, encoding: .utf8) else {
            return .fail(1, "wand: tome --open: could not read items file \(absPath)")
        }
        let parsed: TomeItemsFile, warnings: [String]
        do {
            (parsed, warnings) = try ConfigWarnings.collect { try WandConfig.parseItems(text) }
        } catch {
            return .fail(1, unparseableItemsMessage(verb: "--open", path: absPath, error))
        }
        guard !parsed.items.isEmpty else {
            return .fail(1, noItemsMessage(verb: "--open", path: absPath, warnings: warnings))
        }
        // --title: caller-supplied window title to override the daemon's
        // AX fetch. Used by an upstream trigger that already knows the
        // source window at fire time and wants it surfaced verbatim —
        // avoids racing the daemon's AX lookup against window-switch latency.
        let request = TomeOpenRequest(
            itemsPath: absPath, x: x, y: y,
            selection: inv.value("--selection"), title: inv.value("--title"))
        return link.send(ControlCommand.showMenu.rawValue, userInfo: request.userInfo)
    }

    /// `wand daemon --reload` — the manual trigger for the reload a config
    /// save already causes.
    @MainActor
    static func daemonReload(_: CLIKit.Invocation) -> CLIKit.Outcome {
        link.send(ControlCommand.reload.rawValue)
    }

    /// `wand daemon --quit`.
    @MainActor
    static func daemonQuit(_: CLIKit.Invocation) -> CLIKit.Outcome {
        link.send(ControlCommand.quit.rawValue)
    }

    /// `wand daemon --resign`. The identity is `SIGNING_CN` in app.vars.
    @MainActor
    static func daemonResign(_: CLIKit.Invocation) -> CLIKit.Outcome {
        link.resign(bundle: "Wand.app", identity: "wand Local Signing")
    }

    /// `path` with `~` expanded and made absolute against the current
    /// directory.
    static func absolutePath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return expanded.hasPrefix("/")
            ? expanded
            : FileManager.default.currentDirectoryPath + "/" + expanded
    }

    static func unparseableItemsMessage(
        verb: String, path: String, _ error: any Error
    ) -> String {
        "wand: tome \(verb): items file \(path): not parseable — \(error)"
    }

    /// The failure of an items file that yields no row, with the warnings
    /// that dropped them — `tome --open` and `tome --validate` refuse the
    /// same file with the same words.
    static func noItemsMessage(verb: String, path: String, warnings: [String]) -> String {
        var lines = ["wand: tome \(verb): items file \(path) yields 0 items (no "
                     + "`[[tome.cursor.item]]` rows, or every row was dropped)"]
        lines += warnings.map { "wand: \($0)" }
        return lines.joined(separator: "\n")
    }
}
