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
for target in aarch64-apple-darwin x86_64-apple-darwin; do
  cargo build --release --locked -p lockbox_ffi -p lockbox_cli --target "$target"
done
lib=macos/Lockbox/Support/liblockbox_ffi.dylib
lipo -create -output "$lib" target/{aarch64,x86_64}-apple-darwin/release/liblockbox_ffi.dylib
install_name_tool -id "@rpath/liblockbox_ffi.dylib" "$lib"

echo "==> App"
xcodebuild -project macos/Lockbox.xcodeproj -scheme Lockbox \
  -configuration Release -quiet -destination "generic/platform=macOS" \
  ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" \
  CONFIGURATION_BUILD_DIR="$dist/build" build

echo "==> Embedding the CLI and signing"
mkdir -p "$app/Contents/Helpers"
lipo -create -output "$app/Contents/Helpers/lockbox" target/{aarch64,x86_64}-apple-darwin/release/lockbox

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
