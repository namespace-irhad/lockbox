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
spm="$root/macos/build/spm"
sparkle_bin="$spm/artifacts/sparkle/Sparkle/bin"
sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"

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
  -clonedSourcePackagesDirPath "$spm" \
  ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" \
  CONFIGURATION_BUILD_DIR="$dist/build" build

echo "==> Embedding the CLI and signing"
mkdir -p "$app/Contents/Helpers"
lipo -create -output "$app/Contents/Helpers/lockbox" target/{aarch64,x86_64}-apple-darwin/release/lockbox

sign "$app"/Contents/Frameworks/*.dylib "$app/Contents/Helpers/lockbox"
sign "$sparkle/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
sign "$sparkle/Autoupdate" "$sparkle/Updater.app"
sign "$app/Contents/Frameworks/Sparkle.framework"
sign --entitlements macos/Lockbox/Lockbox.entitlements "$app"
codesign --verify --deep --strict "$app"

if [[ "$identity" == - ]]; then
  echo "==> Done: $app (ad hoc signed, will not pass Gatekeeper on other Macs)"
  exit 0
fi

update_key="$("$sparkle_bin/generate_keys" -p)"
if [[ "$update_key" != "$(/usr/libexec/PlistBuddy -c "Print SUPublicEDKey" "$app/Contents/Info.plist")" ]]; then
  echo "The Sparkle key in the keychain does not match SUPublicEDKey in Info.plist" >&2
  exit 1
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

echo "==> Appcast"
version="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")"
mkdir -p "$dist/updates"
cp "$zip" "$dist/updates/"
"$sparkle_bin/generate_appcast" \
  --download-url-prefix "https://github.com/namespace-irhad/lockbox/releases/download/v$version/" \
  -o "$dist/appcast.xml" "$dist/updates"
signature="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$dist/appcast.xml")"
"$sparkle_bin/sign_update" --verify "$zip" "$signature"
"$sparkle_bin/sign_update" --verify "$dist/appcast.xml"

echo "==> Done: $zip and $dist/appcast.xml"
