#!/bin/bash
# build.sh <folder>: makes Psst.app in that folder. Whatever is there of an older one is used again, so the first time takes longest.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")"
mkdir -p "$1"
out="$(cd "$1" && pwd)"

compile() { xcrun swift build -c release --product Psst --scratch-path "$out/.swift-build" "$@"; }
compile
made="$(compile --show-bin-path)/Psst"

# Everything happens beside the old app, which keeps running, and stays if something goes wrong.
new="$(mktemp -d "$out/.new.XXXXXX")"
app="$new/Psst.app"
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$new"' EXIT
trap 'exit 143' TERM
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
cp "$made" "$app/Contents/MacOS/"

# With a certificate of its own every build is the same app to macOS, and its permissions stay (certificate.sh). One called
# "Psst Local Signing" in the keychain of the user goes first; codesign may then wait for an answer in a window of macOS,
# and in the background it ends together with this script.
sign() { codesign --force --timestamp=none --sign "$1" "$app" & wait $!; }
own="$out/signing"
if theirs="$(security find-identity -p codesigning | awk '/"Psst Local Signing"/ { print $2; exit }')" && [ -n "$theirs" ] && sign "$theirs"; then :
elif identity="$(./certificate.sh "$own")" && [ -n "$identity" ] && HOME="$own" sign "$identity"; then :
else
  echo "No certificate: macOS will ask for the permissions again after every build" >&2
  sign -
fi
codesign --verify --strict "$app"

# macOS ties the screen recording permission to the signature. After a change of it the old entry still looks
# switched on in System Settings and yet allows nothing, so it is removed and macOS asks anew.
signature() { codesign -dr - "$1" 2>/dev/null || true; }
old="$out/Psst.app"
if [ -d "$old" ] && [ "$(signature "$old")" != "$(signature "$app")" ]; then
  tccutil reset ScreenCapture app.psst.island || true
fi
rm -rf "$old"
mv "$app" "$old"
