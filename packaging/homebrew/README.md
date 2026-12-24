# Homebrew packaging

[`wand.rb`](wand.rb) is the source of wand's Homebrew formula. The tap's
`Formula/wand.rb` is a copy of it. The family's page
[Releasing a family app](https://github.com/akira-toriyama/.github/blob/main/docs/app-release.md)
says how to change the formula, how a release carries it to the tap, and what
to do when the copy fails.

## TCC grant persistence across `brew upgrade`

The formula does not run `./setup-signing-cert.sh`: Homebrew's build
sandbox cannot reach the login keychain, and the script needs a
terminal for the login password it asks for once (the key's partition
list, see the script's `allow_codesign`). The install signs `Wand.app`
ad-hoc and ships the script, with the `app.vars` it reads, under
`$(brew --prefix)/share/wand/`. The user runs it once in a terminal,
then `wand daemon --resign` after every `brew install` / `brew upgrade`
— the caveats block spells this out. Same pattern as chord.
