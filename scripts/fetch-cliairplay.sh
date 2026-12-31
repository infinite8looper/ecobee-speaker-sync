#!/bin/bash
# Downloads the pinned cliairplay release into build/helpers and checks its SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=v0.5.35
ARCH=$(uname -m)
SUM_FILE=scripts/cliairplay.sha256
NAME="cliairplay-macos-$ARCH"
BASE="https://github.com/music-assistant/airplay-cli/releases/download/$VERSION"
mkdir -p build/helpers
want=$(awk -v n="$NAME" '$2 == n { print $1 }' "$SUM_FILE")
[ -n "$want" ] || { echo "No cliairplay build for $ARCH" >&2; exit 1; }
have() { shasum -a 256 build/helpers/cliairplay 2>/dev/null | cut -d' ' -f1; }
if [ "$(have)" != "$want" ]; then
  curl -fsSL --retry 3 -o build/helpers/cliairplay "$BASE/$NAME"
  curl -fsSL --retry 3 -o build/helpers/cliairplay-LICENSE "$BASE/LICENSE"
  curl -fsSL --retry 3 -o build/helpers/cliairplay-THIRD_PARTY_NOTICES.md "$BASE/THIRD_PARTY_NOTICES.md"
  [ "$(have)" = "$want" ] || { rm -f build/helpers/cliairplay; echo "cliairplay failed its checksum" >&2; exit 1; }
fi
chmod +x build/helpers/cliairplay
build/helpers/cliairplay --check
