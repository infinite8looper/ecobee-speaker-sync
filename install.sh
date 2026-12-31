#!/bin/bash
# Builds Spotify Ecobee and installs it in ~/Applications. "--uninstall" removes it.
set -euo pipefail
cd "$(dirname "$0")"
APP="$HOME/Applications/Spotify Ecobee.app"
ID=io.github.infinite8looper.spotify-ecobee
say() { printf '\n==> %s\n' "$*"; }
quit_app() {
  pkill -TERM -f "$APP/Contents/MacOS/SpotifyEcobee" 2>/dev/null || return 0
  for _ in 1 2 3 4 5 6; do pgrep -f "$APP/Contents/MacOS/SpotifyEcobee" >/dev/null || return 0; sleep 0.5; done
  echo "Spotify Ecobee is still running. Quit it from its menu, then run this again." >&2; exit 1
}

if [ "${1:-}" = "--uninstall" ]; then
  quit_app
  rm -rf "$APP"
  defaults delete "$ID" 2>/dev/null || true
  echo "Removed Spotify Ecobee. To remove its Spotify helper too: brew uninstall librespot"
  exit 0
fi

[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || { echo "macOS 14 or newer is needed." >&2; exit 1; }
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  echo "Finish installing Apple's command line tools, then run this again." >&2; exit 1
fi
BREW=$(command -v brew || ls /opt/homebrew/bin/brew /usr/local/bin/brew 2>/dev/null | head -1 || true)
[ -n "$BREW" ] || { echo "Homebrew is needed. Install it from https://brew.sh, then run this again." >&2; exit 1; }

if [ ! -x "$("$BREW" --prefix)/bin/librespot" ]; then say "Installing librespot"; "$BREW" install librespot; fi
say "Getting the AirPlay sender"
scripts/fetch-cliairplay.sh
say "Building"
swift build -c release --product SpotifyEcobee
BIN=$(swift build -c release --show-bin-path)

say "Installing"
quit_app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/SpotifyEcobee" "$APP/Contents/MacOS/"
cp build/helpers/cliairplay "$APP/Contents/Helpers/"
cp build/helpers/cliairplay-* "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/"
codesign --force --sign - "$APP/Contents/Helpers/cliairplay"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
[ "${1:-}" = "--no-open" ] || open "$APP"
echo "Installed. Look for the thermometer icon in the menu bar."
