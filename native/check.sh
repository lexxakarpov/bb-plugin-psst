#!/bin/bash
# Runs the dictation and double-tap checks.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
xcrun swift run --package-path "$src" --scratch-path "$src/../.build/check" --quiet PsstCheck
