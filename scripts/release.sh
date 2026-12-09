#!/usr/bin/env bash
set -euo pipefail

# Set SIGNING_IDENTITY ("Developer ID Application: Name (TEAMID)") to sign for
# distribution and NOTARY_PROFILE (a notarytool keychain profile) to notarize.
# Without them the build is ad hoc signed. See docs/RELEASING.md.

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

identity="${SIGNING_IDENTITY:--}"
profile="${NOTARY_PROFILE:-}"
dist="$root/dist"
app="$dist/build/Lockbox.app"
zip="$dist/Lockbox.zip"

timestamp=--timestamp
if [[ "$identity" == - ]]; then
  timestamp=--timestamp=none
fi

sign() {
  codesign --force --options runtime "$timestamp" -s "$identity" "$@"
}

rm -rf "$dist"
mkdir -p "$dist"

echo "==> Rust core and CLI"
./scripts/build-core.sh
cargo build --release -p lockbox_cli

echo "==> App"
xcodebuild -project macos/Lockbox.xcodeproj -scheme Lockbox \
  -configuration Release -quiet ONLY_ACTIVE_ARCH=YES \
  CONFIGURATION_BUILD_DIR="$dist/build" build

echo "==> Embedding the CLI and signing"
mkdir -p "$app/Contents/Helpers"
cp target/release/lockbox "$app/Contents/Helpers/lockbox"

sign "$app"/Contents/Frameworks/*.dylib "$app/Contents/Helpers/lockbox"
sign --entitlements macos/Lockbox/Lockbox.entitlements "$app"
codesign --verify --deep --strict "$app"

if [[ "$identity" == - ]]; then
  echo "==> Done: $app (ad hoc signed, will not pass Gatekeeper on other Macs)"
  exit 0
fi

ditto -c -k --keepParent "$app" "$zip"

if [[ -z "$profile" ]]; then
  echo "==> Done: $zip (signed, not notarized)"
  exit 0
fi

echo "==> Notarizing"
xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait
xcrun stapler staple "$app"
spctl --assess --type execute --verbose "$app"
ditto -c -k --keepParent "$app" "$zip"

echo "==> Done: $zip"
