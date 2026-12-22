# Homebrew packaging

[`wand.rb`](wand.rb) is the source of wand's Homebrew formula. Change the
formula in this file, not in the tap. wand ships through the personal tap at
[`akira-toriyama/homebrew-tap`](https://github.com/akira-toriyama/homebrew-tap),
and the tap's `Formula/wand.rb` is a copy of this file that
[`update-tap.yml`](../../.github/workflows/update-tap.yml) writes at every
published release.

In this file, `url` and `sha256` hold placeholders: the tag `v0.0.0` and 64
zeros. The file cannot hold the real `sha256`, because the hash is computed
from the tarball that contains the file. `update-tap.yml` fills in both
values in the tap's copy.

## Release flow

The release plumbing is automated end-to-end:

1. **Merge a PR whose gitmoji sigil carries a version bump to `main`.**
   [`release.yml`](../../.github/workflows/release.yml) runs `glyph release`
   to compute the next semver from the merged commits, builds `Wand.app` (ad-hoc signed for CI;
   reproducible per-machine when users `brew reinstall`), zips it, and
   updates a single rolling **DRAFT** GitHub Release with notes +
   `Wand.zip` attached. No tag is created yet.
2. **Review the draft in the GitHub UI and click Publish.** GitHub creates
   the tag (`vX.Y.Z`) on the target commit at publish time.
3. **[`update-tap.yml`](../../.github/workflows/update-tap.yml) fires on
   `release:published`**, downloads the tag's source tarball, computes its
   sha256, reads `packaging/homebrew/wand.rb` from that tarball, fills in
   `url` and `sha256`, and writes the result over `Formula/wand.rb` in the
   tap repo. Idempotent — re-running on the same tag is a no-op when the
   formula already matches. Requires the `HOMEBREW_TAP_DEPLOY_KEY` repo
   secret (the private half of the tap's write deploy key; fleet-sync fans
   it out).
4. **Users get the update.** `brew upgrade wand` pulls the new tag and
   re-installs from source.

`workflow_dispatch` with `dry_run = true` is a full preview (no draft, no
version consumed, no tap bump). Use it to sanity-check release notes
before a sensitive bump.

## Changing the formula

Edit [`wand.rb`](wand.rb) and release wand. A change to the formula alone
ships as a patch release of wand: give its commit the `~` sigil.
`update-tap.yml` reads the file from the release tag, never from `main`, so
the tap's formula and the tarball it installs come from the same tag.

`update-tap.yml` refuses to overwrite an edit made in the tap's
`Formula/wand.rb`. When `wand.rb` at the release tag does not hold the same
edit, the run fails, leaves the tap untouched and prints the edit.
`tests/bump-formula.test.sh` in akira-toriyama/.github tests this refusal.
Move the edit into `wand.rb` and release again. The header of the
[reusable workflow](https://github.com/akira-toriyama/.github/blob/main/.github/workflows/update-tap.yml)
that `update-tap.yml` calls gives the full rules for copying the formula into
the tap. The header also describes the input that discards an edit made in
the tap.

## Running update-tap.yml again

When the push to the tap fails in a run of `update-tap.yml`, dispatch the
workflow for the same tag:

```sh
gh workflow run update-tap.yml --repo akira-toriyama/wand -f tag=v1.2.3
```

A dispatch for the same tag does not help a run that was refused for an edit
made in the tap. For that run, follow "Changing the formula" above.

## TCC grant persistence across `brew upgrade`

The formula does not run `./setup-signing-cert.sh`: Homebrew's build
sandbox cannot reach the login keychain, and the script needs a
terminal for the login password it asks for once (the key's partition
list, see the script's `allow_codesign`). The install signs `Wand.app`
ad-hoc and ships the script, with the `app.vars` it reads, under
`$(brew --prefix)/share/wand/`. The user runs it once in a terminal,
then `wand daemon --resign` after every `brew install` / `brew upgrade`
— the caveats block spells this out. Same pattern as chord.
