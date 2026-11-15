#!/bin/sh
# Start Neovim with the cmp pack group.
#
# The binary comes from the same locations install.sh populates. Its version is
# checked before exec: an older binary that does not satisfy conf.d/init.vim's
# requirement would otherwise start and then fail with cascading E117/E121
# errors instead of one clear message.
#
# Arguments are forwarded verbatim, so file names keep their spaces and
# non-ASCII characters. Pass "--" first when a file name starts with "-".
set -u

MIN_MAJOR=0
MIN_MINOR=12

fail() {
  printf 'ni.sh: %s\n' "$1" >&2
  exit 1
}

NVIMCMD=

for candidate in \
  "$HOME/.local/bin/nvim.appimage" \
  "$HOME/.local/nvim-macos-arm64/bin/nvim" \
  "$HOME/.local/nvim-macos-x86_64/bin/nvim" \
  "$HOME/.local/nvim-linux-x86_64/bin/nvim" \
  "$HOME/.local/nvim-linux-arm64/bin/nvim" \
  "$HOME/.local/bin/nvim"
do
  if [ -f "$candidate" ] && [ -x "$candidate" ]; then
    NVIMCMD=$candidate
    break
  fi
done

if [ -z "$NVIMCMD" ]; then
  NVIMCMD=$(command -v nvim 2>/dev/null) || NVIMCMD=
fi

[ -n "$NVIMCMD" ] || fail "no executable nvim found in ~/.local or PATH"

# "NVIM v0.12.5" -> "0 12". Anything unparsable is a hard stop: guessing which
# Neovim this is would hide the real problem.
detected=$("$NVIMCMD" --version 2>/dev/null | sed -n '1s/^[^0-9]*\([0-9][0-9]*\)\.\([0-9][0-9]*\).*/\1 \2/p')
[ -n "$detected" ] || fail "cannot read a Neovim version from $NVIMCMD"

major=${detected%% *}
minor=${detected##* }

if [ "$major" -lt "$MIN_MAJOR" ] ||
   { [ "$major" -eq "$MIN_MAJOR" ] && [ "$minor" -lt "$MIN_MINOR" ]; }; then
  fail "$NVIMCMD is Neovim $major.$minor; $MIN_MAJOR.$MIN_MINOR or newer is required"
fi

# Must be set before init.vim runs: it skips terminal queries at startup.
NVIM_NOTTYFAST=1
export NVIM_NOTTYFAST

exec "$NVIMCMD" --cmd "let g:packs=['cmp']" "$@"
