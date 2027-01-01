#!/bin/bash
# Runs the dictation and double-tap checks, and looks whether the app can be built without Xcode.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
xcrun swift run --package-path "$src" --scratch-path "$src/../.build/check" --quiet PsstCheck

# Most people have only the Command Line Tools. Some macros of Apple, such as @State from the SDK of macOS 27 on, come with a
# compiler plugin that only Xcode has. The compiler looks for it beside the SDK, so a link to the SDK in an empty place hides it.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
sdk="$work/Platform/Developer/SDKs/MacOSX.sdk"
mkdir -p "$(dirname "$sdk")"
ln -s "$(xcrun --sdk macosx --show-sdk-path)" "$sdk"
swiftc="$(xcrun -f swiftc)"
compile() { "$swiftc" -sdk "$sdk" -target "$(uname -m)-apple-macos26.0" -swift-version 5 -suppress-warnings "$@"; }

echo 'import SwiftUI; struct Canary: View { @State private var on = false; var body: some View { Text("\(on)") } }' > "$work/Canary.swift"
if [ "$(xcrun --sdk macosx --show-sdk-version | cut -d. -f1)" -ge 27 ] && compile -typecheck "$work/Canary.swift" 2>/dev/null; then
  echo "The plugins of Xcode are not hidden any more, so nobody knows whether Psst can be built without it" >&2
  exit 1
fi
(cd "$work" && compile -parse-as-library -module-name PsstCore -emit-module -emit-module-path "$work/PsstCore.swiftmodule" "$src"/Sources/PsstCore/*.swift)
if ! compile -module-name Psst -I "$work" -typecheck "$src"/Sources/Psst/*.swift 2> "$work/errors"; then
  grep -E '^[^ ].*error: ' "$work/errors" | sort -u | head -20 >&2
  echo "Psst cannot be built with the Command Line Tools alone. For @State there is @Kept (Kept.swift)." >&2
  exit 1
fi
echo "Builds without Xcode"
