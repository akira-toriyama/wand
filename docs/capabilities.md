# wand capability table (the sill-migration baseline)

What wand can do **today**, written down before its UI moves onto sill, so every
migration step has a fixed thing to be measured against. The rule it serves:
**a migration never removes a capability.** A row of this table leaves only by an
explicit decision of the maintainer, recorded on the row itself (what was decided,
when, and why).

- **Measured at:** wand `main` `5bcece5`, sill pinned at `10.4.0`. `Sources`,
  `config.toml`, `config.schema.json`, `packaging` and `package.sh` are identical to
  release `v12.1.0`.
- **How:** read from the source, the committed schema and the CI log. **Nothing here
  was exercised on a Mac for this document.** A row that a task proves wrong is
  corrected in that task's pull request.
- **Who reads it:** each task that replaces a surface copies the rows of that surface
  into its acceptance list, ports the behavior into tests before it deletes the old
  implementation, and checks the rows again on the VM gate.

Terms follow [glossary.md](glossary.md). Sizes are in points. `k` is the
[intensity](glossary.md#intensity) multiplier: 0.6 / 1.0 / 1.6 / 2.5 for `subtle` /
`normal` / `bold` / `wild`.

## 1. Surfaces and what renders them today

Everything that is not a SwiftUI view, a sill part, or one of sill's three AppKit
floors (the IME edit core, the non-activating window shell, selectable rich text) has
to move.

| Surface | What the user sees | Rendered by today | Target |
|---|---|---|---|
| trail | the line that follows the cursor during a cast | `TrailView.draw(_:)` in one `NSWindow` over the union of all displays | SwiftUI in a sill `OverlayShell` |
| badge | the target app's icon at the point where the stroke started | `HUDContentView.draw(_:)` | SwiftUI |
| assist cards | the directions reachable from here, and the card that fires on release | `HUDContentView.draw(_:)` over an `NSVisualEffectView` masked to the card shapes | SwiftUI over a sill backdrop |
| no-match banner | `GAME OVER` at the cursor | `TrailView.draw(_:)` | SwiftUI |
| chomp | corridor, pellets, face and ghost in place of the trail | `ChompRenderer`, called from `TrailView.draw(_:)` | sill chomp part driven by the stroke |
| fire burst | particles at the cursor when a cast fires | `BurstManager`: one `NSWindow` and one `CAEmitterLayer` per fire | sill `OverlayShell` + a sill particle part |
| fire burst, `arcade-score` | a rising `+N` | `ArcadeScoreManager`: one `NSWindow` and one `CATextLayer` per fire | sill `OverlayShell` + a sill score part |
| fire decal | an ink splatter that stays, then fades | `DecalManager`: one `NSWindow` and one `DecalView.draw(_:)` per fire | sill `OverlayShell` + `InkSplatterView` |
| tome panel and child panels | the tome entries, in one of three tome layouts | `NonActivatingPanel` + `NSStackView` + `ItemRow` | sill window shell + sill list / toolbar parts |
| tome decoration | border, line-pets, shadow | `CALayer` border, `TomePetsView.draw(_:)`, the window's shadow | SwiftUI stroke or `AnimatedBorderView`, `LinePetsView` |
| row context menu | `Delete` on a tome entry | sill `ThemedMenu` | done |

## 2. Cast: what is drawn during the stroke

| Capability | Notes |
|---|---|
| The overlay covers every display, lets clicks through, and shows over full-screen apps and on every Space | level `.screenSaver` |
| `[cast.overlay].enabled = false` turns off everything in this section; the fire burst and the fire decal still run | |
| Two trail colors: match color while the shape reaches a rule, no-match color once it does not | |
| Trail color tokens: a color name, hex, `accent`, `rainbow`, `neon`, `splatoon`; an empty value takes the theme's color | `rainbow` and `neon` cycle in `color-cycle-ms`; `splatoon` picks one ink per stroke |
| Outline behind the trail | `color-outline`; an empty value takes the theme's, and `system` has none |
| Eight trail styles: `normal`, `dashed`, `dotted`, `pixel`, `ascii`, `rainbow-road`, `arrow`, `paws` | for `pixel`, `ascii` and `rainbow-road`, `width` counts cells or glyphs across the line; `normal`, `dashed` and `dotted` glow in the trail color |
| During a stroke outside the chomp theme, the trail and the no-match banner redraw only when the cursor moves | with the cursor still, `rainbow`, `neon` and the blink stop |
| `straighten-on-turn` snaps finished segments to the axis; off draws the raw cursor path | recognition is the same either way |
| After a fire the trail holds, then fades | `final-hold-ms`; the fade starts at 66%; `0` clears the trail at once; with `straighten-on-turn` the last segment snaps to its axis first |
| The badge, the cards and the no-match banner stay inside the rectangle around all displays | near the edge between two displays, one of them can span both |
| The overlay draws in the dark appearance, whatever the system's setting | its window is `darkAqua` |
| Badge with the target app's icon | corner radius 10, 2 pt border in the trail's current color, pop-in 0.85 → 1.0 in 0.15 s (`anim-enabled`) |
| One assist card per next direction, placed on that side of the cursor, plus a separate card for the rule that fires on release | the firing card picks a corner that overlaps no other card |
| At most six reachable rules are listed | arrows show the remaining strokes only |
| A card row is `arrow [icon] name`; icons scale with `font-size` | the next arrow is larger, bold and in the match color |
| The firing card is filled in the match color and carries the target app's icon | `fires-app-icon`; 50% opaque, 78% without the blur; under the chomp theme it has the other cards' background and a rainbow border |
| The theme sets the color of the cards' text and border | border 1 pt, 3 pt under the chomp theme; under `neon` it cycles, under `splatoon` it takes the ink of the stroke |
| Card background: the theme's body color over the blur; without the blur, black at 80% | `blur-enabled`; the blur is the `.menu` material cut to the card and badge shapes; `system` has no body color |
| Badge background: the theme's color at 95%; under `system`, the blur, or black at 80% without it | |
| Armed cue on the firing card: `pulse`, `glow`, `shake`, `sparkle`, `marching` | |
| Exit effect for cards that became unreachable (`cancel`) and for the card that fired (`fire`): `drop`, `rise`, `slide-left`, `slide-right`, `explode`, `vibrate`, `fade`, `fireworks`, `confetti`, `random` | 0.35 s; `vibrate` 0.45 s; `fireworks` and `confetti` 0.9 s; travel, shake and particle count scale with `k`; `random` draws again for each card |
| Line-pets walk the outline of the firing card | `[cast.overlay.cards].line-pets`; sill `drawLinePets`, 110 pt/s |
| No-match banner: `GAME OVER` in red with a yellow outline, on a black card with a yellow border | pops in over 0.14 s, then blinks at 2 Hz; above and right of the cursor; it goes when the shape matches again |
| A stroke that is cancelled or has expired shows the no-match color and its cards leave | |
| Animations ignore the system's Reduce Motion setting | sill's parts honor it, so moving onto them changes what a Reduce Motion user sees |

### Chomp theme

`[cast.chomp].size` multiplies the sizes below by 2 / 3 / 4.5 for `s` / `m` / `l`.

| Capability | Notes |
|---|---|
| The trail is a corridor of pellets, and a face follows the cursor and eats the bonuses it passes; plain pellets stay | pellet 4, pellet interval 14, corridor 32, wall 2.5, face radius 16, face lag 90 |
| The chomp theme fixes the trail's style, width and straightening | `[cast.overlay.trail]` values for these are ignored |
| Bonuses replace some pellets: a cherry, or the target app's icon | 4% each, fixed by position, so they do not flicker |
| Eating a bonus pops a `+N` score and flashes the walls in rainbow colors | 0.45 s |
| No match: the face turns into a ghost, the pellets dim to 30%, the walls flash red | flash 0.2 s |
| After a fire the face runs to the end of the trail and eats the app icon there | 1.10 s in all, in place of `final-hold-ms`; skipped when that is `0` or the target has no icon |

## 3. Cast: what is drawn when it fires

Both effects run at the cursor, in click-through windows, even when the overlay is off.

| Capability | Notes |
|---|---|
| `burst`: particles in five hues around the burst color | about 36·`k` particles at 220·`k` ± 70·`k` pt/s, falling at 80·`k` pt/s², gone after 0.9 s |
| `arcade-score`: `+100` … `+5000`, picked at random | 22 pt bold monospaced; rises 40 pt and fades in 0.8 s |
| Burst color, also the color of `arcade-score`: `trail`, `splatoon`, a name or hex; empty means `trail` | `[cast.fire.burst].color` |
| `ink-splatter` decal: 2 to 3 blots from ten inks, a new shape each time | holds for 66% of `duration-ms`, then fades; `size` is its width; not scaled by `k` |
| Fires in quick succession overlap; none cuts another short | one window per fire |

## 4. Tome

| Capability | Notes |
|---|---|
| Opens at the cursor without taking the keyboard; the app below keeps key and main | `canBecomeKey` is false |
| Flips or clamps at the screen edge; works on every display and over full-screen apps | level `.popUpMenu` |
| One tome panel at a time; opening another closes the first | |
| Tome entries come from `[[tome.cursor.item]]`, filtered by `apps`, `filter-title` and `filter-shell` in that order | no visible entry: no panel, and the click stays consumed |
| Over the Dock, the menu bar or the desktop, entries that match any app still show | |
| `list` layout: entries 240 wide and 26 high (38 with a subtitle), sections, separators, and a header with the target app's icon and name | entry heights scale by `font-size` / 13; the panel adds 5 pt on each side and has corner radius 8 |
| The tome draws in the dark appearance, whatever the system's setting | its panels are `darkAqua` |
| `toolbar` layout: a row of 34 pt icon buttons, name on hover | without an icon, an entry shows the first two letters of its name, and a group shows a blank button |
| `labeled-toolbar` layout: 28 pt pills with icon and name | |
| Hovering an entry fills it with the accent color | under `splatoon`, a random ink per entry; the theme also sets the text color, at rest and on hover |
| Entry decorations: chevron for a group, shortcut badge for `key` actions, `✓` / `–` state mark, icon chip | chevron and badge in the `list` layout only; badge and chip have switches in `[tome.row]` |
| `state = "shell:…"` runs each time the panel opens | 100 ms limit |
| Icons: emoji or one to two letters, `SF:`, `app:`, `favicon:`, `lucide:` / `phosphor:` / `tabler:` / `heroicons:`, or an image file | web icons are cached on disk and fetched at startup and reload; until then a placeholder symbol shows |
| `tint`, `tint-colors` and `icon-anim` (`bounce` / `pulse`) on `SF:` icons | |
| `group` nests entries; the child panel opens on hover, with no delay | right of a list (left at the screen edge), below a toolbar; a child panel is always a list |
| Hovering an entry without children closes the open child panel | |
| `dynamic` runs a shell command on hover and lists one entry per line of output | 500 ms limit, run again on every hover; failures show as one placeholder entry: `(timeout)`, `(error: exit N)`, `(spawn failed)`, `(no items)`, `(invalid dynamic)` |
| Click runs the entry's action, then closes the panel; clicking a group does nothing | |
| Closes on Esc and on a click of any button in another app | wand only observes both, so the app below receives them too |
| DnD sort: drag an entry to a new place in the same panel | list layout only; 2 pt insertion line, dragged entry at half opacity; lasts until reload or restart |
| Row context menu: right-click, `Delete` | list layout and button-opened tome only; lasts until reload or restart; the panel shrinks with its top edge fixed; deleting the last entry closes it |
| Open and close animations: `fade`, `pop` | 0.14 / 0.12 s and 0.18 / 0.14 s |
| Border effects: `rainbow` cycles in `color-cycle-ms`; `terminal`, `neon`, `splatoon`, `mono`, `vapor`, `chomp` are one still color each | `width` 1 to 10 |
| Line-pets walk around the outside of the root panel and of each child panel | 160 pt/s; `["chomp", "ghost"]` keeps the ghost behind the chomp |
| Optional window shadow | |
| Background: the theme's color, or the `.menu` blur when the theme has none | |
| `wand tome --open` opens the same panel with entries, layout and position from the caller, for the frontmost app | theme, fonts, animations and decoration come from `config.toml`; no DnD sort and no row context menu |

Known defects at this baseline:

- After a DnD sort inside a child panel, hovering its group again restores the old order
  (projects t-d847).
- A child panel always shows the shortcut badge and the icon chip:
  `PanelController.openChild` does not pass the two switches on.
- A `dynamic` entry shows no `subtitle` and plays no `icon-anim`. A web icon on it that is
  not cached stays a placeholder until the panel opens again.

## 5. Input, target and action

The UI migration does not touch these. They are listed so a rewrite of the call sites
cannot drop one.

| Capability | Notes |
|---|---|
| The target is the window under the cursor at button-down | [architecture.md](architecture.md#the-cursor-anchored-spine) |
| Over a surface with no AX target, `[[cast.focused.rule]]` rules run on the frontmost app | |
| A click of the trigger button without a stroke reaches the app below | the click is posted again |
| Back-and-forth motion cancels the stroke; a stalled segment expires it | `[cast.recognition]` |
| Actions: `key`, `ax`, `shell`, `url` | `shell` gets `WAND_TARGET_*`, plus `WAND_SELECTION` from a tome |
| `[exclude].apps` stops both the cast and the tome | in an excluded app the trail still draws, in the no-match color |
| Held-button timeout and emergency release key | `[failsafe]`; wand does not start without the block |
| An event tap that macOS disables is enabled again | a stroke in progress is dropped |
| Saving `config.toml` reloads it | a stroke in progress is dropped; the trigger buttons, `[tome].enabled`, and turning the overlay on need a restart, and `wand daemon --show` lists them as `pending-restart`; `[failsafe]` needs one too, and is not listed |

## 6. Keyboard and mouse

wand has one key of its own. A tome is driven with the mouse; no key moves through its
entries.

| Input | Where | Does |
|---|---|---|
| right button + drag | anywhere | cast (`[cast].button`, `modifiers`) |
| middle click | anywhere, with `[tome].enabled` | opens a tome (`[tome].button`, `modifiers`) |
| hover | tome entry | highlight; opens or closes a child panel |
| left click | tome entry | runs the action |
| left drag | tome entry, list layout | DnD sort |
| right click | tome entry, list layout | row context menu |
| click elsewhere | tome open | closes it |
| Esc | tome open | closes it |
| Esc | a mouse button is held down | releases the button (`[failsafe].emergency-release-key`) |

## 7. CLI

`wand --help` at `v12.1.0` is the list of verbs, modifiers and exit codes; the route
table in `CLITests` holds it. These verbs reach the UI:

| Verb | Holds |
|---|---|
| `wand tome --open` | opens a tome in the running daemon; exits `3` without a daemon and `1` on an items file that yields no entry |
| `wand cast --record` | prints each pattern, draws nothing, runs no action; refuses while the daemon runs |
| `wand daemon --reload` | the next stroke and the next tome use the new config |

## 8. Configuration keys

`config.schema.json` at `v12.1.0` holds every domain and default, and
`ConfigSchemaDriftTests` keeps it equal to the code. All of these keys keep their name,
domain, default and effect.

| Table | Keys | Section |
|---|---|---|
| `[failsafe]` | `mouse-hold-timeout-seconds`, `emergency-release-key` | 5 |
| `[exclude]` | `apps` | 5 |
| `[cast]` | `button`, `modifiers`, `intensity`, `theme` | 2, 3, 6 |
| `[cast.recognition]` | `min-stroke-px`, `max-segment-ms`, `cancel-reversals`, `cancel-window-ms` | 5 |
| `[cast.overlay]` | `enabled`, `blur-enabled`, `color-cycle-ms` | 2 |
| `[cast.overlay.trail]` | `color`, `color-no-match`, `color-outline`, `width`, `style`, `final-hold-ms`, `straighten-on-turn` | 2 |
| `[cast.overlay.badge]` | `enabled`, `size`, `anim-enabled` | 2 |
| `[cast.overlay.cards]` | `fire`, `cancel`, `armed`, `line-pets`, `font-size`, `fires-app-icon` | 2 |
| `[cast.overlay.no-match]` | `kind` | 2 |
| `[cast.chomp]` | `size` | 2 |
| `[cast.fire.burst]` | `kind`, `color` | 3 |
| `[cast.fire.decal]` | `kind`, `duration-ms`, `size` | 3 |
| `[[cast.cursor.rule]]`, `[[cast.focused.rule]]` | `name`, `pattern`, `apps`, `icon`, `filter-title`, `filter-shell`, `action-type`, `action-keys`, `action-verb`, `action-cmd`, `action-url` | 2, 5 |
| `[tome]` | `enabled`, `button`, `modifiers`, `layout`, `theme` | 4, 6 |
| `[tome.row]` | `font-size`, `shortcut-badge`, `icon-chip` | 4 |
| `[tome.animation]` | `open`, `close` | 4 |
| `[tome.decoration]` | `shadow`, `line-pets` | 4 |
| `[tome.decoration.border]` | `effect`, `color-cycle-ms`, `width` | 4 |
| `[[tome.cursor.item]]` | `name`, `group`, `separator-before`, `header`, `subtitle`, `icon`, `tint`, `tint-colors`, `icon-anim`, `state`, `apps`, `filter-title`, `filter-shell`, `dynamic`, `action-type`, `action-keys`, `action-verb`, `action-cmd`, `action-url`, `template-name`, `template-icon`, `template-action-type`, `template-action-keys`, `template-action-verb`, `template-action-cmd`, `template-action-url` | 4, 5 |

`[cast].theme` and `[tome].theme` take every sill theme plus wand's own `neon` and
`splatoon`, and `random`.

Color names in the config (`red`, `teal`, …) are macOS system colors, which differ
between light and dark. sill's `parseColorToken` maps names to fixed sRGB values and
does not know `teal`, `indigo`, `brown` or the `system*` names.

## 9. Distribution

| Route | Built by | What the user gets |
|---|---|---|
| Homebrew | `packaging/homebrew/wand.rb`, copied to the tap when a release is published | source build; `Wand.app` assembled in the formula, `wand` on the `PATH`, `brew services start wand` at login |
| from source | `package.sh` | `Wand.app` (`com.wand.wand`); `--dev` builds `Wand-dev.app` (`com.wand.wand.dev`), which runs next to the Homebrew one |
| GitHub release | `.github/workflows/release.yml`, which runs `package.sh` | `Wand.zip` |

- Both the formula and `package.sh` copy the binary and the icon only. Neither copies a
  SwiftPM resource bundle, so a sill part that loads one works from `.build` and fails
  in both shipped apps.
- The Accessibility grant follows the signing identity. `setup-signing-cert.sh` and
  `wand daemon --resign` keep it across rebuilds and upgrades.

## 10. AppKit inventory (where each class goes)

The view, window and layer code in `Sources` at this baseline, and the task on the board
([projects](https://github.com/akira-toriyama/projects)) that removes each.

| Class | File | Today | Goes to | Task |
|---|---|---|---|---|
| `TrailView` | `CastOverlay.swift`, `TrailView+*.swift` | trail, chomp, no-match banner, stroke state | SwiftUI `Canvas`; geometry to `WandCore` | t-jzwg, t-zcdp |
| `HUDContentView` | `HUDContentView.swift` | assist cards, badge, armed cue | SwiftUI; layout to `WandCore` | t-jzwg, t-zcdp |
| `DecalView` | `DecalManager.swift` | ink splatter | sill `InkSplatterView` | t-ppa0 |
| `NonActivatingPanel` | `PanelController.swift` | tome panel | floor: sill `makeWindowShell`, key mode `.never` | t-akz8 |
| `ItemRow` | `ItemRow.swift` | tome entry in all three layouts, hover, click, DnD sort | sill `ThemedListView` and `ThemedToolBarView` | t-e6x0, t-akz8 |
| `TomePetsView` | `ItemRow.swift` | line-pets around the panel | sill `LinePetsView` | t-akz8 |

AppKit that is not its own class:

| What | Where | Goes to | Task |
|---|---|---|---|
| overlay `NSWindow` | `CastOverlay.swift` | sill `OverlayShell` | t-zcdp |
| one `NSWindow` per fire (three places) | `BurstManager.swift`, `DecalManager.swift`, `ArcadeScoreManager.swift` | sill `OverlayShell` | t-ppa0 |
| `CAEmitterLayer` | `BurstManager.swift` | sill particle part | t-ppa0 |
| `CAEmitterLayer` | `TrailView+Particles.swift` | sill `ParticleBurstView` | t-zcdp |
| `CATextLayer` + `CABasicAnimation` | `ArcadeScoreManager.swift` | sill score part | t-nghp, t-ppa0 |
| `NSVisualEffectView`, `.menu` | `CastOverlay.swift`, `PanelLayout.swift` | sill `ThemedBackdropView` with a blur | t-b0qv, then t-zcdp and t-akz8 |
| `NSStackView`, `NSBox`, `NSTextField`, `NSImageView`, `NSTrackingArea`, `NSDraggingSource` | `PanelLayout.swift`, `ItemRow.swift` | sill `ThemedListView` and `ThemedToolBarView` | t-akz8 |
| `CAKeyframeAnimation` border | `PanelController.swift` | sill `AnimatedBorderView` (`rainbow`), a SwiftUI stroke (the still ones) | t-akz8 |
| `NSAnimationContext`: open, close, decal fade | `PanelController.swift`, `DecalManager.swift` | sill `ShellFade` for `fade`; SwiftUI for `pop` and the decal | t-akz8, t-ppa0 |
| global mouse-down and Esc monitors | `PanelController.swift` | stays, or a sill part; sill's `ShellDismissMonitor` watches local events only | t-e6x0 |
| `lockFocus` image drawing | `IconResolver.swift`, `BurstManager.swift` | SwiftUI for the icon chip and the tint of card icons; deleted for the particle | t-akz8, t-zcdp, t-ppa0 |
| gesture recognition, color tokens (no AppKit view) | `Recognition.swift`, `NSColorParse.swift` | sill `Gesture`, sill `parseColorToken` | t-jr2s |

The release build of `main` on 2026-12-22 reports five Swift 6 concurrency warnings, all
in this code: `DecalManager.swift` lines 96 and 97 and `PanelController.swift` lines 378
and 395. They go away with it.

## 11. What the VM gate covers

capsule's `wand` profile (`make verify PROFILE=wand`) builds with `package.sh` and
checks, on one display: the tome's event tap installs, a middle click opens the panel,
its entries are in the AX tree, and a right click followed by `Delete` hides one entry.

No gate covers the trail, badge, assist cards, chomp, the fire effects, the toolbar
layouts, child panels, DnD sort, decoration, animations, `wand tome --open`, a second
display, or the Homebrew build. The task that moves one of these surfaces adds its gate
before it deletes the old implementation.
