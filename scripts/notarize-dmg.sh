#!/usr/bin/env bash
# Notarize + staple a DMG for Gatekeeper (required for normal end-user installs/updates).
#
# Credentials (any one style):
#   A) Keychain profile (recommended):
#        xcrun notarytool store-credentials "tappy-notary" \
#          --apple-id "you@example.com" --team-id "TEAMID" --password "app-specific-password"
#        export TAPPY_NOTARY_PROFILE=tappy-notary
#
#   B) Env vars / ~/.tappy-signing/notarize.env:
#        APPLE_ID=you@example.com
#        APPLE_TEAM_ID=TEAMID
#        APPLE_APP_SPECIFIC_PASSWORD=xxxx-xxxx-xxxx-xxxx
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DMG_PATH="${1:-}"
if [[ -z "$DMG_PATH" || ! -f "$DMG_PATH" ]]; then
  echo "Usage: $0 path/to/Tappy-x.y.z.dmg" >&2
  exit 1
fi

if [[ -f "${HOME}/.tappy-signing/notarize.env" ]]; then
  # shellcheck disable=SC1091
  source "${HOME}/.tappy-signing/notarize.env"
fi
if [[ -f "$ROOT/.notarize.env" ]]; then
  # shellcheck disable=SC1091
  source "$ROOT/.notarize.env"
fi

PROFILE="${TAPPY_NOTARY_PROFILE:-tappy-notary}"

auth_args=()
if xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  auth_args=(--keychain-profile "$PROFILE")
  echo "==> Notary auth: keychain profile '$PROFILE'"
elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
  auth_args=(
    --apple-id "$APPLE_ID"
    --team-id "$APPLE_TEAM_ID"
    --password "$APPLE_APP_SPECIFIC_PASSWORD"
  )
  echo "==> Notary auth: APPLE_ID / TEAM_ID / app-specific password"
else
  cat >&2 <<EOF
==> Error: notarization credentials not configured.

Option A (recommended):
  xcrun notarytool store-credentials "$PROFILE" \\
    --apple-id "you@example.com" \\
    --team-id "YOUR_TEAM_ID" \\
    --password "app-specific-password"

Option B:
  Create ~/.tappy-signing/notarize.env with:
    APPLE_ID=...
    APPLE_TEAM_ID=...
    APPLE_APP_SPECIFIC_PASSWORD=...

App-specific password: https://appleid.apple.com → Sign-In and Security → App-Specific Passwords
Team ID: https://developer.apple.com/account → Membership
EOF
  exit 1
fi

echo "==> Submitting for notarization: $DMG_PATH"
xcrun notarytool submit "$DMG_PATH" "${auth_args[@]}" --wait

echo "==> Stapling ticket"
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"

echo "==> Gatekeeper assessment"
spctl --assess --type open --context context:primary-signature -v "$DMG_PATH" || true

echo "Done: notarized + stapled $DMG_PATH"
