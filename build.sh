#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DIST_APP="$ROOT/dist/Tappy.app"
BIN_DIR="$ROOT/.build/release"

export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk}"
if [[ ! -d "$SDKROOT" ]]; then
  SDKROOT="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
fi
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"

ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx${MACOSX_DEPLOYMENT_TARGET}"

echo "==> Building macOS binary (swiftc)"
mkdir -p "$BIN_DIR"
SOURCES=()
while IFS= read -r line; do
  SOURCES+=("$line")
done < <(find "$ROOT/Sources" -name '*.swift' | sort)

swiftc \
  -sdk "$SDKROOT" \
  -target "$TARGET" \
  -O \
  -framework AppKit \
  -framework Carbon \
  -framework Network \
  -framework ApplicationServices \
  -framework CoreGraphics \
  -lsqlite3 \
  "${SOURCES[@]}" \
  -o "$BIN_DIR/Tappy"

echo "==> Assembling Tappy.app"
rm -rf "$DIST_APP"
mkdir -p "$DIST_APP/Contents/MacOS"
mkdir -p "$DIST_APP/Contents/Resources"

cp "$BIN_DIR/Tappy" "$DIST_APP/Contents/MacOS/Tappy"
cp "$ROOT/Info.plist" "$DIST_APP/Contents/Info.plist"
chmod +x "$DIST_APP/Contents/MacOS/Tappy"

if [[ -f "$ROOT/logo.jpeg" ]]; then
  echo "==> Generating icons from logo.jpeg"
  "$ROOT/scripts/generate-icons.sh"
fi
if [[ -d "$ROOT/Resources" ]]; then
  cp -R "$ROOT/Resources/." "$DIST_APP/Contents/Resources/"
  echo "==> Copied Resources (AppIcon / StatusBarIcon)"
fi

# Optional: embed sibling web dashboard if already built
WEB_DIST="${TAPPY_WEB_DIST:-$ROOT/../tappy-web/dist}"
if [[ -f "$WEB_DIST/index.html" ]]; then
  mkdir -p "$DIST_APP/Contents/Resources/web"
  cp -R "$WEB_DIST/." "$DIST_APP/Contents/Resources/web/"
  echo "==> Embedded web dashboard from $WEB_DIST"
else
  echo "==> No tappy-web/dist found; local dashboard will use built-in fallback page"
fi

codesign --force --sign - --identifier com.tappy.app "$DIST_APP/Contents/MacOS/Tappy"
codesign --force --sign - --identifier com.tappy.app "$DIST_APP"

echo ""
echo "Done: $DIST_APP"
echo "Run with: open \"$DIST_APP\""
