// Client side of the DNC channel: `tome --open`, `daemon --reload` /
// `--quit`, and the liveness probe every client verb and `cast --record`
// consult.

import AppKit
import Foundation
import CLIKit
import WandCore
import WandAdapterMacOS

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
        let (parsed, warnings) = ConfigWarnings.collect { WandConfig.parseItems(text) }
        guard !parsed.items.isEmpty else {
            return .fail(1, noItemsMessage(verb: "--open", path: absPath, warnings: warnings))
        }
        let selection = inv.value("--selection") ?? ""
        // --title: caller-supplied window title to override the daemon's
        // AX fetch. Used by an upstream trigger that already knows the
        // source window at fire time and wants it surfaced verbatim —
        // avoids racing the daemon's AX lookup against window-switch latency.
        let title = inv.value("--title") ?? ""
        return postToDaemon("show-menu", userInfo: [
            "items": absPath,
            "x": x,
            "y": y,
            "selection": selection,
            "title": title,
        ])
    }

    /// `wand daemon --reload` — the manual trigger for the reload a config
    /// save already causes.
    @MainActor
    static func daemonReload(_: CLIKit.Invocation) -> CLIKit.Outcome {
        postToDaemon("reload")
    }

    /// `wand daemon --quit`.
    @MainActor
    static func daemonQuit(_: CLIKit.Invocation) -> CLIKit.Outcome {
        postToDaemon("quit")
    }

    /// Post `cmd` to the running daemon via DistributedNotificationCenter.
    /// Refuses (exit 3) if no daemon is running so the user doesn't get a
    /// silent no-op.
    private static func postToDaemon(_ cmd: String,
                                     userInfo: [String: Any]? = nil) -> CLIKit.Outcome {
        guard isServerRunning() else {
            return .fail(CLIKit.ExitCode.daemonNotRunning, noDaemonMessage)
        }
        DistributedNotificationCenter.default().postNotificationName(
            .init(controlNotificationName),
            object: cmd,
            userInfo: userInfo,
            deliverImmediately: true
        )
        return .ok()
    }

    /// What every verb that needs a running daemon says without one (exit
    /// 3): `daemon --reload` / `--quit` / `--show` and `tome --open`.
    static let noDaemonMessage =
        "wand: no daemon running — start it with `wand` (or `WAND_DEBUG=1 wand`) first"

    /// `path` with `~` expanded and made absolute against the current
    /// directory.
    static func absolutePath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return expanded.hasPrefix("/")
            ? expanded
            : FileManager.default.currentDirectoryPath + "/" + expanded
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

    /// `true` when another wand server process is currently
    /// running. Uses `pgrep` (part of macOS — no extra deps).
    /// Self-aware: this process's own pid is excluded so a
    /// client-mode invocation doesn't mis-detect itself.
    static func isServerRunning() -> Bool {
        let myPid = ProcessInfo.processInfo.processIdentifier
        // Covers both raw SwiftPM builds (`.build/debug/wand` etc.)
        // and the bundled `Wand.app/Contents/MacOS/wand`.
        let patterns = ["/Contents/MacOS/wand", "\\.build/.*/wand"]
        for pattern in patterns {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            p.arguments = ["-f", pattern]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch {
                // pgrep itself unavailable → can't tell. Assume
                // alive so we don't false-positive a "no daemon"
                // message on broken systems.
                return true
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8)
            else { continue }
            let pids = text.split(separator: "\n")
                .compactMap { Int32($0) }
            if pids.contains(where: { $0 != myPid }) { return true }
        }
        return false
    }
}
