#!/bin/bash
set -euo pipefail

# Lockbox release pipeline.
#
# Runs fully today for an unsigned build. The signing and notarization steps
# activate once these are set (see docs/RELEASING.md for one-time setup):
#   SIGNING_IDENTITY  "Developer ID Application: Your Name (TEAMID)"
#   NOTARY_PROFILE    notarytool keychain profile name

root="$(cd "$(dirname "$0")/.." && pwd)"
identity="${SIGNING_IDENTITY:-}"
profile="${NOTARY_PROFILE:-}"
dist="$root/dist"
entitlements="$root/macos/Lockbox/Lockbox.entitlements"

rm -rf "$dist"
mkdir -p "$dist"

echo "==> Rust core and CLI (release)"
"$root/scripts/build-core.sh"
cargo build --release -p lockbox_cli

echo "==> App (Release configuration)"
xcodebuild -project "$root/macos/Lockbox.xcodeproj" \
  -scheme Lockbox -configuration Release \
  CONFIGURATION_BUILD_DIR="$dist/build" build | tail -1

app="$dist/build/Lockbox.app"

echo "==> Embedding CLI into the bundle"
mkdir -p "$app/Contents/Helpers"
cp "$root/target/release/lockbox" "$app/Contents/Helpers/lockbox"

if [[ -z "$identity" ]]; then
  echo "==> SIGNING_IDENTITY not set: leaving the build ad hoc signed."
  echo "    The app is at $app but will not pass Gatekeeper on other Macs."
  exit 0
fi

echo "==> Signing nested code, then the app"
find "$app/Contents/Frameworks" -name "*.dylib" -print0 2>/dev/null \
  | xargs -0 -I{} codesign --force --options runtime --timestamp -s "$identity" "{}"
codesign --force --options runtime --timestamp -s "$identity" \
  "$app/Contents/Helpers/lockbox"
codesign --force --options runtime --timestamp \
  --entitlements "$entitlements" -s "$identity" "$app"
codesign --verify --deep --strict "$app"

echo "==> Notarizing"
if [[ -z "$profile" ]]; then
  echo "    NOTARY_PROFILE not set: skipping notarization."
  exit 0
fi
ditto -c -k --keepParent "$app" "$dist/Lockbox.zip"
xcrun notarytool submit "$dist/Lockbox.zip" \
  --keychain-profile "$profile" --wait
xcrun stapler staple "$app"
spctl --assess --type execute --verbose "$app"

echo "==> Done: $app"
