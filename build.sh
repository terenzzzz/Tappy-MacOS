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
  -framework CryptoKit \
  -framework Security \
  -framework ServiceManagement \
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
  "$ROOT/scripts/generate-icons.sh" || echo "==> Warning: icon generation failed (continuing)"
fi
if [[ -d "$ROOT/Resources" ]]; then
  cp -R "$ROOT/Resources/." "$DIST_APP/Contents/Resources/"
  echo "==> Copied Resources (AppIcon / StatusBarIcon)"
fi

# Bake local .env into the app (gitignored). Falls back to AppConfig defaults if missing.
if [[ -f "$ROOT/.env" ]]; then
  cp "$ROOT/.env" "$DIST_APP/Contents/Resources/.env"
  echo "==> Embedded .env into app Resources"
elif [[ -f "$ROOT/.env.example" ]]; then
  cp "$ROOT/.env.example" "$DIST_APP/Contents/Resources/.env"
  echo "==> Embedded .env.example as app Resources/.env"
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

VERSION="$(
  /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Info.plist" 2>/dev/null || echo '1.0.0'
)"
DMG_PATH="$ROOT/dist/Tappy-${VERSION}.dmg"
DMG_STAGE="$ROOT/dist/dmg-stage"

echo "==> Packaging DMG"
rm -rf "$DMG_STAGE"
mkdir -p "$DMG_STAGE"
cp -R "$DIST_APP" "$DMG_STAGE/Tappy.app"
ln -s /Applications "$DMG_STAGE/Applications"
rm -f "$DMG_PATH" "$ROOT/dist/Tappy.dmg"
hdiutil create \
  -volname "Tappy" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null
ln -sf "$(basename "$DMG_PATH")" "$ROOT/dist/Tappy.dmg"
rm -rf "$DMG_STAGE"

echo ""
echo "Done: $DIST_APP"
echo "DMG:  $DMG_PATH"
echo "Run with: open \"$DIST_APP\""
echo "Install:  open \"$DMG_PATH\"  # drag Tappy → Applications"
