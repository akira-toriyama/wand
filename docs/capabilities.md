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
- **Removed by decision:** the animated trail of the `chomp` theme and the rising `+N`
  score (2026-12-22, the maintainer's decision: they are dropped, not moved onto sill).
  `chomp` stays as a plain color theme, a tome border effect and a line-pet.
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
| trail | the line that follows the cursor during a cast | SwiftUI `Canvas` (`CastTrailView`), one sill `OverlayShell` per display (`CastOverlay`) | done |
| badge | the target app's icon at the point where the stroke started | SwiftUI over a sill `ThemedBackdropView` (`CastCardView`) | done |
| assist cards | the directions reachable from here, and the card that fires on release | SwiftUI, one sill `ThemedBackdropView` under each card (`CastCardView`) | done |
| no-match banner | `GAME OVER` at the cursor | SwiftUI (`CastTrailView`) | done |
| fire burst | particles at the cursor when a cast fires | sill `ParticleBurstView`, one `OverlayShell` per fire (`FireEffects`) | done |
| fire decal | an ink splatter that stays, then fades | sill `InkSplatterView`, one `OverlayShell` per fire (`FireEffects`) | done |
| tome panel and child panels | the tome entries, in one of three tome layouts | `NonActivatingPanel` + `NSStackView` + `ItemRow` | sill window shell + sill list / toolbar parts |
| tome decoration | border, line-pets, shadow | `CALayer` border, `TomePetsView.draw(_:)`, the window's shadow | SwiftUI stroke or `AnimatedBorderView`, `LinePetsView` |
| row context menu | `Delete` on a tome entry | sill `ThemedMenu` | done |

## 2. Cast: what is drawn during the stroke

| Capability | Notes |
|---|---|
| The overlay covers every display, lets clicks through, and shows over full-screen apps and on every Space | level `.screenSaver`; one window per display |
| `[cast.overlay].enabled = false` turns off everything in this section; the fire burst and the fire decal still run | |
| Two trail colors: match color while the shape reaches a rule, no-match color once it does not | |
| Trail color tokens: a color name, hex, `accent`, `rainbow`, `neon`, `splatoon`; an empty value takes the theme's color | `rainbow` and `neon` cycle in `color-cycle-ms`; `splatoon` picks one ink per stroke |
| Outline behind the trail | `color-outline`; an empty value takes the theme's, and `system` has none |
| Eight trail styles: `normal`, `dashed`, `dotted`, `pixel`, `ascii`, `rainbow-road`, `arrow`, `paws` | for `pixel`, `ascii` and `rainbow-road`, `width` counts cells or glyphs across the line; `normal`, `dashed` and `dotted` glow in the trail color |
| During a stroke, the trail and the no-match banner redraw only when the cursor moves | with the cursor still, `rainbow`, `neon` and the blink stop; the banner's pop-in always runs to its end |
| `straighten-on-turn` snaps finished segments to the axis; off draws the raw cursor path | recognition is the same either way |
| After a fire the trail holds, then fades | `final-hold-ms`; the fade starts at 66%; `0` clears the trail at once; with `straighten-on-turn` the last segment snaps to its axis first |
| The badge, the cards and the no-match banner each stay inside one display | the badge the display where the stroke started, the others the cursor's |
| The overlay draws in the dark appearance, whatever the system's setting | its windows are `darkAqua` |
| Badge with the target app's icon | corner radius 10, 2 pt border in the trail's current color, pop-in 0.85 → 1.0 in 0.15 s (`anim-enabled`) |
| One assist card per next direction, placed on that side of the cursor, plus a separate card for the rule that fires on release | the firing card picks a corner that overlaps no other card |
| At most six reachable rules are listed | arrows show the remaining strokes only |
| A card row is `arrow [icon] name`; icons scale with `font-size` | the next arrow is larger, bold and in the match color; an SF Symbol that is not square is stretched to a square |
| The firing card is filled in the match color and carries the target app's icon | `fires-app-icon`; 50% opaque, 78% without the blur |
| The theme sets the color of the cards' text and border | border 1 pt; under `neon` it cycles, under `splatoon` it takes the ink of the stroke |
| Card background: the theme's body color over the blur; without the blur, black at 80% | `blur-enabled`; the blur is the `.menu` material cut to the card and badge shapes; `system` has no body color |
| Card text turns black or white, whichever reads better, where its contrast with the card is below 3:1 | taken over a black screen, which the blur turns into `#222525`; on the firing card the rule icon takes the text's new color; on the other cards the rule also covers the icons and the arrows after the first; a firing card whose match color cycles (`rainbow`, `neon`) keeps the theme's text color |
| Badge background: the theme's color at 95%; under `system`, the blur, or black at 80% without it | |
| Armed cue on the firing card: `pulse`, `glow`, `shake`, `sparkle`, `marching` | |
| Exit effect for cards that became unreachable (`cancel`) and for the card that fired (`fire`): `drop`, `rise`, `slide-left`, `slide-right`, `explode`, `vibrate`, `fade`, `fireworks`, `confetti`, `random` | 0.35 s; `vibrate` 0.45 s; `fireworks` and `confetti` 0.9 s; travel, shake and particle count scale with `k`; `random` draws again for each card; a leaving card keeps its blur and its colors, and all of it fades together; the dots of `fireworks` leave the bottom edge of the card to the right and fall, those of `confetti` leave the top edge to the left and float up; each card rolls its own dots |
| Line-pets walk the outline of the firing card | `[cast.overlay.cards].line-pets`; sill `LinePetsView`, 110 pt/s |
| No-match banner: `GAME OVER` in red with a yellow outline, on a black card with a yellow border | pops in over 0.14 s, then blinks at 2 Hz; above and right of the cursor; it goes when the shape matches again; with the trail styles `normal`, `dashed` and `dotted` it glows in the no-match color |
| A stroke that is cancelled or has expired shows the no-match color and its cards leave | |
| Under the system's Reduce Motion setting the line-pets stand still, and the dots of `fireworks` and `confetti` show one still frame | sill's views do this; the other animations ignore the setting |

## 3. Cast: what is drawn when it fires

Both effects run at the cursor, in click-through windows, even when the overlay is off.

| Capability | Notes |
|---|---|
| `burst`: flat dots in five hues around the burst color | 351·`k` dots, 10 to 14 pt wide, at 185·`k` to 255·`k` pt/s in every direction of space, falling at 80·`k` pt/s²; the first frame already shows a full disc of them; each burst rolls its own dots; gone after 0.8 s |
| Burst color: `trail`, `splatoon`, a name or hex; empty means `trail` | `[cast.fire.burst].color` |
| `ink-splatter` decal: 2 to 3 blots from ten inks, a new shape each time | holds for 66% of `duration-ms`, then fades; `size` is its width; not scaled by `k` |
| Fires in quick succession overlap; none cuts another short | one window per fire |
| Under the system's Reduce Motion setting both effects show one still frame for their whole time | sill's views do this |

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
| Saving `config.toml` reloads it | a file that is not TOML changes nothing, and `wand daemon --show` says why; a stroke in progress is dropped; the trigger buttons, `[tome].enabled`, and turning the overlay on need a restart, and `wand daemon --show` lists them as `pending-restart`; `[failsafe]` needs one too, and is not listed |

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
| Esc | a mouse button is held down | releases the button, or ends the cast without firing (`[failsafe].emergency-release-key`) |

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
between light and dark. `cyan` and `magenta` are fixed sRGB values. sill's
`NSColor.parseToken` reads every color token; its `parseColorToken` maps `red` and the
other names to fixed values too, so wand does not call it.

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
| `NonActivatingPanel` | `PanelController.swift` | tome panel | floor: sill `makeWindowShell`, key mode `.never` | t-akz8 |
| `ItemRow` | `ItemRow.swift` | tome entry in all three layouts, hover, click, DnD sort | sill `ThemedListView` and `ThemedToolBarView` | t-e6x0, t-akz8 |
| `TomePetsView` | `ItemRow.swift` | line-pets around the panel | sill `LinePetsView` | t-akz8 |

AppKit that is not its own class:

| What | Where | Goes to | Task |
|---|---|---|---|
| `NSVisualEffectView`, `.menu` | `PanelLayout.swift` | sill `ThemedBackdropView` with a blur | t-akz8 |
| `NSStackView`, `NSBox`, `NSTextField`, `NSImageView`, `NSTrackingArea`, `NSDraggingSource` | `PanelLayout.swift`, `ItemRow.swift` | sill `ThemedListView` and `ThemedToolBarView` | t-akz8 |
| `CAKeyframeAnimation` border | `PanelController.swift` | sill `AnimatedBorderView` (`rainbow`), a SwiftUI stroke (the still ones) | t-akz8 |
| `NSAnimationContext`: open, close | `PanelController.swift` | sill `ShellFade` for `fade`; SwiftUI for `pop` | t-akz8 |
| global mouse-down and Esc monitors | `PanelController.swift` | stays, or a sill part; sill's `ShellDismissMonitor` watches local events only | t-e6x0 |
| `lockFocus` image drawing | `IconResolver.swift` | SwiftUI for the icon chip | t-akz8 |

The build reports two Swift 6 concurrency warnings (2026-12-23), both in this code:
`PanelController.swift` lines 378 and 395. They go away with it.

## 11. What the VM gate covers

capsule has three profiles for wand. All of them build with `package.sh`.
The table in [its README](https://github.com/akira-toriyama/capsule#readme) says what
each one checks:

- `wand-cast`: the rule that a cast fires, the trail, the badge and the assist cards in
  their default look, the fire burst and the fire decal.
- `wand-displays`: which of two displays shows the cast overlay.
- `wand`: the entries of the tome and of its child panels, the context menu,
  `wand tome --open` and the DnD sort.

`wand-cast` and `wand` also film their surfaces in every look, for a comparison by eye.

No gate covers the other looks of the cast overlay, decoration, animations, the tome and
the fire effects on a second display, or the Homebrew build. The task that moves one of
these surfaces adds its gate before it deletes the old implementation.
