#!/bin/sh
# Install the pinned Neovim release from the official GitHub archives.
#
# Usage: install-neovim.sh <platform> [--force]
#
#   <platform>   macos-arm64 | macos-x64 | linux-arm64 | linux-x86_64
#   --force      reinstall even when the target directory already exists
#                (install.sh uses it for its explicit "neovim" mode)
#
# Exit codes: 0 installed or already present, 1 failed, 2 bad usage.
#
# Checksum policy
#   Neovim does not publish a separate *.sha256sum file for this release, so the
#   four digests below are copied from the GitHub release asset metadata
#   (`digest` field) of the exact release this script installs. Every archive is
#   verified before it is extracted, therefore an untrusted archive is never
#   unpacked. This is the only checksum source: there is deliberately no
#   "verify if possible" mode and no bypass switch.
#
#   Updating to a new release: bump NVIM_VERSION, then copy the new digest of
#   each asset from
#     https://github.com/neovim/neovim/releases/tag/v$NVIM_VERSION
#     https://github.com/neovim/neovim-releases/releases/tag/v$NVIM_VERSION
#   The URL repository and the digest are keyed together, so a digest taken from
#   the other repository is rejected instead of silently accepted. A missing
#   entry is a hard failure.
#
# Replacement is not atomic: the previous directory is moved to a timestamped
# backup first, then the verified new one is moved in. Ctrl-C/SIGTERM restores
# the backup; a hard kill or a power loss leaves the backup on disk and its path
# is printed so it can be restored by hand.

set -u

NVIM_VERSION='0.12.5'

usage() {
  printf 'usage: %s <macos-arm64|macos-x64|linux-arm64|linux-x86_64> [--force]\n' "${0##*/}" >&2
}

die() {
  printf '[x] %s\n' "$1" >&2
  exit 1
}

info() {
  printf '[I] %s\n' "$1" >&2
}

ok() {
  printf '[+] %s\n' "$1" >&2
}

# Digest pinned to "<release repository>|<package name>" so that a change of the
# download repository cannot silently reuse a digest from the other one.
digest_for() {
  case "$1" in
    'neovim-releases|nvim-linux-x86_64')
      printf '%s' '9e4a0e9c2aebbcf1eb5f6cdf645b460c9249f517650d0191170f9f152ecfd721'
      ;;
    'neovim|nvim-linux-arm64')
      printf '%s' '1aa5ca085249580ae0f91eb14f27ec0919773ff2d99a163d03f3d6c21ac29725'
      ;;
    'neovim|nvim-macos-arm64')
      printf '%s' '65fb000099e47ca1b762584c484cc833f40e30851a0ec450d4174e16317c1f9b'
      ;;
    'neovim|nvim-macos-x86_64')
      printf '%s' '81f4518622cb059b450ee2e498c6a1082a222f6bd89589de5bbcf0c6a68aa3fd'
      ;;
    *)
      return 1
      ;;
  esac
}

platform=''
force='no'

for argument in "$@"; do
  case "$argument" in
    --force) force='yes' ;;
    -h|--help) usage; exit 0 ;;
    macos-arm64|macos-x64|linux-arm64|linux-x86_64) platform=$argument ;;
    *) usage; printf '[x] unknown argument: %s\n' "$argument" >&2; exit 2 ;;
  esac
done

[ -n "$platform" ] || { usage; exit 2; }

case "$platform" in
  'macos-arm64')  nvim_pkg='nvim-macos-arm64' ;;
  'macos-x64')    nvim_pkg='nvim-macos-x86_64' ;;
  'linux-arm64')  nvim_pkg='nvim-linux-arm64' ;;
  *)              nvim_pkg='nvim-linux-x86_64' ;;
esac

# The x86_64 Linux build comes from the compatibility repository because the
# main release assets require a newer glibc. Keep this branch and the digest
# keys above in sync.
if [ "$nvim_pkg" = 'nvim-linux-x86_64' ]; then
  nvim_repo='neovim-releases'
else
  nvim_repo='neovim'
fi

local_dir="$HOME/.local"
target="$local_dir/$nvim_pkg"

if [ -d "$target" ] && [ "$force" != 'yes' ]; then
  info "neovim already installed"
  exit 0
fi

if command -v sha256sum >/dev/null 2>&1; then
  sha256_of() {
    sha256sum "$1" | awk '{print $1}'
  }
elif command -v shasum >/dev/null 2>&1; then
  sha256_of() {
    shasum -a 256 "$1" | awk '{print $1}'
  }
else
  die 'need sha256sum or shasum -a 256 to verify the archive'
fi

if command -v wget >/dev/null 2>&1; then
  fetch() {
    wget -q -O "$2" "$1"
  }
elif command -v curl >/dev/null 2>&1; then
  fetch() {
    curl -fsSL -o "$2" "$1"
  }
else
  die 'need wget or curl to download Neovim'
fi

mkdir -p "$local_dir" || die "cannot create $local_dir"

# The temporary directory lives inside ~/.local so that the two final moves stay
# on the same filesystem and are therefore plain renames.
workdir=$(mktemp -d "$local_dir/.nvim-install.XXXXXX") || die "cannot create a temporary directory in $local_dir"

archive="$workdir/$nvim_pkg.tar.gz"
extract_dir="$workdir/extract"
backup=''
moved_old='no'
installed_new='no'

cleanup_rollback() {
  if [ "$installed_new" = 'yes' ] && [ -d "$target" ]; then
    rm -rf "$target"
  fi
  if [ "$moved_old" = 'yes' ] && [ -n "$backup" ] && [ -d "$backup" ]; then
    mv "$backup" "$target"
    printf '[I] restored the previous Neovim from %s\n' "$backup" >&2
  fi
  if [ -n "$workdir" ] && [ -d "$workdir" ]; then
    rm -rf "$workdir"
  fi
}

fail() {
  printf '[x] %s\n' "$1" >&2
  cleanup_rollback
  exit 1
}

on_signal() {
  printf '\n[!] interrupted, rolling back\n' >&2
  cleanup_rollback
  exit 1
}

trap on_signal HUP INT TERM

version_ok() {
  "$1" --version 2>/dev/null | sed -n '1p' | grep -F -q "NVIM v$NVIM_VERSION"
}

# Both repositories live under the neovim owner; only the name differs.
url="https://github.com/neovim/$nvim_repo/releases/download/v$NVIM_VERSION/$nvim_pkg.tar.gz"
info "downloading $nvim_pkg v$NVIM_VERSION from $nvim_repo"
fetch "$url" "$archive" || fail "download failed: $url"

expected=$(digest_for "$nvim_repo|$nvim_pkg") ||
  fail "no pinned checksum for $nvim_repo|$nvim_pkg at v$NVIM_VERSION; update the digest table in install-neovim.sh"

actual=$(sha256_of "$archive") || fail "cannot compute the checksum of $archive"

if [ "$actual" != "$expected" ]; then
  printf '[x] checksum mismatch for %s.tar.gz\n' "$nvim_pkg" >&2
  printf '    expected: %s\n' "$expected" >&2
  printf '    actual:   %s\n' "$actual" >&2
  printf '[I] the download was kept for inspection: %s\n' "$archive" >&2
  # Nothing has been replaced yet, so only the temporary directory is left.
  exit 1
fi

mkdir -p "$extract_dir" || fail "cannot create $extract_dir"
tar -xzf "$archive" -C "$extract_dir" || fail "cannot extract $archive"

new_root="$extract_dir/$nvim_pkg"
[ -x "$new_root/bin/nvim" ] || fail "unexpected archive layout: $nvim_pkg/bin/nvim is missing"

version_ok "$new_root/bin/nvim" ||
  fail "the downloaded binary does not report NVIM v$NVIM_VERSION"

if [ -d "$target" ]; then
  stamp=$(date +%Y%m%d%H%M%S)
  backup="$local_dir/$nvim_pkg.bak.$stamp"
  suffix=0
  while [ -e "$backup" ]; do
    suffix=$((suffix + 1))
    backup="$local_dir/$nvim_pkg.bak.$stamp.$suffix"
  done
  mv "$target" "$backup" || fail "cannot move $target aside"
  moved_old='yes'
fi

mv "$new_root" "$target" || fail "cannot install $target"
installed_new='yes'

version_ok "$target/bin/nvim" || fail "verification failed for $target"

rm -rf "$workdir"
trap - HUP INT TERM

ok "neovim installed ($nvim_pkg)"
if [ "$moved_old" = 'yes' ]; then
  info "previous installation kept at $backup"
fi

exit 0
