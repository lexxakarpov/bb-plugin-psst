#!/bin/bash
# Builds the last commit as bb does when somebody installs the plugin: a fresh copy, and no packages that only we have.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
copy="$(mktemp -d)"
trap 'rm -rf "$copy"' EXIT
git -C "$here" archive "${1:-HEAD}" | tar -x -C "$copy"
cd "$copy"
npm ci --omit=dev --ignore-scripts --no-audit --no-fund --loglevel=error
bb plugin build .
echo "Can be installed"
