#!/usr/bin/env bash
# Resolve a stable codesigning identity WITHOUT requiring Apple Developer ID.
#
# Why: ad-hoc (`codesign -s -`) pins Accessibility (TCC) to the binary cdhash, so
# every rebuild/update forces users to re-grant permission. A stable self-signed
# cert pins TCC to the certificate instead.
#
# Default identity: "Tappy Code Signing" under ~/.tappy-signing/
# Never regenerate after shipping — that orphans existing Accessibility grants.
#
# Optional: TAPPY_SIGN_IDENTITY="…" ./build.sh
set -euo pipefail

IDENTITY_NAME="${TAPPY_SIGN_IDENTITY:-Tappy Code Signing}"
CERT_DIR="${TAPPY_SIGNING_DIR:-$HOME/.tappy-signing}"
P12_PATH="$CERT_DIR/tappy-signing.p12"
CERT_PATH="$CERT_DIR/tappy-signing.cer"
KEY_PATH="$CERT_DIR/tappy-signing.key"
P12_PASS="${TAPPY_SIGNING_P12_PASSWORD:-tappy-local-signing}"

KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"
if [[ ! -f "$KEYCHAIN" ]]; then
  KEYCHAIN="${HOME}/Library/Keychains/login.keychain"
fi

identity_can_sign() {
  local name="$1"
  local tmp root app
  tmp="$(mktemp -d)"
  root="$tmp/TappySignProbe.app"
  app="$root/Contents/MacOS"
  mkdir -p "$app"
  printf '%s\n' '#!/bin/bash' 'exit 0' > "$app/TappySignProbe"
  chmod +x "$app/TappySignProbe"
  cat > "$root/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>TappySignProbe</string>
  <key>CFBundleIdentifier</key><string>com.tappy.signprobe</string>
</dict></plist>
PLIST
  if codesign --force --sign "$name" --identifier com.tappy.signprobe "$root" >/dev/null 2>&1; then
    rm -rf "$tmp"
    return 0
  fi
  rm -rf "$tmp"
  return 1
}

import_p12() {
  [[ -f "$P12_PATH" ]] || return 1
  # OpenSSL 3 defaults break macOS SecKeychainItemImport; -legacy PKCS12 works.
  security import "$P12_PATH" -k "$KEYCHAIN" -P "$P12_PASS" \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null 2>&1 || \
  security import "$P12_PATH" -k "$KEYCHAIN" -P "$P12_PASS" -A >/dev/null 2>&1 || true
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$KEYCHAIN" >/dev/null 2>&1 || true
}

if [[ -n "${TAPPY_SIGN_IDENTITY:-}" ]]; then
  if identity_can_sign "$IDENTITY_NAME"; then
    echo "$IDENTITY_NAME"
    exit 0
  fi
  echo "==> Error: TAPPY_SIGN_IDENTITY='$IDENTITY_NAME' cannot codesign" >&2
  security find-identity -v -p codesigning >&2 || true
  exit 1
fi

if identity_can_sign "$IDENTITY_NAME"; then
  echo "$IDENTITY_NAME"
  exit 0
fi

mkdir -p "$CERT_DIR"

reexport_legacy_p12() {
  [[ -f "$KEY_PATH" && -f "$CERT_PATH" ]] || return 1
  # macOS security import needs legacy PKCS#12 MAC/PBE from OpenSSL 3.
  openssl pkcs12 -export -legacy \
    -out "$P12_PATH" \
    -inkey "$KEY_PATH" \
    -in "$CERT_PATH" \
    -name "$IDENTITY_NAME" \
    -passout "pass:$P12_PASS" >/dev/null 2>&1
  chmod 600 "$P12_PATH" 2>/dev/null || true
}

# Reuse existing key material whenever possible (stable cert leaf for TCC).
if [[ -f "$KEY_PATH" && -f "$CERT_PATH" ]]; then
  echo "==> Re-exporting / importing existing $IDENTITY_NAME material" >&2
  reexport_legacy_p12
  import_p12
  if identity_can_sign "$IDENTITY_NAME"; then
    echo "$IDENTITY_NAME"
    exit 0
  fi
elif [[ -f "$P12_PATH" ]]; then
  echo "==> Importing $P12_PATH" >&2
  import_p12
  if identity_can_sign "$IDENTITY_NAME"; then
    echo "$IDENTITY_NAME"
    exit 0
  fi
fi

echo "==> Creating stable self-signed identity: $IDENTITY_NAME" >&2
echo "    Stored in $CERT_DIR — back up; do not regenerate after users install." >&2

openssl genrsa -out "$KEY_PATH" 2048 >/dev/null 2>&1
TMPCFG="$(mktemp)"
cat > "$TMPCFG" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = v3
prompt = no
[ dn ]
CN = $IDENTITY_NAME
O = Tappy
C = US
[ v3 ]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF
openssl req -new -x509 -days 3650 -key "$KEY_PATH" -out "$CERT_PATH" -config "$TMPCFG" >/dev/null 2>&1
rm -f "$TMPCFG"
chmod 600 "$KEY_PATH" 2>/dev/null || true

reexport_legacy_p12
import_p12

if identity_can_sign "$IDENTITY_NAME"; then
  echo "$IDENTITY_NAME"
  exit 0
fi

cat >&2 <<EOF
==> Error: could not install '$IDENTITY_NAME' for codesign.

Create once in Keychain Access:
  Certificate Assistant → Create a Certificate…
  Name: $IDENTITY_NAME
  Identity Type: Self Signed Root
  Certificate Type: Code Signing
Then re-run ./build.sh
EOF
exit 1
