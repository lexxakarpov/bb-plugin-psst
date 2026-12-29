#!/bin/bash
# Makes sure that the given folder has a certificate for signing Psst.app, in a keychain of its own.
#
# macOS ties permissions to the signature of an app. With the same certificate every new build is the same app, and the
# permissions stay. The certificate is worth nothing outside this Mac, nothing trusts it, and the keychains of the user
# are neither read nor changed: the folder is a home of its own, with its own list of keychains.
set -euo pipefail
umask 077
mkdir -p "$1/Library/Preferences"
export HOME="$(cd "$1" && pwd)"
name="Psst Signing"
keychain="$HOME/psst.keychain-db"
find_it() { security find-identity -p codesigning "$keychain" 2>/dev/null | awk -v name="\"$name\"" 'index($0, name) { print $2; exit }'; }
unlock() { security unlock-keychain -p "$(cat "$HOME/password" 2>/dev/null)" "$keychain" 2>/dev/null; }
if [ -f "$keychain" ] && unlock && [ -n "$(find_it)" ]; then
  security list-keychains -d user -s "$keychain"
  find_it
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
rm -f "$keychain"
security create-keychain -p "$PASS" "$keychain"
printf %s "$PASS" > "$HOME/password"
# It does not lock itself while a build is running.
security set-keychain-settings "$keychain"
unlock
security import "$work/both.p12" -k "$keychain" -P "$PASS" -x -T /usr/bin/codesign >/dev/null
# Without this macOS asks for a password when codesign uses the key.
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASS" "$keychain" >/dev/null 2>&1
security list-keychains -d user -s "$keychain"
find_it
