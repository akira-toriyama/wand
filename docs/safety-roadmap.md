# Safety roadmap — the five layers of defense

Design record for wand's failsafe architecture. The constraints that
hold **today** are in [CLAUDE.md → Safety invariants](../CLAUDE.md);
this file keeps the WHY of every planned layer on record so the PR
that eventually lands it doesn't re-derive the design. Each layer is
marked SHIPPED or PLANNED; a PLANNED item must not be referenced
anywhere else as if it were available.

wand grabs low-level mouse via CGEventTap. A bug, a crash, or a
swallowed event maps directly to **"the user's PC is now unusable"**
— the worst possible outcome for a tool whose own positioning is
"mouse enhancement". The rules below apply to every current trigger
family (cast, tome) and every future one (bolt, aura, scry, …). The
three PC-inoperable failure modes they guard against are listed in
CLAUDE.md.

## Five layers of defense

The full target architecture. Layers 1 and 2 ship today
(`FailsafeMonitor`, which the daemon and `wand cast --record` both run),
and so does layer 4 except for one check; layers 3 and 5 are tracked
follow-ups. Don't lean on any single layer; combine
them so one failure mode can't cascade.

1. **Button-hold timeout** — `[failsafe].mouse-hold-timeout-seconds`.
   If any mouse button stays `down` longer than the timeout, the
   daemon force-posts a mouseUp at the current cursor position.
   Catches both wand-origin stuck states and external HID layers
   (Karabiner-Elements / Logitech Options / KVMs) that drop the
   real up event. The trigger button of a cast is the exception: the
   cast tap swallowed its down, so the system reads it as up and
   there is nothing to release. The tap ends the stroke instead:
   nothing fires, no mouseUp is posted, motion reaches the apps
   again, and the button's real up passes through (`FailsafeCastTests`).
   SHIPPED.
2. **Emergency release key** — `[failsafe].emergency-release-key`,
   default `"esc"`. Implemented via
   `NSEvent.addGlobalMonitorForEvents` (passive observer — Esc
   still flows to the underlying app, so modals / cancels keep
   working). The release sequence is **idempotent**: releasing an
   un-held button is a no-op, so the firehose of normal Esc
   presses is harmless. A cast in progress ends the same way as in
   layer 1. Only logs `log.line` when it *actually*
   released something, so an empty log = healthy. SHIPPED.
3. **CLI escape hatch** — `wand --release-all` over the existing
   DNC channel. Works from a second shell / ssh / a keyboard
   shortcut app when the mouse itself is unusable. PLANNED — not
   yet wired; do not reference as if available.
4. **Tap-internal invariants** (see below). SHIPPED for the two
   places that post mouse events. The re-check after a mouseUp is
   PLANNED: it lands with bolt, which is itself PLANNED.
5. **Tap watchdog** — `[failsafe].tap-watchdog-interval-sec`.
   `CGEventTap` can be disabled by the OS under load; the daemon
   periodically checks and reinstalls. `wand config --doctor` flags any
   button held longer than the timeout and suggests
   `--release-all`. PLANNED — neither the config key nor the
   watchdog exists yet.

## Tap-internal invariants (code level)

These apply to every code path in the daemon that posts mouse events.
There are two:

| Where | What it posts | What it requires first |
|---|---|---|
| `replayClick` in [`EventTap.swift`](../Sources/WandAdapterMacOS/EventTap.swift) | the down and the up of a trigger click that drew no stroke | both events exist |
| `postMouseUp` in [`FailsafeMonitor.swift`](../Sources/WandAdapterMacOS/FailsafeMonitor.swift) | the mouseUp of a held button, on the hold timeout or on Esc | `CGEventSource.buttonState` reads the button as down |

`git grep -n 'CGEvent(' Sources` lists them, together with the
keystroke that `Dispatch.swift` posts. The scripts under `scripts/`
also post mouse events, from their own process: they draw the gestures
for the demo pictures.

- **A mouseUp posted on its own is the single most dangerous code
  path.** Before posting, check `CGEventSource.buttonState`: if it's
  already `false` (user released naturally), skip the post. bolt (the
  planned shake-to-shelf trigger) also re-checks after its post and
  retries once if the button is still down: PLANNED. `FailsafeMonitor`
  has no such re-check. Its hold timeout keeps polling, and posts again
  when the button stays down for another full timeout.
- **A tap must never swallow a mouseUp whose down it let through, nor
  any mouseUp on an error path.** This holds for the cast tap and the
  tome tap. A crashed daemon is recoverable (the OS auto-uninstalls the
  tap); a tap that holds the mouseUp is not. The button then stays
  pressed for the app and for the system, and the mouseUp that
  `FailsafeMonitor` posts to release it ends in the same tap. Audit
  every CGReturn / error branch in
  [`EventTap.swift`](../Sources/WandAdapterMacOS/EventTap.swift) and
  [`TomeTap.swift`](../Sources/WandAdapterMacOS/TomeTap.swift) to confirm
  mouseUp always reaches AppKit. The tome tap leaves the decision to
  [`ButtonSwallow`](../Sources/WandCore/ButtonSwallow.swift), which
  sees nothing but the button's own events (`ButtonSwallowTests`).
  `TomeTapTests` and `FailsafeCastTests` feed events to the taps
  themselves.
- **No "synthetic-down-in-flight" state** in the daemon. If wand
  crashes between a synthetic down and the matching synthetic up, the
  OS has no way to recover. So a posted down never waits for a later
  event to bring its up. `replayClick` is the only place that posts a
  mouseDown: it creates both events first, then posts the up right
  after the down, in the same call. It cannot be left out. The cast tap
  swallows the trigger's down before it can know whether a stroke
  follows, so without the replay a plain right click would never reach
  the app. Crashing at any other moment is safe because the OS
  uninstalls the tap and every real event flows through.

## Adding a new trigger family

Every new trigger (planned bolt's left-drag-shake, planned scry's
AX observation, anything future) goes through this checklist:

1. If the daemon crashes mid-trigger, can the user still use the
   mouse normally?
2. Does the trigger post synthetic mouse events? If yes, only
   mouseUp, and only after a `buttonState` precondition check. Add it
   to the table above. `replayClick` stays the only mouseDown.
3. Is the trigger's progress state cleared by the emergency
   release sequence? Wire it into the release path.
4. Does `wand config --doctor` report the trigger's health? Add a probe.

## Re-checking the PLANNED markings

Before promoting any item above to SHIPPED, or before citing one as
available, measure:

```sh
rg -n -i 'release-all|tap-watchdog|\bbolt\b|\bscry\b' Sources Tests
```

Zero hits means the PLANNED markings are still current (last
measured 2026-09-04; `FailsafeMonitor`'s own `installHoldWatchdog`
is layer 1, not layer 5).
