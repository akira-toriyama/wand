// Wires MouseSource → Recognition → Matcher → Dispatch, plus the
// daemon's half of the link (Control.swift) that `daemon --reload` /
// `daemon --quit` / `tome --open` post on. Lives in App (not Core)
// because adapter selection and IPC are startup concerns.
// `@unchecked Sendable` because `config` mutation lives only on the
// main thread (stroke handler + DNC observer both run there).

import AppKit
import DaemonKit
import Foundation
import Gesture
import ScreenCoords
import WandCore
import WandAdapterMacOS

public final class Controller: @unchecked Sendable {

    private let source: MouseSource
    /// Optional tome tap — created at init only when
    /// `cfg.tome.enabled` was true at startup, so the second
    /// CGEventTap isn't even allocated when the user hasn't opted in.
    /// Like the `[cast]` trigger keys, the tome's button / modifiers are baked
    /// into the tap at install; flipping them needs a daemon restart
    /// (surfaced in `daemon --show` as pending-restart).
    private let tome: TomeSource?
    /// Mutated by `reload()` on the main thread. The stroke handler
    /// reads `self.config` per-event (not captured locals) so a
    /// reload takes effect on the very next stroke without
    /// reinstalling the event tap. Exposed read-only so the overlay's
    /// `onSample` closure reads the same live snapshot — otherwise
    /// the assist tooltips would stay frozen at startup rules while
    /// dispatch already saw the new ones.
    public private(set) var config: WandConfig
    /// Last few recognised gestures (newest last), for `wand daemon --show` —
    /// a ring buffer big enough to read out "user drew DR then D then DRU"
    /// while diagnosing remotely.
    private var recentGestures: [String] = []
    private let recentGesturesCap = 5
    /// Counters surfaced via `daemon --show`. Numbers survive between gestures
    /// so a remote agent can see "the daemon HAS seen events" even when
    /// no recent gesture matches.
    private var counterRecognised = 0
    private var counterDispatched = 0
    private var counterNoRule = 0
    private var counterExcluded = 0
    /// `shown` only increments when the menu actually appears (items
    /// remain after filtering). A middle-click on the Dock / desktop
    /// where no items qualify is a no-op, not a "shown" event.
    private var counterTomeShown = 0
    private var counterTomeDispatched = 0
    /// Same semantics as `Tome*` but for the external `tome --open`
    /// entry point (event-driven daemons posting via IPC).
    private var counterShowMenuShown = 0
    private var counterShowMenuDispatched = 0
    /// Session-only DnD sort override for the tome panel (wand#127):
    /// panel path ("" = root; nested levels join folder names with
    /// U+001F, see `PanelTree.childPath`) → the node-id order the
    /// user last dragged that level into. Deliberately NOT
    /// persisted — discarded on config reload (the config's document
    /// order is the durable truth; persistence is a tracked follow-up
    /// on swift-toml-edit's surgical writer) and on daemon restart.
    /// Only the native middle-click path reads it; `tome --open`
    /// items files are caller-owned and skip the override.
    private var tomeOrder: [String: [String]] = [:]
    /// Session-only context-menu deletes for the tome panel (wand#128):
    /// panel path (same U+001F keying as `tomeOrder`) → node ids the
    /// user deleted at that level. Deliberately NOT persisted —
    /// discarded on config reload and daemon restart (persistence to
    /// config.toml is a tracked follow-up on swift-toml-edit's
    /// surgical writer). Only the native middle-click path reads it.
    private var tomeHidden: [String: Set<String>] = [:]
    /// Last reload timestamp + cause, surfaced via `daemon --show`.
    private var lastReload: (when: Date, cause: String) =
        (Date(), "initial-load")
    /// Frozen at init so we can diff later edits against startup. A
    /// `[cast]` trigger change or `overlay.enabled = false → true` only
    /// takes effect on restart; `daemon --show` flags the divergence so
    /// users notice without needing to scan the log.
    private let startupConfig: WandConfig
    /// Fires after `reload()` swaps the in-memory config, with the new
    /// snapshot. Used by the overlay wiring to hot-apply `[cast.overlay]`
    /// changes (colours, badge toggles, blur, …) without a restart.
    public var onConfigChanged: ((WandConfig) -> Void)?
    /// Fires immediately after a gesture rule's action has been
    /// dispatched, with the button-up point in CG global coords
    /// (Y-down). Used by the decal manager wiring to drop a post-fire
    /// splatter at the cursor — kept as an opt-in hook (rather than
    /// hard-coded in `handle`) so a decal manager isn't required by
    /// the type and so test builds can ignore it.
    public var onGestureFire: (@Sendable (CGPoint) -> Void)?

    public init(source: MouseSource,
                tome: TomeSource? = nil,
                config: WandConfig) {
        self.source = source
        self.tome = tome
        self.config = config
        self.startupConfig = config
    }

    public func start() {
        let tomeBit = tome == nil ? "" :
            ", tome=\(config.tome.trigger.button.rawValue)"
            + " (\(config.tome.items.count) item(s))"
        log.line("controller: start — \(config.rules.count) rule(s), "
                 + "minStrokePx=\(config.recognition.minStrokePx), "
                 + "trigger=\(config.trigger.button.rawValue)"
                 + tomeBit)
        source.start { [weak self] event in
            self?.handle(event)
        }
        tome?.start { [weak self] event in
            // Tome fires on the event-tap main thread; menu popup
            // and dispatch both need the main actor.
            MainActor.assumeIsolated {
                self?.handleTome(event)
            }
        }
        installCLIControl()
        writeStatus()
    }

    public func stop() {
        source.stop()
        tome?.stop()
    }


    private func handle(_ event: WandEvent) {
        let cfg = config
        let target = event.target
        if Matcher.isExcluded(bundleID: target.bundleID, by: cfg.excludeApps) {
            counterExcluded += 1
            log.line("controller: excluded app \(target.bundleID)")
            writeStatus()
            return
        }
        let dirs = Recognition.recognize(samples: event.samples,
                                          minStrokePx: cfg.recognition.minStrokePx)
        guard !dirs.isEmpty else {
            // Reachable only if EventTap and Controller disagree on
            // recognition — i.e. either threshold drift after reload, or
            // a real bug. Either way it's worth surfacing without WAND_DEBUG.
            log.line("controller: EventTap delivered but Recognition "
                     + "found 0 directions on \(target.bundleID) "
                     + "(samples=\(event.samples.count), "
                     + "minStrokePx=\(cfg.recognition.minStrokePx)) — ignored")
            return
        }
        counterRecognised += 1
        let pattern = dirs.patternString
        log.line("controller: recognised \(pattern) on \(target.bundleID)")
        let evalShell = shellEvaluator(for: target)
        let rule = Matcher.match(pattern: pattern, target: target,
                                 rules: cfg.rules, evalShell: evalShell)
        record("\(pattern) on \(target.bundleID)"
               + (rule.map { " → \"\($0.name)\"" } ?? " (no rule)"))
        guard let rule else {
            counterNoRule += 1
            let n = Matcher.candidates(prefix: pattern,
                                       bundleID: target.bundleID,
                                       rules: cfg.rules,
                                       isFocusedFallback: target.isFocusedFallback).count
            log.line("controller: no rule matched \(pattern) for "
                     + "\(target.bundleID) — check `apps` filter in "
                     + "config.toml (\(n) prefix candidate(s))")
            writeStatus()
            return
        }
        counterDispatched += 1
        log.line("controller: → rule \"\(rule.name)\"")
        writeStatus()
        Dispatch.execute(rule.action, on: target)
        // Notify the decal-manager wiring (if any). Button-up point is
        // the last sample's location; cursor-anchored callers don't
        // need the target since the decal lives in its own click-
        // through window above all apps.
        //
        // `Sample.p` is Y-flipped (EventTap.flipY's `-p.y` trick)
        // because Recognition was written against a Y-up convention
        // and only ever inspects relative motion. The fire callback
        // lives in the App layer next to AppKit / CGEvent code which
        // expects standard CG global coords (Y-down, origin = top-
        // left of the primary display) — re-flip here so the
        // callback's parameter actually matches the CG convention
        // its name implies. Skipping this step silently shifts the
        // fire point by `2 * realCgY` and lands the decal/burst
        // window in dead space outside every NSScreen.frame.
        if let lastP = event.samples.last?.p {
            onGestureFire?(CGPoint(x: lastP.x, y: -lastP.y))
        }
    }

    @MainActor
    private func handleTome(_ event: TomeEvent) {
        let cfg = config
        // Filter once: pass the result to `present` so the menu
        // builder doesn't repeat the work. `counterTomeShown`
        // increments only when the menu actually has items to show
        // — a click on the Dock / desktop is a "trigger" but not a
        // "shown" event, so the counter stays honest.
        let evalShell = shellEvaluator(for: event.target)
        let visibleItems = Matcher.itemsFor(
            target: event.target, items: cfg.tome.items,
            excludes: cfg.excludeApps, evalShell: evalShell)
        log.line("controller: tome fired on \(event.target.bundleID) "
                 + "— \(visibleItems.count)/\(cfg.tome.items.count) item(s) "
                 + "visible")
        record("tome on \(event.target.bundleID) "
               + "(\(visibleItems.count) item(s))")
        guard !visibleItems.isEmpty else { writeStatus(); return }
        counterTomeShown += 1
        writeStatus()
        // Capture the focused element's selected text at button-down
        // time, so shell actions can read it via `$WAND_SELECTION` —
        // same env-var contract the `tome --open` external path
        // already honours, now native too. Captured once at button-
        // down (not at menu-close): the user's selection at the
        // moment they triggered the menu is what they intended to
        // act on.
        let selection = AXTarget.selectedText()
        if let sel = selection {
            log.line("controller: tome captured $WAND_SELECTION = "
                     + "\(sel.count) char(s)")
        }
        let env: [String: String] = selection.map { ["WAND_SELECTION": $0] } ?? [:]
        TomePanel.present(
            filteredItems: visibleItems,
            target: event.target,
            cocoaPoint: appKitPoint(fromCG: event.point,
                                    primaryHeight: NSScreen.primaryHeight),
            layout: cfg.tome.layout,
            shortcutBadge: cfg.tome.row.shortcutBadge,
            iconChip: cfg.tome.row.iconChip,
            fontSize: cfg.tome.row.fontSize,
            openAnim: cfg.tome.animation.open,
            closeAnim: cfg.tome.animation.close,
            border: cfg.tome.decoration.border,
            borderCycleMs: cfg.tome.decoration.cycleMs,
            borderWidth: cfg.tome.decoration.borderWidth,
            shadow: cfg.tome.decoration.shadow,
            linePets: cfg.tome.decoration.linePets,
            palette: wandTomePalette(cfg.tome.theme),
            themeName: cfg.tome.theme,
            orderOverride: tomeOrder,
            onReorder: { [weak self] path, order in
                self?.tomeOrder[path] = order
                // The raw key is "\u{1F}Folder\u{1F}Sub" (always-
                // prefix shape) — drop the leading separator and
                // join with "/" so the log line stays printable.
                let shown = path.isEmpty
                    ? "(root)"
                    : path.split(separator: Character("\u{1F}"),
                                 omittingEmptySubsequences: false)
                          .dropFirst()
                          .joined(separator: "/")
                log.line("controller: tome DnD sort saved for "
                         + "\"\(shown)\" "
                         + "(\(order.count) row(s), session-only)")
            },
            hiddenOverride: tomeHidden,
            onDelete: { [weak self] path, id in
                self?.tomeHidden[path, default: []].insert(id)
                let shown = path.isEmpty
                    ? "(root)"
                    : path.split(separator: Character("\u{1F}"),
                                 omittingEmptySubsequences: false)
                          .dropFirst()
                          .joined(separator: "/")
                log.line("controller: tome delete saved for "
                         + "\"\(shown)\" — \(id) (session-only)")
            }
        ) { [weak self] item, target in
            self?.counterTomeDispatched += 1
            log.line("controller: → tome entry \"\(item.name)\"")
            self?.writeStatus()
            Dispatch.execute(item.action, on: target, extraEnv: env)
        }
    }

    /// External-trigger entry point. Wired in by `tome --open` —
    /// an upstream trigger (a chord hotkey, or a text-selection
    /// observer) posts a DNC
    /// notification carrying an items-TOML path, a Cocoa screen
    /// point, and an optional selection text. We resolve the target
    /// via `NSWorkspace.frontmostApplication` (the **cursor-anchored
    /// spine is intentionally bypassed here** — external triggers
    /// don't have a button-down moment), build the tome panel (`TomePanel.present`) from
    /// the parsed items, and pop it up. `$WAND_SELECTION` is exported
    /// to any shell action chosen from the resulting menu.
    @MainActor
    func handleShowMenu(itemsPath: String,
                        cocoaPoint: NSPoint,
                        selection: String?,
                        title: String? = nil) {
        let cfg = config
        guard let text = try? String(contentsOfFile: itemsPath, encoding: .utf8) else {
            log.line("controller: tome --open: items file unreadable "
                     + "at \(itemsPath) — request dropped")
            return
        }
        let parsed: TomeItemsFile
        do {
            parsed = try WandConfig.parseItems(text)
        } catch {
            log.line("controller: tome --open: items file at \(itemsPath) is not "
                     + "parseable (\(error)) — request dropped")
            return
        }
        guard !parsed.items.isEmpty else {
            log.line("controller: tome --open: items file at \(itemsPath) "
                     + "yielded 0 items — request dropped")
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bid = app.bundleIdentifier else {
            log.line("controller: tome --open: no frontmost app — "
                     + "request dropped")
            return
        }
        // Use the CLI --title when given; otherwise fetch the frontmost
        // app's focused window title via AX. It reaches the action-cmd
        // side as $WAND_TARGET_TITLE. The AX fetch is a snapshot at
        // menu-open time — apps with slow AX responses can collapse it
        // to an empty string, so a trigger that needs certainty passes
        // --title itself.
        let resolvedTitle = title
            ?? AXTarget.focusedWindowTitle(pid: app.processIdentifier)
        let target = Target(pid: app.processIdentifier,
                            bundleID: bid, title: resolvedTitle,
                            frame: .zero, windowID: 0)
        let evalShell = shellEvaluator(for: target)
        let visible = Matcher.itemsFor(target: target, items: parsed.items,
                                        excludes: cfg.excludeApps,
                                        evalShell: evalShell)
        log.line("controller: tome --open (external trigger) on "
                 + "\(bid) at \(cocoaPoint) — "
                 + "\(visible.count)/\(parsed.items.count) item(s) visible"
                 + ", layout=\(parsed.layout.rawValue)"
                 + (selection == nil ? ""
                    : ", $WAND_SELECTION=\(selection!.count) char(s)"))
        record("show-menu on \(bid) (\(visible.count) item(s))")
        guard !visible.isEmpty else { writeStatus(); return }
        counterShowMenuShown += 1
        writeStatus()
        // Capture selection in the closure so Dispatch can export it
        // as an env var — keeps the `TomePanel.present` signature trigger-
        // agnostic (no `selection` field on items or menu state).
        let env: [String: String] = selection.map { ["WAND_SELECTION": $0] } ?? [:]
        TomePanel.present(
            filteredItems: visible,
            target: target,
            cocoaPoint: cocoaPoint,
            layout: parsed.layout,
            shortcutBadge: cfg.tome.row.shortcutBadge,
            iconChip: cfg.tome.row.iconChip,
            fontSize: cfg.tome.row.fontSize,
            openAnim: cfg.tome.animation.open,
            closeAnim: cfg.tome.animation.close,
            border: cfg.tome.decoration.border,
            borderCycleMs: cfg.tome.decoration.cycleMs,
            borderWidth: cfg.tome.decoration.borderWidth,
            shadow: cfg.tome.decoration.shadow,
            linePets: cfg.tome.decoration.linePets,
            palette: wandTomePalette(cfg.tome.theme)
        ) { [weak self] item, target in
            self?.counterShowMenuDispatched += 1
            log.line("controller: → show-menu item \"\(item.name)\"")
            self?.writeStatus()
            Dispatch.execute(item.action, on: target, extraEnv: env)
        }
    }

    /// Build a `ShellFilterEval` closure scoped to `target`. The
    /// closure runs `filter-shell` commands via `BoundedShell.run`
    /// with a tight 100 ms budget and the same `WAND_TARGET_*` env
    /// shape `Action.shell` exports — so a filter shell can inspect
    /// the window title / bundle id / frame the same way an action
    /// shell would. Returns true (visible) only when the child
    /// exits 0 inside the budget; anything else (non-zero, timeout,
    /// spawn fail) hides the item.
    private func shellEvaluator(for target: Target) -> ShellFilterEval {
        let env: [String: String] = [
            "WAND_TARGET_BUNDLE_ID": target.bundleID,
            "WAND_TARGET_PID": String(target.pid),
            "WAND_TARGET_TITLE": target.title,
            "WAND_TARGET_FRAME":
                "\(Int(target.frame.minX)),\(Int(target.frame.minY)),"
                + "\(Int(target.frame.width)),\(Int(target.frame.height))",
        ]
        return { cmd in
            switch BoundedShell.run(cmd, timeoutMs: 100, env: env) {
            case .exited(_, let exitCode): return exitCode == 0
            case .timeout, .spawnFailed:   return false
            }
        }
    }

    private func record(_ entry: String) {
        recentGestures.append(entry)
        if recentGestures.count > recentGesturesCap {
            recentGestures.removeFirst(recentGestures.count - recentGesturesCap)
        }
    }


    /// Re-read `~/.config/wand/config.toml` and swap the in-memory
    /// config. Rules, excludes, every `[cast.recognition]` timing knob, and
    /// (mostly) the full `[cast.overlay]` block apply live. Two transitions
    /// require a full daemon restart, since the underlying object was
    /// never created at startup (or is baked into `tapCreate`'s mask):
    ///   - `[cast]` trigger keys (button / modifiers)
    ///   - `[cast.overlay].enabled = false → true` when the window was
    ///     never instantiated
    /// Both are flagged here and surfaced in `daemon --show` as
    /// `pending-restart`.
    ///
    /// A file that is not TOML (a half-typed save) changes nothing: the
    /// running config stays, and `daemon --show` says why.
    public func reload(cause: String = "manual") {
        let new: WandConfig
        do {
            new = try WandConfig.load()
        } catch {
            log.line("controller: reload (\(cause)) refused — config.toml is not "
                     + "parseable (\(error)); keeping the running config")
            lastReload = (Date(), "\(cause), refused: config.toml is not parseable, \(error)")
            writeStatus()
            return
        }
        // A1: warn on schema violations at hot-reload too, matching the daemon
        // startup path (runServer) — an edit that introduces a typo'd key or
        // out-of-range value while the daemon runs is otherwise silent until
        // restart. Warn only; load() above already clamped/dropped, so `new`
        // stays a usable config (never reject/throw/exit on reload).
        WandConfig.warnSchemaViolations(
            (try? String(contentsOfFile: WandConfig.path, encoding: .utf8)) ?? "")
        let oldRules = config.rules.count, newRules = new.rules.count
        if new.trigger != config.trigger {
            log.line("controller: reload — [trigger] changed; full restart "
                     + "required to apply (the event mask is baked into the "
                     + "running tap at startup)")
        }
        if new.overlay.enabled && !startupConfig.overlay.enabled {
            log.line("controller: reload — [overlay].enabled was false at "
                     + "startup so no overlay window exists; flipping to "
                     + "true now needs a full daemon restart")
        }
        if new.tome.enabled != startupConfig.tome.enabled {
            log.line("controller: reload — [tome].enabled toggled "
                     + "(\(startupConfig.tome.enabled) → "
                     + "\(new.tome.enabled)); the tap is installed at "
                     + "startup, restart required to apply")
        }
        if new.tome.trigger != startupConfig.tome.trigger {
            log.line("controller: reload — [tome].trigger changed; "
                     + "the event mask is baked into the running tap, "
                     + "restart required to apply")
        }
        // Session DnD sort override dies with the config that bred it
        // — after a reload the config's document order is the truth
        // again (wand#127 acceptance: reload discards the override).
        if !tomeOrder.isEmpty {
            tomeOrder.removeAll()
            log.line("controller: reload — tome DnD sort override "
                     + "discarded (session-only)")
        }
        // Session context-menu deletes die with the config too
        // (wand#128 acceptance: reload restores deleted rows).
        if !tomeHidden.isEmpty {
            tomeHidden.removeAll()
            log.line("controller: reload — tome session deletes "
                     + "discarded (session-only)")
        }
        config = new
        lastReload = (Date(), cause)
        log.line("controller: reload (\(cause)) — "
                 + "\(oldRules) → \(newRules) rule(s)")
        source.updateConfig(new)
        onConfigChanged?(new)
        writeStatus()
    }


    private func writeStatus() {
        let fmt = ISO8601DateFormatter()
        let recent = recentGestures.isEmpty
            ? "(none yet)"
            : recentGestures.enumerated()
                .map { "  \($0.offset + 1). \($0.element)" }
                .joined(separator: "\n")
        // Restart-required diff against startup. Two cases:
        // - the `[cast]` trigger keys are baked into `tapCreate`'s event mask
        // - overlay.enabled = false → true: the window was never
        //   created at startup, so applyConfig has nothing to show
        var pending: [String] = []
        if config.trigger != startupConfig.trigger {
            pending.append("[cast] button/modifiers")
        }
        if config.overlay.enabled && !startupConfig.overlay.enabled {
            pending.append("[cast.overlay].enabled = false→true")
        }
        if config.tome.enabled != startupConfig.tome.enabled {
            pending.append("[tome].enabled "
                + "\(startupConfig.tome.enabled)→\(config.tome.enabled)")
        }
        if config.tome.trigger != startupConfig.tome.trigger {
            pending.append("[tome] button/modifiers")
        }
        let pendingLine = pending.isEmpty
            ? ""
            : "\npending-restart: \(pending.joined(separator: ", "))"
        let tomeLine = config.tome.enabled
            ? "\ntome=on (button=\(config.tome.trigger.button.rawValue), "
              + "items=\(config.tome.items.count), "
              + "shown=\(counterTomeShown), "
              + "dispatched=\(counterTomeDispatched))"
            : "\ntome=off"
        // `show-menu` line surfaces only after the external trigger
        // has fired at least once — keeps `daemon --show` quiet for users
        // who haven't wired an external trigger.
        let showMenuLine = counterShowMenuShown > 0
            ? "\nshow-menu: shown=\(counterShowMenuShown), "
              + "dispatched=\(counterShowMenuDispatched)"
            : ""
        let rec = config.recognition
        let overlayState = config.overlay.enabled ? "on" : "off"
        let s = """
        pid=\(ProcessInfo.processInfo.processIdentifier)
        rules=\(config.rules.count)
        trigger=\(config.trigger.button.rawValue)
        min-stroke-px=\(rec.minStrokePx)
        max-segment-ms=\(rec.maxSegmentMs)
        cancel-reversals=\(rec.cancelReversals)
        cancel-window-ms=\(rec.cancelWindowMs)
        overlay=\(overlayState)\(tomeLine)\(showMenuLine)
        counters: recognised=\(counterRecognised) \
        dispatched=\(counterDispatched) \
        no-rule=\(counterNoRule) excluded=\(counterExcluded)
        last-reload=\(fmt.string(from: lastReload.when)) \
        (\(lastReload.cause))\(pendingLine)
        recent:
        \(recent)
        """
        do {
            try WandApp.link.writeStatus(s)
        } catch {
            log.line("status: cannot write \(WandApp.link.statusPath) — \(error)")
        }
    }


    /// Every command a client posts over the link (sill DaemonKit) reaches
    /// this on the main actor. The switch is exhaustive, so a command the
    /// CLI can post and the daemon does not handle cannot compile; a wire
    /// string this build does not know (a newer client) is logged and
    /// ignored.
    private func installCLIControl() {
        WandApp.link.observe { [weak self] message in
            log.line("ipc: cmd=\(message.command)")
            guard let command = ControlCommand(rawValue: message.command) else {
                log.line("ipc: unknown command \"\(message.command)\" — ignored")
                return
            }
            switch command {
            case .quit:   NSApp.terminate(nil)
            case .reload: self?.reload(cause: "ipc")
            case .showMenu:
                guard let request = TomeOpenRequest(message) else {
                    log.line("ipc: show-menu missing required keys "
                             + "(items, x, y) — dropped")
                    return
                }
                self?.handleShowMenu(
                    itemsPath: request.itemsPath,
                    cocoaPoint: NSPoint(x: request.x, y: request.y),
                    selection: request.selection,
                    title: request.title)
            }
        }
    }
}
