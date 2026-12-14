# Releasing Lockbox

Releases are signed with a Developer ID, notarized by Apple and attached to a GitHub release as `Lockbox.zip`.

## One-time setup

1. Install the "Developer ID Application" certificate in the login keychain, together with its private key. Only the team's Account Holder can create it, from a certificate signing request.
2. Store notarization credentials. With an App Store Connect API key:
   `xcrun notarytool store-credentials lockbox-notary --key AuthKey_KEYID.p8 --key-id KEYID --issuer ISSUER_ID`
   An individual API key needs no `--issuer`.

`security find-identity -v -p codesigning` shows the identity name to use below.

## Release

1. Bump `MARKETING_VERSION` in `project.pbxproj` and `version` in the workspace `Cargo.toml`.
2. Build, sign and notarize:
   `SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=lockbox-notary ./scripts/release.sh`
   The result is a universal (Apple Silicon and Intel) app, stapled, in `dist/Lockbox.zip`.
3. Check it: `spctl -a -vvv dist/build/Lockbox.app` should say `source=Notarized Developer ID`.
4. Tag and publish:
   `gh release create vX.Y.Z dist/Lockbox.zip --title "Lockbox X.Y.Z" --notes "..."`
   The README links to `releases/latest/download/Lockbox.zip`, so keep the file name.

Without `SIGNING_IDENTITY` the script makes an ad hoc signed build that only runs on the Mac that built it.

## Signing-sensitive spots in the code

- `BiometricUnlock`: a Secure Enclave key whose blob is stored in a file in the support folder. It does not use the keychain. If Touch ID stops unlocking after a change of signing identity, turn it off and on again in Settings.
- The hardened runtime enforces library validation, so `liblockbox_ffi.dylib` must be signed with the same identity as the app. `release.sh` signs the dylibs in Frameworks and the CLI first, then the app.
- The `lockbox` CLI in `Contents/Helpers` needs its own hardened runtime signature. `release.sh` gives it one.
- `CLIPeer` and `CLIApproval`: where a signature check on the connecting process would go.
- `GlobalAccessController` (Carbon hotkey) and the CLI socket need no entitlements outside the sandbox.

## App Store (optional, later)

This needs the sandbox:

1. Flip `com.apple.security.app-sandbox` to true and add `com.apple.security.files.user-selected.read-write`. Backup and restore already go through NSSavePanel and NSOpenPanel, which qualify.
2. `AppPaths.supportDirectory` keeps working because it resolves inside the container, but the existing vault must be moved from `~/Library/Application Support/Lockbox` into the container on first run. Write the migration in `AppState.bootstrap` behind an existence check.
3. The CLI socket moves into an app group container (`com.apple.security.application-groups`), and `socket_path_in` in the Rust CLI must follow. Keep the two paths in sync by hand.
4. App review needs screenshots, privacy labels (no data collected), and an export compliance answer (standard encryption, exempt).

## Can wait

- Sparkle for auto-updates.
- A DMG with a drag-to-Applications layout in place of the zip.
