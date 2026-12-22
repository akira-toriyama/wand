#!/bin/zsh
# Put a `wand` command on your PATH. With --reload / --quit /
# --validate / --record / --help it acts as a thin client: posts a
# distributed notification to the running daemon (or runs the
# standalone command) and exits. The daemon itself is launched via
# run.sh or `open Wand.app`.
set -e
cd "$(dirname "$0")"
BIN="$PWD/Wand.app/Contents/MacOS/wand"
[[ -x "$BIN" ]] || { echo "build first: ./package.sh"; exit 1; }

# Prefer a dir already on PATH and writable (no dotfile changes):
# Homebrew bin (Apple Silicon, user-owned) → /usr/local/bin → ~/.local/bin.
if [[ -w /opt/homebrew/bin ]]; then
  DIR=/opt/homebrew/bin
elif [[ -w /usr/local/bin ]]; then
  DIR=/usr/local/bin
else
  mkdir -p "$HOME/.local/bin"; DIR="$HOME/.local/bin"
fi

# Leave any other `wand` in charge: Homebrew's link, or a wrapper that builds from
# source. A link in $DIR would hide it or replace it. Only a link into this checkout is
# this script's own, to be made again.
for found in ${(f)"$(whence -pa wand)"} "$DIR"/wand(N-.); do
  if [[ "$(readlink "$found")" != "$PWD/"* ]]; then
    echo "wand is already installed: $found (nothing linked)"
    exit 0
  fi
done

ln -sf "$BIN" "$DIR/wand"
echo "linked: $DIR/wand -> $BIN"
case ":$PATH:" in
  *":$DIR:"*) : ;;
  *) echo "note: add $DIR to PATH (e.g. in ~/.zshrc)";;
esac
echo "usage: wand daemon --reload | --quit  /  wand config --validate  /  wand cast --record  /  wand --help"
echo "       (run \`wand\` alone for the daemon)"
