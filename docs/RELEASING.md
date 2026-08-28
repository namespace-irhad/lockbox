# Releasing Lockbox

This is the context for moving from the current ad hoc build to a properly
signed app, and later to the App Store. Everything code-side is already
prepared; the missing ingredient is an Apple Developer Program membership.

## Current state

- Ad hoc signing (`CODE_SIGN_IDENTITY = "-"`), hardened runtime already on.
- `macos/Lockbox/Lockbox.entitlements` exists with the sandbox explicitly off.
- All filesystem paths go through one switch point: `Common/AppPaths.swift`
  (vault, CLI socket, biometric blob). The Rust CLI mirrors the socket path in
  `rust/cli/src/main.rs` `socket_path()`.
- `scripts/release.sh` runs the whole pipeline today and activates signing and
  notarization when the environment variables are set.

## What ad hoc signing costs us right now

- Gatekeeper blocks the app on any other Mac.
- The code signature changes on every rebuild, so the Touch ID keychain
  binding is fragile: macOS ties keychain items to the signing identity, and
  identity churn can force re-enrollment.
- The CLI socket trusts any same-user process. With a stable identity we can
  add signature checks on connecting clients.

## The switch, once the account exists

1. Join the Apple Developer Program and create a "Developer ID Application"
   certificate in Xcode (Settings, Accounts, Manage Certificates).
2. In `project.pbxproj`, set `DEVELOPMENT_TEAM` to the team id and change
   `CODE_SIGN_IDENTITY` from `"-"` to `"Developer ID Application"`.
3. One-time notarytool setup:
   `xcrun notarytool store-credentials lockbox-notary --apple-id you@example.com --team-id TEAMID --password app-specific-password`
4. Release: `SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=lockbox-notary ./scripts/release.sh`
5. After the first signed build, re-enroll Touch ID once in Settings
   (the old enrollment was bound to the ad hoc signature).

## Signing-sensitive spots in the code

- `BiometricUnlock`: Secure Enclave key plus keychain item. Stable identity
  fixes rebuild fragility. Optional follow-up: set an explicit
  `kSecAttrAccessGroup` once a team id exists.
- `scripts/build-core.sh`: produces `liblockbox_ffi.dylib`. Hardened runtime
  enforces library validation, so the dylib must be signed with the same
  identity as the app. `release.sh` signs every dylib in Frameworks first.
- The `lockbox` CLI binary is embedded at `Contents/Helpers/lockbox` and needs
  its own hardened runtime signature. Users symlink it onto PATH from there.
- `GlobalAccessController` (Carbon hotkey) and the CLI socket need no
  entitlements outside the sandbox.

## App Store phase (optional, later)

Requires the sandbox, which is real but contained work:

1. Flip `com.apple.security.app-sandbox` to true and add
   `com.apple.security.files.user-selected.read-write` (backup and restore
   already go through NSSavePanel and NSOpenPanel, which qualify).
2. `AppPaths.supportDirectory` keeps working (it resolves inside the
   container), but the existing vault must be migrated from
   `~/Library/Application Support/Lockbox` into the container on first run.
   Write the migration in `AppState.bootstrap` behind an existence check.
3. The CLI socket path moves into an app group container
   (`com.apple.security.application-groups`), and the Rust CLI's
   `socket_path()` must follow. Keep both paths in sync by hand; they are the
   only cross-language constants in the project.
4. App review needs screenshots, privacy labels (no data collected), and an
   export compliance answer (uses standard encryption, exempt).

## Distribution polish that can wait

- Sparkle for auto-updates (Developer ID path only).
- A DMG with a drag-to-Applications layout instead of the zip.
