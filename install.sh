#!/bin/bash
# Builds Ecobee Speaker Sync and installs it in ~/Applications. "--uninstall" removes it.
# Works from a copy of the repo, or on its own: curl -fsSL <address of this file> | bash
set -euo pipefail
CODE=https://github.com/infinite8looper/ecobee-speaker-sync/archive/refs/heads/main.tar.gz
SELF=${BASH_SOURCE[0]:-}  # Empty when piped from curl. In a function, newer bash fills it in.
APP="$HOME/Applications/Ecobee Speaker Sync.app"
ID=io.github.infinite8looper.ecobee-speaker-sync
say() { printf '\n==> %s\n' "$*"; }
quit_app() {
  pkill -TERM -f "$APP/Contents/MacOS/EcobeeSpeakerSync" 2>/dev/null || return 0
  for _ in 1 2 3 4 5 6; do pgrep -f "$APP/Contents/MacOS/EcobeeSpeakerSync" >/dev/null || return 0; sleep 0.5; done
  echo "Ecobee Speaker Sync is still running. Quit it from its menu, then run this again." >&2; exit 1
}

# In a function, so that bash runs nothing until the whole script has arrived.
main() {
if [ "${1:-}" = "--uninstall" ]; then
  quit_app
  rm -rf "$APP"
  defaults delete "$ID" 2>/dev/null || true
  echo "Removed Ecobee Speaker Sync."
  exit 0
fi

VERSION=$(sw_vers -productVersion)
[ "$(printf '14.4\n%s\n' "$VERSION" | sort -V | head -1)" = 14.4 ] || { echo "macOS 14.4 or newer is needed." >&2; exit 1; }
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  echo "Finish installing Apple's command line tools, then run this again." >&2; exit 1
fi
if [ -z "$SELF" ]; then
  # Piped from curl, so there is no code next to this script: get it, build it, clean up.
  say "Downloading the code"
  SRC=$(mktemp -d)
  trap 'rm -rf "$SRC"' EXIT
  curl -fsSL "$CODE" | tar -xz -C "$SRC" --strip-components 1
  "$SRC/install.sh" "$@"
  return
fi
cd "$(dirname "$SELF")"
say "Getting the AirPlay sender"
scripts/fetch-cliairplay.sh
say "Building"
swift build -c release --product EcobeeSpeakerSync
BIN=$(swift build -c release --show-bin-path)

say "Installing"
quit_app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/EcobeeSpeakerSync" "$APP/Contents/MacOS/"
cp build/helpers/cliairplay "$APP/Contents/Helpers/"
cp build/helpers/cliairplay-* "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/"
codesign --force --sign - "$APP/Contents/Helpers/cliairplay"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
[ "${1:-}" = "--no-open" ] || open "$APP"
echo "Installed. Look for the speaker icon in the menu bar."
}
main "$@"
