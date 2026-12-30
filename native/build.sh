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

# With the hardened runtime no other program can load code of its own into the app, and use the permissions of Psst that way.
# Of all that it forbids, the app needs only the microphone.
cat > "$new/entitlements.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.device.audio-input</key>
	<true/>
</dict>
</plist>
PLIST

# With a certificate of its own every build is the same app to macOS, and its permissions stay (certificate.sh). In the
# background, codesign ends together with this script.
sign() { codesign --force --timestamp=none --options runtime --entitlements "$new/entitlements.plist" --sign "$1" "$app" & wait $!; }
own="$out/signing"
if identity="$(./certificate.sh "$own")" && [ -n "$identity" ] && HOME="$own" sign "$identity"; then :
else
  echo "No certificate: macOS will ask for the permissions again after every build" >&2
  sign -
fi
codesign --verify --strict "$app"

signature() { codesign -dr - "$1" 2>/dev/null || true; }
old="$out/Psst.app"
was="$(signature "$old")"
rm -rf "$old"
mv "$app" "$old"

# macOS ties the permissions for the screen and for Accessibility to the signature. After a change of it, or when Psst was removed from this Mac and
# comes back, the entry from before still looks switched on in System Settings and yet allows nothing. So it is removed, and
# macOS asks anew. tccutil only knows apps that are registered, and a new one is not yet.
if [ "$was" != "$(signature "$old")" ]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$old" || true
  for one in ScreenCapture Accessibility; do tccutil reset "$one" app.psst.island || true; done
  # Psst has not asked either, then (Permissions.swift).
  for one in askedForScreen askedForMenus; do defaults delete app.psst.island "$one" 2>/dev/null || true; done
fi
