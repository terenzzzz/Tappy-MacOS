#!/usr/bin/env bash
# Build Tappy.app + DMG for ordinary users — no Apple Developer ID required.
#
# Uses a stable self-signed "Tappy Code Signing" identity so Accessibility grants
# survive auto-updates. (Ad-hoc signing would reset permission every release.)
#
#   ./build.sh
#   TAPPY_SIGN_IDENTITY="…" ./build.sh   # optional override
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DIST_APP="$ROOT/dist/Tappy.app"
BIN_DIR="$ROOT/.build/release"

for arg in "$@"; do
  case "$arg" in
    -h|--help)
      sed -n '2,10p' "$0"
      exit 0
      ;;
  esac
done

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

chmod +x "$ROOT/scripts/ensure-signing-identity.sh" 2>/dev/null || true
SIGN_IDENTITY="$("$ROOT/scripts/ensure-signing-identity.sh")" || exit $?
SIGN_IDENTITY="$(printf '%s\n' "$SIGN_IDENTITY" | tr -d '\r' | sed '/^$/d' | tail -n 1)"
if [[ -z "$SIGN_IDENTITY" ]]; then
  echo "==> Error: empty signing identity" >&2
  exit 1
fi

echo "==> Signing with stable identity: $SIGN_IDENTITY"
# Fixed bundle id + same cert across releases keeps Accessibility grants after auto-update.
codesign --force --sign "$SIGN_IDENTITY" --identifier com.tappy.app \
  "$DIST_APP/Contents/MacOS/Tappy"
codesign --force --sign "$SIGN_IDENTITY" --identifier com.tappy.app \
  "$DIST_APP"
echo "==> Designated requirement:"
codesign -d -r- "$DIST_APP" 2>&1 | sed -n '1,8p' || true
codesign --verify --verbose=2 "$DIST_APP" || true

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
echo "Signed with: $SIGN_IDENTITY"
echo "Run:     open \"$DIST_APP\""
echo "Install: open \"$DMG_PATH\"  # drag Tappy → Applications"
echo ""
echo "First launch on a new Mac: right-click Tappy → Open (Gatekeeper)."
echo "Then enable Accessibility once; later auto-updates keep that grant if every"
echo "release is signed with the same \"$SIGN_IDENTITY\" cert (~/.tappy-signing)."
