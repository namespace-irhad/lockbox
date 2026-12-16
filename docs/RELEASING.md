# Releasing Lockbox

Releases are signed with a Developer ID, notarized by Apple and attached to a GitHub release as `Lockbox.zip`.

## One-time setup

1. Install the "Developer ID Application" certificate in the login keychain, together with its private key. Only the team's Account Holder can create it, from a certificate signing request.
2. Store notarization credentials. With an App Store Connect API key:
   `xcrun notarytool store-credentials lockbox-notary --key AuthKey_KEYID.p8 --key-id KEYID --issuer ISSUER_ID`
   An individual API key needs no `--issuer`.
3. The Sparkle update key. `generate_keys` stores an EdDSA private key in the login keychain and prints the public key, which goes in `Info.plist` as `SUPublicEDKey`. The tools are in `macos/build/spm/artifacts/sparkle/Sparkle/bin` after the first build. Back the private key up with `generate_keys -x <file>` and keep that file somewhere safe and offline. Without it no existing install can be updated again; a new key means every user has to download the next version by hand.

`security find-identity -v -p codesigning` shows the identity name to use below.

## Release

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.pbxproj` and `version` in the workspace `Cargo.toml`. Sparkle compares `CURRENT_PROJECT_VERSION`, so it must go up by one every release.
2. Build, sign and notarize:
   `SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=lockbox-notary ./scripts/release.sh`
   The result is a universal (Apple Silicon and Intel) app, stapled, in `dist/Lockbox.zip`, and `dist/appcast.xml`, the update feed signed with the Sparkle key.
3. Check it: `spctl -a -vvv dist/build/Lockbox.app` should say `source=Notarized Developer ID`.
4. Tag and publish:
   `gh release create vX.Y.Z dist/Lockbox.zip dist/appcast.xml --title "Lockbox X.Y.Z" --notes "..."`
   The README links to `releases/latest/download/Lockbox.zip` and the app reads its updates from `releases/latest/download/appcast.xml`, so keep both file names. The tag must match `MARKETING_VERSION`, because the appcast points at `releases/download/vX.Y.Z/Lockbox.zip`.

Without `SIGNING_IDENTITY` the script makes an ad hoc signed build that only runs on the Mac that built it.

## Signing-sensitive spots in the code

- `BiometricUnlock`: a Secure Enclave key whose blob is stored in a file in the support folder. It does not use the keychain. If Touch ID stops unlocking after a change of signing identity, turn it off and on again in Settings.
- The hardened runtime enforces library validation, so `liblockbox_ffi.dylib` must be signed with the same identity as the app. `release.sh` signs the dylibs in Frameworks and the CLI first, then the app.
- The `lockbox` CLI in `Contents/Helpers` needs its own hardened runtime signature. `release.sh` gives it one.
- Sparkle's helpers (`Autoupdate`, `Updater.app` and the two XPC services) are signed inside out before the framework, the framework before the app.
- Debug builds don't start the updater.
- `CLIPeer` and `CLIApproval`: where a signature check on the connecting process would go.
- `GlobalAccessController` (Carbon hotkey) and the CLI socket need no entitlements outside the sandbox.

## App Store (optional, later)

This needs the sandbox:

1. Flip `com.apple.security.app-sandbox` to true and add `com.apple.security.files.user-selected.read-write`. Backup and restore already go through NSSavePanel and NSOpenPanel, which qualify.
2. `AppPaths.supportDirectory` keeps working because it resolves inside the container, but the existing vault must be moved from `~/Library/Application Support/Lockbox` into the container on first run. Write the migration in `AppState.bootstrap` behind an existence check.
3. The CLI socket moves into an app group container (`com.apple.security.application-groups`), and `socket_path_in` in the Rust CLI must follow. Keep the two paths in sync by hand.
4. App review needs screenshots, privacy labels (no data collected), and an export compliance answer (standard encryption, exempt).

## Can wait

- A DMG with a drag-to-Applications layout in place of the zip.
