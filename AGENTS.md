# Notes for coding agents

Lockbox is a macOS secrets vault with a Rust core, an AppKit and SwiftUI app, and a `lockbox` CLI.

## Layout

```
rust/crypto   Argon2id, XChaCha20-Poly1305, key wrapping
rust/store    SQLite storage
rust/core     vault logic
rust/ffi      UniFFI bindings for Swift
rust/cli      the lockbox command
macos/Lockbox       the app (App, Shell, Features, Model, Common, Support)
macos/LockboxTests  app tests (Swift Testing)
scripts/      build-core.sh, run_macos.sh, release.sh, icon.py
```

## Build and test

- `./scripts/build-core.sh` builds the core library and generates the UniFFI files in `macos/Lockbox/Support/` (`LockboxFFI.swift`, `lockbox_ffiFFI.h`, `lockbox_ffiFFI.modulemap`, `liblockbox_ffi.dylib`). Run it before any Xcode build and after any change under `rust/`. The files are ignored by git. Never edit them by hand.
- Rust: `cargo fmt --all --check`, `cargo clippy --workspace --all-targets --locked -- -D warnings`, `cargo test --workspace --locked`, `cargo deny check`.
- App: `xcodebuild -project macos/Lockbox.xcodeproj -scheme Lockbox test CODE_SIGNING_ALLOWED=NO`. The tests use Swift Testing, so XCTest's "Executed 0 tests" line is expected. Look for "Test run with N tests".
- Run the app: `./scripts/run_macos.sh`.
- CLI only: `cargo build -p lockbox_cli`.

## Code style

- No comments in Rust or Swift. If code needs explaining, rename things until it does not.
- KISS, DRY, YAGNI. Take the simplest change that meets the requirement. Do not add options, layers or dependencies for later.
- Rust owns crypto and storage. Swift is UI only. A change to encryption, key handling, the vault format or SQL goes in `rust/` with a test.
- The `encrypted_project` column, the AAD label `project` and the `v1` tag in the AAD string predate the rename to "folder" and are frozen for format compatibility. Do not rename them.
- Limits and defaults come from Rust through `vaultLimits()` (see `macos/Lockbox/Common/VaultLimits.swift`). Do not copy a constant such as the version cap or the minimum password length into Swift.
- Never log or print secret values, and keep them out of error messages. The workspace lints warn on `println!` outside the CLI for this reason.
- User-facing strings go through `String(localized:)` and need a Bosnian (`bs`) entry in `macos/Lockbox/Localizable.xcstrings`.
- New Swift files are added to `macos/Lockbox.xcodeproj/project.pbxproj` by hand. Files the tests need are also listed in the LockboxTests target.
- Some CLI facts are written twice, once in the app and once in the tool, and must match:
  - the socket path: `macos/Lockbox/Common/AppPaths.swift` and `socket_path_in` in `rust/cli/src/client.rs`
  - the wire commands and error codes: `CLICommand` and `CLIFailure` in `macos/Lockbox/App/CLI/CLIProtocol.swift`, and `command` and `parse_response` in `client.rs`
  - the 60 second unlock wait: `CLIUnlockWait.swift`, and the `UNLOCK_TIMED_OUT` text in `client.rs` and the usage text in `rust/cli/src/main.rs`
  - the 1 MiB request limit: `requestLimit` in `CLIServer.swift` and the `TOO_LARGE` text in `client.rs`
  - the 200 character `--reason` limit: `reasonLimit` in `CLIRequestSummary.swift`, and `REASON_LIMIT`, `REASON_TOO_LONG` and the usage text in `rust/cli/src/main.rs`
- The app's CLI code is in `macos/Lockbox/App/CLI/`. The app answers with codes and data only. Every sentence the tool prints about an app answer is in `rust/cli/src/client.rs`, so do not put user-facing text in a `CLIFailure`.
- In `rust/cli`, arguments go through `flags::parse` with a `Spec`. Do not write another argument loop. Names and titles that come from the vault or from a file are printed through `terminal::printable`. Names `lockbox run` must not export are the `BLOCKED` list in `env_names.rs`.
- If CLI behaviour changes, update `docs/CLI.md` and the usage text in `rust/cli/src/main.rs`.

## Never touch the real vault

The real vault is at `~/Library/Application Support/Lockbox/`. Do not read, write, copy or open anything there, and do not run `lockbox` commands against the running app.

- Rust tests use temporary directories. Keep it that way.
- To try the app, build a copy with a different bundle id and launch it with `CFFIXED_USER_HOME` set to a temp folder. The bundle id matters because `CFFIXED_USER_HOME` does not redirect UserDefaults.
- Do not run `defaults write app.lockbox.macos`.

## Commits

Conventional Commits with the scope `core`, `macos`, `cli` or `ffi`. Do not commit unless asked.
