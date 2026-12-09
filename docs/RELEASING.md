# Releasing Lockbox

Notes for moving from the current ad hoc build to a signed and notarized app, and later to the App Store. The code is ready for the first step. What is missing is an Apple Developer Program membership.

## Current state

- Ad hoc signing (`CODE_SIGN_IDENTITY = "-"`), with the hardened runtime on.
- `macos/Lockbox/Lockbox.entitlements` exists with the sandbox explicitly off.
- All filesystem paths come from `macos/Lockbox/Common/AppPaths.swift` (vault, CLI socket, biometric blob). The Rust CLI repeats the socket path in `socket_path_in` in `rust/cli/src/client.rs`.
- `scripts/release.sh` builds the core, the CLI and a Release app into `dist/`, puts the CLI at `Lockbox.app/Contents/Helpers/lockbox`, and signs everything. It signs ad hoc unless `SIGNING_IDENTITY` is set, and notarizes when `NOTARY_PROFILE` is also set.

## What ad hoc signing costs right now

- Gatekeeper blocks the app on any other Mac, so there is no download to offer. Users build from source.
- The CLI approval is keyed to the path of the calling executable, not to a code signature. An ad hoc build has no stable identity to pin. With a Developer ID the app can check the caller's signature (`SecCodeCopyGuestWithAttributes` with the audit token, plus a designated requirement). See the known limitations in [SECURITY.md](../SECURITY.md).
- The app's identity changes on every rebuild. Touch ID enrollment is a Secure Enclave key stored in `biometric.blob`, not a keychain item. Whether an enrollment survives the move to a Developer ID signature has not been tested.

## The switch, once the account exists

1. Join the Apple Developer Program and create a "Developer ID Application" certificate in Xcode (Settings, Accounts, Manage Certificates).
2. In `project.pbxproj`, set `DEVELOPMENT_TEAM` to the team id and change `CODE_SIGN_IDENTITY` from `"-"` to `"Developer ID Application"`.
3. Set up notarytool once:
   `xcrun notarytool store-credentials lockbox-notary --apple-id you@example.com --team-id TEAMID --password app-specific-password`
4. Release:
   `SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=lockbox-notary ./scripts/release.sh`
   The result is `dist/Lockbox.zip`.
5. If Touch ID stops unlocking after the first signed build, turn it off and on again in Settings.
6. Update the install instructions in the README and [CLI.md](CLI.md) so they point at the signed app and the Install button in Settings > Security. The button links `/usr/local/bin/lockbox` to `/Applications/Lockbox.app/Contents/Helpers/lockbox`.

The Developer ID and notarization branches of `release.sh` have not been run yet. Only the ad hoc path has.

## Signing-sensitive spots in the code

- `BiometricUnlock`: a Secure Enclave key whose blob is stored in a file in the support folder. It does not use the keychain today.
- `scripts/build-core.sh` produces `liblockbox_ffi.dylib`. The hardened runtime enforces library validation, so the dylib must be signed with the same identity as the app. `release.sh` signs the dylibs in Frameworks and the CLI first, then the app.
- The `lockbox` CLI in `Contents/Helpers` needs its own hardened runtime signature. `release.sh` gives it one.
- `CLIPeer` and `CLIApproval`: where a signature check on the connecting process would go.
- `GlobalAccessController` (Carbon hotkey) and the CLI socket need no entitlements outside the sandbox.

## App Store phase (optional, later)

This needs the sandbox:

1. Flip `com.apple.security.app-sandbox` to true and add `com.apple.security.files.user-selected.read-write`. Backup and restore already go through NSSavePanel and NSOpenPanel, which qualify.
2. `AppPaths.supportDirectory` keeps working because it resolves inside the container, but the existing vault must be moved from `~/Library/Application Support/Lockbox` into the container on first run. Write the migration in `AppState.bootstrap` behind an existence check.
3. The CLI socket moves into an app group container (`com.apple.security.application-groups`), and `socket_path_in` in the Rust CLI must follow. Keep the two paths in sync by hand.
4. App review needs screenshots, privacy labels (no data collected), and an export compliance answer (standard encryption, exempt).

## Can wait

- Sparkle for auto-updates (Developer ID path only).
- A DMG with a drag-to-Applications layout in place of the zip.
