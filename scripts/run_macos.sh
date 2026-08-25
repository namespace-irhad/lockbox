#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

./scripts/build-core.sh

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodebuild -project macos/Lockbox.xcodeproj -scheme Lockbox -configuration Debug \
  -derivedDataPath macos/build build

open macos/build/Build/Products/Debug/Lockbox.app
