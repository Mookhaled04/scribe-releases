#!/bin/bash
# Puts a self-signed code-signing certificate in a keychain of its own on the build Mac and tells
# the next steps to sign with it (SCRIBE_MAC_SIGNING_POLICY, SCRIBE_MAC_IDENTITY in $GITHUB_ENV).
#
#   import_cert.sh release    the release certificate: MAC_CERT_P12 (base64), MAC_CERT_PASSWORD and
#                             the pin MAC_CERT_SHA1 from the environment. Fails unless the
#                             certificate's SHA-1 is the pin: installed copies accept updates signed
#                             with that one certificate only.
#   import_cert.sh throwaway  a new certificate made here, for tests. It never leaves the runner,
#                             and mac-publish refuses a build signed with it (no pin match).
#
# The certificate is trusted for code signing on this runner only; users' Macs never trust it.
set -euo pipefail
MODE="${1:-}"
D="$RUNNER_TEMP/mac-signing"; mkdir -p "$D"; chmod 700 "$D"
SSL=/usr/bin/openssl   # LibreSSL: reads the 3DES .p12 that security import expects
cleanup() { rm -f "$D/key.pem" "$D/cert.p12"; }
trap cleanup EXIT

case "$MODE" in
  release)
    [ -n "${MAC_CERT_P12:-}" ] || { echo '::error::MAC_CERT_P12 is not set'; exit 1; }
    [ -n "${MAC_CERT_PASSWORD:-}" ] || { echo '::error::MAC_CERT_PASSWORD is not set'; exit 1; }
    PIN="$(printf '%s' "${MAC_CERT_SHA1:-}" | tr 'A-F' 'a-f' | tr -d ' :')"
    [[ "$PIN" =~ ^[0-9a-f]{40}$ ]] || { echo '::error::the repository variable MAC_CERT_SHA1 (40 hex) is not set: the release certificate must be pinned'; exit 1; }
    # a secret pasted or piped on Windows can carry a byte order mark or line breaks: drop them.
    # python decodes the one long base64 line that macOS base64 -D refuses. On failure it says
    # only the length and what kind of characters are wrong, never the value.
    python3 - "$D/cert.p12" <<'PY' || exit 1
import base64, binascii, os, sys
raw = os.environ['MAC_CERT_P12'].lstrip('﻿')
clean = ''.join(raw.split())
try:
    data = base64.b64decode(clean, validate=True)
except (binascii.Error, ValueError):
    bad = sorted({hex(ord(c)) for c in clean if not (c.isalnum() and c.isascii()) and c not in '+/='})
    print(f'::error::MAC_CERT_P12 is not base64 ({len(clean)} characters, unexpected: {bad[:5]})')
    sys.exit(1)
open(sys.argv[1], 'wb').write(data)
PY
    MAC_CERT_PASSWORD="$(python3 -c 'import os; print(os.environ["MAC_CERT_PASSWORD"].lstrip("﻿").strip(), end="")')"
    export MAC_CERT_PASSWORD
    PASS="$MAC_CERT_PASSWORD"
    "$SSL" pkcs12 -in "$D/cert.p12" -passin env:MAC_CERT_PASSWORD -nokeys -clcerts 2> /dev/null \
      | "$SSL" x509 -out "$D/cert.pem" 2> /dev/null || { echo '::error::MAC_CERT_P12 does not open with MAC_CERT_PASSWORD'; exit 1; }
    ;;
  throwaway)
    PIN=''
    cat > "$D/req.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Scribe Build Test (throwaway)
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
    "$SSL" req -x509 -newkey rsa:2048 -nodes -days 30 -config "$D/req.cnf" -keyout "$D/key.pem" -out "$D/cert.pem" 2> /dev/null
    PASS="$(uuidgen)"
    "$SSL" pkcs12 -export -inkey "$D/key.pem" -in "$D/cert.pem" -out "$D/cert.p12" -passout "pass:$PASS"
    ;;
  *) echo 'usage: import_cert.sh release|throwaway'; exit 2 ;;
esac

SHA1="$("$SSL" x509 -in "$D/cert.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' | tr 'A-F' 'a-f')"
NAME="$("$SSL" x509 -in "$D/cert.pem" -noout -subject -nameopt multiline | sed -n 's/^ *commonName *= *//p' | head -1)"
[ -n "$NAME" ] || { echo '::error::the certificate has no common name'; exit 1; }
echo "certificate: $NAME, SHA-1 $SHA1, valid until $("$SSL" x509 -in "$D/cert.pem" -noout -enddate | cut -d= -f2)"
if [ -n "$PIN" ] && [ "$SHA1" != "$PIN" ]; then
  echo "::error::MAC_CERT_P12 holds certificate $SHA1, not the pinned $PIN. Installed copies would refuse every update signed with it."
  exit 1
fi

KC="$RUNNER_TEMP/scribe-signing.keychain-db"
KP="$(uuidgen)"
security create-keychain -p "$KP" "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p "$KP" "$KC"
# -x: the private key cannot be exported again: build steps (npm/pip install scripts) run while
# this keychain is unlocked, and may at most ask codesign to sign, never copy the key out
security import "$D/cert.p12" -k "$KC" -P "$PASS" -x -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KP" "$KC" > /dev/null
security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')
sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$D/cert.pem"
security find-identity -v -p codesigning | grep -qF "\"$NAME\"" || { echo "::error::$NAME is not a valid code-signing identity after import"; security find-identity -p codesigning; exit 1; }

{
  echo "SCRIBE_MAC_SIGNING_POLICY=self-signed"
  echo "SCRIBE_MAC_IDENTITY=$NAME"
  # build_macos.sh fails if Scribe.app ends up signed with anything else
  [ -z "$PIN" ] || echo "SCRIBE_MAC_CERT_SHA1=$PIN"
  echo "SCRIBE_SIGNING_KEYCHAIN=$KC"
} >> "$GITHUB_ENV"
echo "signing with $NAME ($MODE)"
