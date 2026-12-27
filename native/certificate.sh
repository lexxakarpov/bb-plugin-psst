#!/bin/bash
# Makes a certificate for signing Psst.app on this Mac, once, and puts it into the login keychain.
# macOS then recognises every new build as the same app and keeps its permissions.
set -euo pipefail
umask 077
name="Psst Local Signing"
if security find-identity -p codesigning | grep -qF "\"$name\""; then
  echo "Already there: $name"
  exit 0
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/request.cnf" <<CNF
[req]
distinguished_name = subject
x509_extensions = use
prompt = no
[subject]
CN = $name
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
export PASS="$(/usr/bin/openssl rand -hex 24)"
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 7300 -config "$work/request.cnf" \
  -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/cert.pem" -out "$work/both.p12" -passout env:PASS
# Only codesign may use the key, and it cannot be copied out of the keychain. Nothing is marked as trusted.
security import "$work/both.p12" -k "$(security default-keychain -d user | sed 's/^ *"//; s/"$//')" -P "$PASS" -x -T /usr/bin/codesign
echo "Ready: $name"
echo "The next build asks for your password once, because codesign uses the key for the first time. Choose \"Always Allow\";"
echo "with \"Allow\" macOS asks again on every build, and the build waits for the answer."
