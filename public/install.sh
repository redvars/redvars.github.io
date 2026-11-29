#!/usr/bin/env bash
# Installs the redvars CLI on Linux, macOS and WSL:
#
#   curl -fsSL https://redvars.com/install.sh | bash
#   curl -fsSL https://redvars.com/install.sh | bash -s preview    # or a version, such as 0.10.0
#
# The CLI is an npm package, run by Node 26 or later, which this needs with its npm. It reads the
# version and the package's SHA-256 from the store (v1/cli/<stable|preview|version>.txt on
# https://store.redvars.com), downloads the package from the store's releases
# (https://store.redvars.com/releases), checks the digest, and gives the file to "npm install -g".
# The package carries its dependencies, so npm reads no registry. Run it again to upgrade;
# "npm uninstall -g @redvars/cli" removes the CLI.
#
# PLATFORM_STORE_URL and PLATFORM_RELEASES_URL point it at a mirror of the store and its releases.

VERSION_PATTERN='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
NODE_MAJOR=26
work=""

# Everything runs from main, called on the last line, so a download cut short runs nothing.
main() {
  set -euo pipefail

  local target="${1:-stable}"
  if [ "$target" != stable ] && [ "$target" != preview ] && ! [[ "$target" =~ $VERSION_PATTERN ]]; then
    fail "the version is stable, preview or a version such as 0.10.0, not \"$target\""
  fi
  local store="${PLATFORM_STORE_URL:-https://store.redvars.com}"
  local releases="${PLATFORM_RELEASES_URL:-https://store.redvars.com/releases}"
  command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || fail "needs curl or wget"
  command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 || fail "needs sha256sum or shasum to check the download"

  case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) fail "on Windows, run this in PowerShell instead: irm https://redvars.com/install.ps1 | iex" ;;
  esac
  command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1 || fail "redvars runs on Node $NODE_MAJOR or later, with its npm; install it from https://nodejs.org and run this again"
  local node
  node="$(node --version)"
  node="${node#v}"
  if ! [[ "${node%%.*}" =~ ^[0-9]+$ ]] || [ "${node%%.*}" -lt "$NODE_MAJOR" ]; then
    fail "redvars runs on Node $NODE_MAJOR or later; this is Node $node ($(command -v node)). Install a newer one from https://nodejs.org and run this again"
  fi

  local index
  if ! index="$(fetch "$store/v1/cli/$target.txt")"; then
    if [ "$target" = stable ]; then
      fail "the store has no stable release of the CLI yet; for the newest preview: curl -fsSL https://redvars.com/install.sh | bash -s preview"
    fi
    fail "the store has no CLI release \"$target\" ($store/v1/cli/$target.txt)"
  fi
  local version digest="" file=""
  version="$(printf '%s\n' "$index" | head -n 1)"
  # The package runs wherever Node does, so the store lists it for any system.
  read -r digest file < <(printf '%s\n' "$index" | awk '$1 == "any-any" { print $2, $3; exit }') || true
  if ! [[ "$version" =~ $VERSION_PATTERN ]]; then
    fail "the store's list for $target is not one this installer reads"
  fi
  if [ -z "$digest" ]; then
    fail "redvars $version is not an npm package; versions before 0.10.0 were executables, which this installer no longer installs"
  fi
  if ! [[ "$digest" =~ ^[0-9a-f]{64}$ && "$file" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+\.tgz$ ]]; then
    fail "the store's list for $target is not one this installer reads"
  fi

  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  local package="$work/${file##*/}"
  echo "Downloading redvars $version"
  fetch "$releases/$file" >"$package" || fail "could not download $releases/$file"
  # The digest is the download's, so npm unpacks nothing unchecked.
  local actual
  actual="$(sha256 "$package")"
  if [ "$actual" != "$digest" ]; then
    fail "the download's SHA-256 is $actual, not $digest as the store lists it; nothing was installed"
  fi

  # The executable an earlier installer put where npm is about to put its command, or ahead of it on
  # the PATH. npm's own is a link, which stays.
  local old
  for old in "$HOME/.local/bin/redvars" /usr/local/bin/redvars; do
    if [ -f "$old" ] && [ ! -L "$old" ]; then
      rm -f "$old" 2>/dev/null && echo "Removed the redvars executable an earlier installer put at $old" ||
        echo "An earlier redvars executable is at $old; remove it so that it does not run instead: sudo rm $old"
    fi
  done

  local prefix
  prefix="$(npm prefix -g)"
  if ! npm install -g "$package"; then
    if [ ! -w "$prefix" ] || { [ -d "$prefix/lib/node_modules" ] && [ ! -w "$prefix/lib/node_modules" ]; }; then
      fail "npm could not install into $prefix, which needs root: curl -fsSL https://redvars.com/install.sh | sudo bash${1:+ -s $1}"
    fi
    fail "npm could not install redvars $version; nothing was installed"
  fi

  echo "Installed redvars $version in $prefix"
  case ":$PATH:" in
    *":$prefix/bin:"*) echo "Run: redvars --help" ;;
    *) echo "$prefix/bin, where npm puts commands, is not on your PATH. Add it, then run: redvars --help" ;;
  esac
}

fail() {
  echo "install.sh: $1" >&2
  exit 1
}

# A URL's body on stdout; fails on an HTTP error.
fetch() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 2 "$1"
  else
    wget -q -O - "$1"
  fi
}

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d ' ' -f 1
  else
    shasum -a 256 "$1" | cut -d ' ' -f 1
  fi
}

main "$@"
