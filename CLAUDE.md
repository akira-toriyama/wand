# CLAUDE.md

Guidance for working in this repository — only the constraints and
workflows that hold **today**. The design narrative lives in
[docs/architecture.md](docs/architecture.md), the planned failsafe
layers in [docs/safety-roadmap.md](docs/safety-roadmap.md), the
vocabulary in [docs/glossary.md](docs/glossary.md); don't paste
their content back here.

## Terminology

All UI / config terminology follows [`docs/glossary.md`](docs/glossary.md) —
use the canonical names (**cast**, **tome**, assist card, badge,
trail, fire burst, fire decal, chomp, line-pet, non-activating panel,
child panel, tome entry, tome layout, dynamic submenu, AX target,
external trigger, excludes, …), **not** the `Don't call it:` synonyms.
Adding or renaming a term lands in the same PR as the code change.

The same lockstep covers the CLI verb surface and the TOML table
names: prose and help text use the live forms (`wand <domain> --<verb>`;
`[[cast.cursor.rule]]` / `[[cast.focused.rule]]` / `[[tome.cursor.item]]`).
The retired flag CLI and the dropped `[[cast.rule]]` / `[[tome.item]]`
headers may appear only in the parser's migration-warning paths, never
as canonical examples.

## What this is

`wand` — macOS daemon for **cursor-anchored mouse automation**. Two
trigger families coexist on one daemon, with an external entry point
for event-driven daemons to share the same tome UI:

- **cast** (right-button + drag, the original "stroke" feature):
  draw a shape; the recogniser turns it into a `LURD` string; rules
  fire actions.
- **tome** (middle-click, opt-in via `[tome].enabled`): a
  **non-activating NSPanel** of `[[tome.cursor.item]]` rows near the
  cursor, sharing cast's action vocabulary; never takes keyboard
  focus.
- **`wand tome --open`** (external trigger CLI): an upstream trigger
  posts items + point + selection over DNC and the daemon pops the
  same panel against the frontmost app. **Spine exception** — no
  button-down moment.

Both native triggers share the **single invariant**: actions dispatch
to the window the cursor was over **at button-down time**, never to
whichever has focus by the time the action runs. The why and the
per-action mechanics are in
[docs/architecture.md](docs/architecture.md#the-cursor-anchored-spine).

Names:
- repo + binary + bundle + brand: `wand`, `com.wand.wand`,
  `Wand.app`
- config: `~/.config/wand/config.toml`
- log / status: `/tmp/wand.{log,status}`
- DNC channel: `com.wand.app.control`
- shell-action env vars: `WAND_*` (`WAND_TARGET_*`, `WAND_SELECTION`, …)
- Swift modules: `WandCore` / `WandAdapterMacOS` / `WandAdapterTest`
  / `WandApp`

The domain term "stroke" (a drawn gesture) survives in identifiers
like `minStrokePx`, `onStrokeEnd`, "stroke recognition" — that's
the concept, not the project name. Don't rename those.

Architecturally a sibling of
[facet](https://github.com/akira-toriyama/facet) and
[focusfx](https://github.com/akira-toriyama/focusfx): Swift 6,
macOS 26+, three-layer hexagonal split.

## Build / run

```sh
swift build                  # compile (CommandLineTools works)
swift test                   # tests — needs Xcode (XCTest); fails on CLT
.build/debug/wand --help   # smoke test
.build/debug/wand config --validate
./setup-signing-cert.sh      # once — persistent self-signed cert so the TCC grant survives rebuilds
./run.sh                     # ./package.sh + open Wand.app (sets WAND_DEBUG)
./run.sh --dev               # → Wand-dev.app / com.wand.wand.dev, co-exists with a brew install
./stop.sh                    # kill everything wand
```

Same XCTest constraint as facet — CommandLineTools alone can't
run tests; let CI cover them. `swift build` is the bar locally.

`@main enum WandApp` lives in
[Sources/WandApp/Main.swift](Sources/WandApp/Main.swift)
(NOT top-level code in a `main.swift`) so XCTest's executable-target
`@testable import` keeps working once test coverage of the CLI lands.
**Don't reintroduce a `main.swift` file** — same trap as facet /
ws-tabs.

## Non-obvious constraints — read before editing

### Layer rules (the spine of the project)

- **3 layers are non-negotiable**: `WandCore` is pure logic
  (CoreGraphics OK, NO AppKit / NO CGEvent / NO AX).
  `WandAdapterMacOS` wraps the OS (CGEventTap, AX,
  CGEvent post, NSRunningApplication) and is the *only* place
  those types appear. `WandAdapterTest` is the synthetic
  counterpart for end-to-end recognition tests.
  Crossing layers always means there's a missing protocol.
- **`MouseSource` is the seam**:
  [Sources/WandCore/MouseSource.swift](Sources/WandCore/MouseSource.swift)
  declares the protocol; the Controller only ever sees
  `MouseSource`. Real vs synthetic is picked at app startup.
  Adding a new mouse-input strategy means a new `MouseSource`
  conformer in an Adapter module — never a `#if` in Core.
- **The tome trigger has its own seam**: `TomeSource`
  protocol in `WandCore`, `MacOSTomeSource` in `WandAdapterMacOS`
  ([Sources/WandAdapterMacOS/TomeTap.swift](Sources/WandAdapterMacOS/TomeTap.swift)).
  It's a separate `CGEventTap` from `MacOSMouseSource` — keep the two
  taps separate so the right-button-drag mask never has to also
  carry middle-click. On a non-AX surface the tap substitutes the
  `Target(bundleID: "", pid: 0, …)` sentinel rather than suppressing
  the menu — don't turn that into a `nil` / early return; the
  Desktop path depends on it
  ([architecture.md → Tome panel](docs/architecture.md#tome-panel)).
- **`TomePanel` lives in `WandAdapterMacOS` too**
  ([Sources/WandAdapterMacOS/TomePanel.swift](Sources/WandAdapterMacOS/TomePanel.swift)).
  Don't promote it to a separate module — same reasoning as
  `CastOverlay`. The root panel must stay a `NonActivatingPanel`
  (`canBecomeKey = false` + `.nonactivatingPanel`); native NSMenu's
  diagonal-cursor tolerance is deliberately NOT reproduced. How the
  tree, icons, dynamic items, and checkmark state are built is in
  [architecture.md → Tome panel](docs/architecture.md#tome-panel).
- **`NSTrackingArea` MUST use `.activeAlways`** in `ItemRow`. wand
  is `LSUIElement` and the panel is non-activating, so
  `.activeInActiveApp` resolves to "never" and `mouseEntered` never
  fires — silently breaks hover highlight AND hover-to-expand. Cost
  us a debugging cycle once; the regression test is: open a folder
  row by hovering it (don't click — there's no click handler on
  folder rows).
- **Dynamic items expand at hover time, never at panel-open, and
  never cache** — the shell runs only when the user actually opens
  the submenu and re-runs on each re-open. `{line}` is untrusted —
  same caveat as `WAND_TARGET_TITLE`. Every error shape collapses
  to a placeholder row so the user always sees something.
- **`BoundedShell` is the shared synchronous-with-timeout shell
  runner** ([Sources/WandAdapterMacOS/BoundedShell.swift](Sources/WandAdapterMacOS/BoundedShell.swift)).
  Used by the state resolver in `PanelLayout` and the
  `filter-shell` evaluator the Controller wires into `Matcher`.
  Returns `.exited(stdout, exitCode)` / `.timeout` / `.spawnFailed`.
  All main-thread callers pass a budget short enough that the
  caller doesn't feel laggy.
- **Filter chain in `Matcher.passesFilter`** — three predicates,
  ordered cheapest first: `apps` glob → `filter-title` glob →
  `filter-shell` predicate. The shell predicate is injected from
  the App layer (`Controller.shellEvaluator(for:)`) so `Matcher`
  stays in Core (no AppKit / Foundation Process dependency).
  `Matcher.candidates()` is the one place that skips title /
  shell entirely — it runs per-sample for the overlay's assist
  hint, and any extra work blows the frame budget. Net: the
  cast trail can paint a rule as "reachable" that ends up
  rejected at button-up; deliberate trade-off, documented at the
  call site.
- **The cast-trail overlay lives in `WandAdapterMacOS`**, not a
  separate View module. It's four files around one `TrailView`:
  [CastOverlay.swift](Sources/WandAdapterMacOS/CastOverlay.swift)
  (the `CastOverlay` facade + `TrailView`'s state, stroke
  tracking, draw dispatch, and HUD layout),
  [TrailView+StyleRenderers.swift](Sources/WandAdapterMacOS/TrailView+StyleRenderers.swift)
  (the `[cast.overlay.trail].style` presets and their shared
  geometry), [TrailView+Particles.swift](Sources/WandAdapterMacOS/TrailView+Particles.swift)
  (exit animations, emitters, the redraw tick), and
  [HUDContentView.swift](Sources/WandAdapterMacOS/HUDContentView.swift)
  (paints cards / badge / armed decoration from `TrailView`'s
  layouts — holds no state). Stored properties stay in
  `CastOverlay.swift`; a new renderer or effect goes in the
  matching extension file, never a fifth file per style.
  It's the project's only on-screen UI; it's pure AppKit/CG rendering
  fed by the event-tap sample stream, so it belongs in the macOS
  adapter rather than justifying a facet-style View layer. Core stays
  UI-free — trail points cross the seam as plain `CGPoint`. **Don't
  promote it to its own module** unless a second UI surface appears.
  `MacOSMouseSource.onSample` / `onStrokeEnd` are the (non-`@Sendable`,
  main-thread-only) hooks that feed it; they're deliberately separate
  from the protocol's `@Sendable` wand `handler` so they can capture
  the non-Sendable overlay.
- **Shared adapter helpers** live in three single-purpose files; the
  invariants behind each are easy to regress if duplicated, so reach
  for these instead of re-implementing:
  - [Sources/WandAdapterMacOS/CGTrigger.swift](Sources/WandAdapterMacOS/CGTrigger.swift) —
    `Trigger.Button` → CGEvent mask / type / button number, and
    `CGModifier.flags` for the strict-equality modifier check both
    taps use.
  - [Sources/WandAdapterMacOS/ScreenCoords.swift](Sources/WandAdapterMacOS/ScreenCoords.swift) —
    CG (Y-down) ↔ Cocoa (Y-up) conversion. Flipping about the
    primary screen height is correct for ALL displays; **don't
    derive the flip per-call from `NSScreen.main.frame.height`** —
    that breaks on multi-display setups where the cursor sits
    outside the primary.
  - [Sources/WandAdapterMacOS/AppIconCache.swift](Sources/WandAdapterMacOS/AppIconCache.swift) —
    `(bundleID) → (localizedName, resized NSImage)` keyed cache.
    `NSRunningApplication.runningApplications(withBundleIdentifier:)`
    is 5–20 ms per call on a busy machine; cache invalidates via
    `NSWorkspace.didTerminateApplicationNotification`.

### The cursor-anchored spine — DO NOT regress this

The design narrative — why button-down, how each action type
reaches the target — is written once, in
[docs/architecture.md → The cursor-anchored spine](docs/architecture.md#the-cursor-anchored-spine).
Don't re-explain it here or in README; this section only lists the
constraints that keep it true:

- The target is captured at **button-down time**, NOT at button-up
  and NOT at dispatch. `AXTarget.resolveAt(point:)` is the single
  resolution point — don't add a second one.
- **`Target` is a value type** in
  [Sources/WandCore/Models.swift](Sources/WandCore/Models.swift).
  Don't put `AXUIElement` inside it — Core must stay free of
  Application Services types. The adapter keeps the live AX handle
  in a side-table keyed by `(pid, windowID)` and looks it up at
  dispatch time; the serialised `Target` is what flows through Core.
- `.key(...)` must raise the **specific window**
  (`Dispatch.raiseSpecificWindow`) before posting the keystroke.
  Raising only the app, or posting first, lands the key on
  whichever window last had focus — the failure mode the spine
  exists to avoid, recreated inside dispatch.
- `.ax(...)` skips raising entirely. Prefer it for close / minimize /
  zoom.
- **Env-var contract (wand#137)**: the contract is defined in
  [docs/glossary.md → env-var contract](docs/glossary.md#env-var-contract)
  and the variable list users read is the comment above the rule
  tables in [config.toml](config.toml). `Dispatch.execute(extraEnv:)`
  enforces the `WAND_` prefix (drops non-conforming keys loudly).
  New trigger families add one var each (`$WAND_SHELF_FILES` /
  `$WAND_SHELF_COUNT` for bolt, `$WAND_CLIPBOARD` / `$WAND_URL`
  reserved).
- **`wand tome --open` is the documented spine exception** — no
  button-down moment exists, so `Controller.handleShowMenu`
  ([Sources/WandApp/Controller.swift](Sources/WandApp/Controller.swift))
  resolves the target via `NSWorkspace.frontmostApplication`. Keep
  the carve-out there: the native trigger families (cast, middle-
  click tome) never take that path. `$WAND_SELECTION` is the only
  extra env var it adds; `WAND_TARGET_*` is still populated, from
  the frontmost app.

### Safety invariants — DO NOT regress this

wand grabs low-level mouse via CGEventTap. A bug, a crash, or a
swallowed event maps directly to **"the user's PC is now
unusable"** — the worst possible outcome for a tool whose own
positioning is "mouse enhancement". Three failure modes contradict
wand's reason for existing:

- left click cannot be released (stuck mid-drag)
- right click cannot be released (stuck mid-stroke)
- DnD cannot be released (synthetic mouseUp lost, or tap holds the
  drag stream)

**`[failsafe]` is a mandatory config block.** Missing block → wand
refuses to start, and `wand config --validate` flags it as fatal.
This is the one deliberate inversion of the clamp-to-default rule.
The rationale is written once, in the `[failsafe]` block comment of
[config.toml](config.toml) — keep it there; README and this file
only point at it.

**What ships today** is `FailsafeMonitor`
([Sources/WandAdapterMacOS/FailsafeMonitor.swift](Sources/WandAdapterMacOS/FailsafeMonitor.swift)):
the button-hold timeout (`mouse-hold-timeout-seconds`) and the
emergency release key (`emergency-release-key`, a passive
`NSEvent` global monitor whose release sequence is idempotent and
logs only when it actually released something — an empty log is
healthy). Each knob's behaviour is documented on the key in
config.toml.

**Rules that hold now, regardless of roadmap:**

- Nothing in wand posts a synthetic mouseDown, ever. Synthetic
  mouseUp is allowed only behind a `CGEventSource.buttonState`
  precondition, in one place — today that place doesn't exist.
- The cast tap must never swallow mouseUp on any error path; a
  crashed daemon is recoverable (the OS uninstalls the tap), a
  held mouseUp is not.
- Adding a trigger family (bolt, scry, anything future) goes
  through the checklist in
  [docs/safety-roadmap.md](docs/safety-roadmap.md), which also
  records the three PLANNED layers (`--release-all`, tap-internal
  invariants, tap watchdog). Never cite a PLANNED item as
  available.

### Configuration

- **`config.toml` at the repo root is the source-of-truth
  template**. Users `curl` it into `~/.config/wand/config.toml`
  (see [README.md](README.md) Configuration section).
  **The app only reads it** — never writes, never auto-generates
  an example, never persists runtime overrides. Same policy as
  facet: the file is the only thing the user has to look at to
  know what wand will do.
- **There is no settings GUI** — by design. Don't propose
  adding NSPanel-based preferences. The user can already see
  every option in one TOML file. Memory: facet's
  `config-default-behavior` pattern.
- **All TOML keys clamp out-of-range / unknown values to defaults**
  rather than rejecting. A typo can never break cast
  recognition — the rule with the typo silently drops, the rest
  still load. `wand config --validate` is the explicit verification
  path.
- **Breaking schema changes are OK when adding / reshaping
  features.** wand is config.toml-driven with no users beyond
  whoever ran the `curl` template line. Don't preserve retired
  key shapes with shims or migration warnings — rename in place,
  drop the old form, and update the bundled `config.toml` in the
  same PR.
- **Value-convention discipline.** The three value shapes (`"off"`
  for a disabled enum, `""` for an inherit-from-theme string, `[]`
  for an empty array) are defined once, under "Value conventions"
  in the header of [config.toml](config.toml). Pick the matching
  shape when adding a field; don't introduce a parallel `"none"` or
  let a fourth convention drift in.
- **Prefer the nested-sub-block style** when a config feature has
  multiple knobs that share a domain — keys live inside the
  sub-block that owns them (`[foo].color` + `[bar].color`), even if
  some keys repeat across sub-blocks, rather than one top-level key
  bleeding into both. This is a *want / better*, not a *must*. The
  exception is a setting that genuinely spans both sub-blocks and
  would invite drift if duplicated — `[cast].intensity` (scales
  both `[cast.overlay.cards]` and `[cast.fire.burst]`) and
  `[exclude].apps` (applies to both cast rules and tome entries)
  live at the higher scope on purpose; the comment at the call site
  explains why. Default to the nested form, and justify in a
  comment when promoting a key upward.
- **The same discipline applies to the CLI** — breaking changes to
  the verb surface are OK, and the loud-reject policy is the CLI's
  counterpart of clamp-to-default. Both are spelled out under
  `### CLI surface` below.

### TOML parser and action vocabulary

- **TOML parsing is delegated to swift-toml-edit's `Toml` module**
  (the family's one TOML implementation); wand reads its config via
  `Toml.parseFlat` in [Sources/WandCore/Config.swift](Sources/WandCore/Config.swift),
  which natively supports the arrays-of-tables
  (`[[cast.cursor.rule]]` / `[[cast.focused.rule]]` /
  `[[tome.cursor.item]]`). Don't hand-roll a parser again. The
  dotted-key action style (`action-type` + `action-keys` /
  `action-verb` / `action-cmd` / `action-url`) is a convention, not
  a parser limitation.
- **Action vocabulary**: `key` (keystroke after `raise`), `ax`
  (verb in `Action.axVerbs` — no focus switch), `shell` (env vars
  carry the target), `url` (`NSWorkspace.shared.open` — handles
  `https://`, `file://`, and any custom scheme an installed app
  advertises). Adding a new variant means: a case on `Action` in
  [Sources/WandCore/Models.swift](Sources/WandCore/Models.swift),
  a parse branch in
  [Sources/WandCore/Config.swift](Sources/WandCore/Config.swift)
  `parseAction`, a dispatch branch in
  [Sources/WandAdapterMacOS/Dispatch.swift](Sources/WandAdapterMacOS/Dispatch.swift),
  and a string in `actionDescription`
  ([Sources/WandApp/Commands+Cast.swift](Sources/WandApp/Commands+Cast.swift),
  the `cast --test` formatter). The compiler's exhaustive-switch
  error flags any forgotten site.

### Recognition algorithm

The algorithm itself (dominant-axis quantisation, the `L U R D`
alphabet, coalescing) is described once in
[docs/architecture.md → Recognition](docs/architecture.md#recognition);
the code is [Sources/WandCore/Recognition.swift](Sources/WandCore/Recognition.swift).
Constraints:

- **Y axis grows UP**. `dy > 0` ⇒ `.up`. Don't flip this; the
  test fixture (`testStraightDownThenRight`) pins the convention.
  Adapter samples come from `CGEvent.location` (CG global coords,
  Y-down) with a sign flip applied in
  [Sources/WandAdapterMacOS/EventTap.swift](Sources/WandAdapterMacOS/EventTap.swift)'s
  `flipY`. **Do not "simplify" by switching to
  `NSEvent.mouseLocation`** — when the tap swallows drag events
  AppKit never processes them, so the cursor cache that backs
  `NSEvent.mouseLocation` freezes at the button-down position and
  every sample reports the same coords. We learned this in M2's
  first-run (samples=600, max|dx|=0).
- **Tunable via `[cast].min-stroke-px`** in config.toml,
  clamped 4..200 by `WandConfig.parse`.

### Logging

- **The logger is sill's `LogKit`**: one process-wide
  `log = Log(app: "wand")` in
  [Sources/WandCore/Logging.swift](Sources/WandCore/Logging.swift),
  so the Adapter and App modules reach it without crossing layer
  rules. `log.line` always writes `/tmp/wand.log`; `log.debug`
  only when `WAND_DEBUG` is in the environment at launch (presence
  is the signal — run.sh sets it; a brew/raw launch leaves it unset
  and stays quiet. There is no `--debug` flag). With `WAND_DEBUG`
  set, both levels also mirror to stderr so foreground users see
  events live. Don't write a second logger or a stderr mirror here —
  a missing ability goes to sill's LogKit.
- **Config warnings go through `ConfigWarnings.warn`**
  ([Sources/WandCore/ConfigWarnings.swift](Sources/WandCore/ConfigWarnings.swift)),
  never `log.line` directly: each is a `config: …` log line, and
  `ConfigWarnings.collect { … }` also hands them back to its caller.
  That is how `config --validate` / `tome --validate` print every
  clamp / drop / typo on stderr and count them for the summary.
- **Use `log.debug` liberally** in EventTap / dispatch hot paths.
  It costs one bool check when disabled (the message is not built).
  Skip per-sample logging (mouse-moved fires too often even with
  the gate).

### Debugging — how Claude Code observes a running daemon

wand is **headless** (`LSUIElement`, no Dock icon, no window).
The agent cannot "look at the screen" to see what it's doing — so
the daemon is built to be debuggable entirely from the terminal.
The workflow:

1. **Run in the foreground with `WAND_DEBUG=1`** so events stream live:
   `WAND_DEBUG=1 .build/debug/wand`. This enables `log.debug` and
   mirrors every log line to stderr in addition to
   `/tmp/wand.log`. (run.sh sets `WAND_DEBUG` for the `.app` launch
   automatically.)
2. **Tail the log** from a second shell: `tail -f /tmp/wand.log`.
   This is the single source of observability — there is nothing
   else to inspect.
3. **Read the trace.** A cast that fires end-to-end logs, in
   order:
   ```
   event-tap: down at (x, y) → com.google.Chrome (pid …, wid …)
   event-tap: up — samples=512, pattern=DR
   controller: recognised DR on com.google.Chrome
   controller: → rule "close tab"
   dispatch.key: cmd+w → com.google.Chrome (pid …, wid …)
   ```
   Each missing line localises the failure to one stage
   (capture → recognition → match → dispatch).
4. **Interpret the diagnostics** in the "no stroke recognised" line
   (`samples=N, max|dx|=…, max|dy|=…, threshold=…`):
   - `samples=1` → the drag never streamed; the user clicked
     without moving, **or** a virtual-HID layer is eating
     `.rightMouseDragged` (see below).
   - `max|dx|`/`max|dy|` both `< threshold` → real motion but too
     small; raise sensitivity or draw bigger.
   - `target=nil` (with a recognised pattern) → cursor was over a
     non-AX surface (Dock, menu bar, desktop); the cast is
     dropped on purpose.
5. **Isolate recognition** with `wand cast --record` — it streams
   `pattern=… samples=… max|dx|=… target=…` to stdout for every
   stroke and fires **no actions**, so you can confirm the
   capture+recognition half without side effects. (Refuses if the
   daemon is already running — they'd fight over the tap.)
6. **Check config** with `wand config --validate` (exit 0 + rule count +
   warning count; 1 when config.toml is unparseable, breaks the schema
   or has no `[failsafe]` block). Every parser warning (clamp / drop /
   typo) prints on stderr as a `wand: …` line as well as going to
   `/tmp/wand.log`, so the user sees them without tailing the log.

**Known external interference to suspect first:** virtual-HID
remappers (Karabiner-Elements, Logitech Options, some KVMs) can
deliver button-held motion as `.mouseMoved` instead of
`.rightMouseDragged`, or swallow the drag entirely. The classic
symptom is `samples=1` on every stroke. wand masks `.mouseMoved`
to survive this; if a new "no samples" report appears, check
what's intercepting the HID stream before touching the tap code.

**AX grant after rebuild:** `swift build` ad-hoc re-signs the
binary, which can drop the Accessibility grant — the symptom is
`event-tap: tapCreate failed` in the log and no events at all.
Re-grant in System Settings, or use the persistent cert
(`setup-signing-cert.sh`) so the grant survives. Use
`wand config --doctor` (its Daemon line names the pid holding
`/tmp/wand.lock`) to see what's running and `./stop.sh` to clear
stray instances before relaunching.

### Bundle / signing

- **Bundle id is `com.wand.wand`** (set in
  [Info.plist](Info.plist)). Why the Accessibility grant is keyed
  to the signing identity, and how the persistent self-signed cert
  keeps it across rebuilds and `brew upgrade`, is explained once in
  the header of [setup-signing-cert.sh](setup-signing-cert.sh)
  (including why the cert never shows in
  `find-identity -v -p codesigning`). [package.sh](package.sh)'s
  header explains the `--dev` flavour (`Wand-dev.app` /
  `com.wand.wand.dev`, a separate TCC entry beside a Homebrew
  install). Point at those headers instead of restating them.
- **`LSUIElement = true`** — no Dock icon, no menubar item. The
  daemon is intentionally invisible.

### CLI surface

- **Domain-verb surface (yabai-style).** wand is invoked
  `wand <domain> --<verb> [--<modifier> VALUE …]`; bare `wand` is
  server mode. Breaking changes to the verb surface are OK (no
  third-party tooling depends on it). Verbose logging is the
  `WAND_DEBUG` env var, not a flag — there is no `--debug` (passing it
  exits `2`).
- **The grammar is one table: `WandApp.grammar`**
  ([Sources/WandApp/Main.swift](Sources/WandApp/Main.swift)), a sill
  `CLIKit.Grammar`. CLIKit derives everything else from it — how argv
  resolves, which handler runs, `--help` (whole and per domain),
  `--version`, every usage error (exit `2`, one `wand: …` line ending
  in the help that answers it) and the EXIT CODES table. The rules
  (one verb per domain, a modifier only on the verbs that list it,
  `requires`, arity, negative numbers as values, did-you-mean) are
  sill's: `Sources/CLIKit/CLIKit.swift` and the adoption guide
  [`docs/clikit.md`](https://github.com/akira-toriyama/sill/blob/main/docs/clikit.md).
  wand keeps the vocabulary, the summaries, what a value MEANS
  (`--at` must be two finite numbers, `cast --test`'s PATTERN must be
  one the recogniser can produce — both exit `2`) and each handler.
  **To add a verb or a flag, add it to the grammar** and to the route
  table in `CLITests` — never an `if argv.contains(...)`, never a
  hand-written help line. README and docs/architecture.md point at
  `wand --help` rather than copying it — keep it that way.
- **Exit codes are the family floor**: `0` ok, `1` the command failed
  (an invalid config, a failed `--doctor` check, an unusable items
  file, `--resign` could not sign), `2` usage, `3` no daemon running —
  and, wand's one extra use, `cast --record` while one *is* (tap
  conflict). The help's EXIT CODES table says the same.
- **Single `exit()` site: `CLIKit.finish`.** Handlers return a
  `CLIKit.Outcome` (`.ok(text)` / `.fail(code, "wand: …")` /
  `.code(n)` when the handler already printed); `main` calls
  `CLIKit.dispatch` and hands the outcome to `CLIKit.finish`.
  `CLITests` (WandAppTests) dispatches argv without exiting. The two
  `exit()` calls in `runServer` are intentional (a missing
  `[failsafe]` block refuses startup with `1`; the app loop's end) —
  do NOT scatter `exit()` across handlers.
- **`wand config --doctor`** is sill CLIKit's `DoctorReport` (the
  family's one layout and `--json` shape): `✓` / `✗` verdicts for
  Accessibility (`AXTarget.isTrusted()`), Config (the same decision as
  `config --validate`), the cast event tap and, with `[tome].enabled`,
  the tome tap (`canInstallTap()` — a listen-only tap created and torn
  down), `·` facts for the daemon (DaemonKit's `doctorCheck`: running
  with its pid, or not — a lock file that cannot be read fails), tuning
  and rules. Exit 1 when a verdict fails.
  **`wand cast --test PATTERN [APP]`** dry-runs `Matcher` against
  config (no event tap touched).
- **The daemon and its CLI meet through `WandApp.link`**, a sill
  `DaemonKit.DaemonLink`
  ([Sources/WandApp/Control.swift](Sources/WandApp/Control.swift),
  sill `docs/daemon-link.md`). Liveness is a lock, never a process
  search: `runServer` claims `/tmp/wand.lock` (`flock`, held until the
  process ends, however it ends) before anything else, and a second
  daemon exits `1` naming the pid that holds it (with the formula's
  `keep_alive`, launchd retries it every 10 s and the log says why). A
  client verb asks the lock first; `cast --record` refuses while anyone
  holds it, or when the lock cannot be read. The answer does not
  depend on how the daemon was started (a brew symlink, the bundle, a
  SwiftPM build) — don't bring back `pgrep`.
- **`daemon --reload` / `daemon --quit` / `tome --open` talk to the
  running daemon over Distributed Notification Center**
  (`com.wand.app.control`, frozen) through the link's `send`, and
  `Controller.installCLIControl` is the link's one `observe`,
  switching over `ControlCommand` — same pattern as facet. Don't
  invent a different IPC. `tome --open` posts the `show-menu`
  command (a wire constant, not a CLI flag) carrying a
  `TomeOpenRequest` as userInfo (`items`/`x`/`y`/`selection`/`title`,
  frozen keys). They exit `3` if no daemon is running. `tome --open` reads and checks the items file first (exit
  `1` when it is unreadable or yields no rows), so a bad file is
  reported by the CLI, not dropped silently by the daemon.
  `daemon --resign` needs no running daemon: it re-signs the installed
  bundle with the persistent identity and (re)starts the daemon — a
  one-shot recovery after `brew install` / upgrade drops the TCC
  grant.
- **`daemon --show` is one-way the other direction**: DNC can't reply,
  so the daemon rewrites a small status file (`/tmp/wand.status`, the
  link's `statusPath`) on start / reload / each recognised cast, and
  `daemon --show` prints it (rule count, trigger, last gestures,
  counters, last reload) — only while a daemon holds the lock, because
  the file outlives the daemon. Don't reach for a request/response
  IPC — the file is enough.
- **Config auto-reload**: sill's `FileWatcher` (FileWatch), armed in
  `runServer` ([Sources/WandApp/Commands+Server.swift](Sources/WandApp/Commands+Server.swift))
  BEFORE the first load, calls `controller.reload(cause: "file-change")`
  once per save. It follows the path (in-place write, atomic save,
  delete + re-create), waits for a missing `config.toml` or
  `~/.config/wand/` without creating either, and a sibling written
  into the directory (the schema sidecar) is not a change. Its state
  changes log as `config-watch: …`. `daemon --reload` is the manual
  trigger for the same `reload`.
- **Login auto-start**: the Homebrew formula's `service do` block
  (`brew services start wand`) runs the bundle's executable via
  launchd; `keep_alive` is safe because an un-granted start doesn't
  crash (the app loop stays up).

## Conventions

- **Commit messages**: gitmoji-driven — `<:gitmoji:>[(<scope>)][!] <subject>`,
  where the leading `:code:` IS the type (the Conventional `<type>` word is
  retired; legacy `<type>(scope):` tokens are accepted and ignored by the lint,
  so old history still passes). The repo's [glyph.toml](glyph.toml) is the
  machine source of truth; the prose rules are the fleet
  [CONTRIBUTING.md](https://github.com/akira-toriyama/.github/blob/main/CONTRIBUTING.md).
  Install the local hook once per clone: `glyph hook install`.
- **Docs are English-only and code-first** — follow the fleet
  [doc-consistency policy](https://github.com/akira-toriyama/.github/blob/main/docs/doc-consistency-policy.md)
  (no stored translations — a JA reader translates the EN docs on
  demand; truth lives in the code/CLI, docs point to it).
- After source edits, **`swift build` must pass** before
  finishing a turn.

## References

The external material behind the architecture (AX / CGEventTap /
CGWindowList APIs, the TOML spec, the MGLAHK prior art) is listed
with review dates in
[docs/architecture.md → References](docs/architecture.md#references),
next to the decisions it informed. Commit-convention references are
the fleet [CONTRIBUTING.md](https://github.com/akira-toriyama/.github/blob/main/CONTRIBUTING.md).

## Shared libraries (atelier)

This app sits on the swift app family's shared libraries (plan:
[atelier](https://github.com/akira-toriyama/atelier)). A responsibility a
shared lib owns is **extended on the library side, never reimplemented here**
(the north star: never again say "imitate facet's theme"). The exact
module → target wiring is canonical in [Package.swift](Package.swift).

- **[sill](https://github.com/akira-toriyama/sill)** — shared theming / CLI
  foundation. Design → [`docs/DESIGN.md`](https://github.com/akira-toriyama/sill/blob/main/docs/DESIGN.md).
  wand uses: `Palette` / `Effects` (line-pets, border) / `CLIKit` (CLI
  grammar) / `ConfigSchema` (taplo schema) / `LogKit` (the logger) /
  `FileWatch` (config hot reload) / `DaemonKit` (the daemon's link to its
  CLI: the lock, the DNC post, the status file).
- **[swift-toml-edit](https://github.com/akira-toriyama/swift-toml-edit)** —
  the family's only TOML implementation (`Toml` module, a Swift port of
  toml_edit). wand uses it to parse config.toml.

**Don't be self-contained — a sharing candidate goes to sill as a PR**: before
implementing app-side, ask "would this become redundant across 2+ apps?" — if
so, consider a sill PR (no over-generalization either; zero-debt ≠ share
everything).

## Roadmap board (GitHub Projects)

Issue handling (the aggregate Project "roadmap" #5, Inbox as the default
lane, the Status flow, `Closes #N`) is family-wide policy. Canonical doc →
https://github.com/akira-toriyama/atelier/blob/main/docs/roadmap-board.md
