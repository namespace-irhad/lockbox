# Lockbox (native)

Mac-first encrypted secrets vault. Rust owns crypto and SQLite. AppKit owns the window.

This is a clean-stack rewrite of the Flutter app in `../lockbox`. Vault files are **not** interchangeable yet.

```
rust/crypto   Argon2id + XChaCha20-Poly1305
rust/store    SQLite (WAL, secure_delete, defensive)
rust/core     Vault: create / unlock / lock / secret CRUD
rust/ffi      UniFFI → Swift
macos/        AppKit 3-pane + SwiftUI views
```

## Run

```bash
./scripts/run_macos.sh
```

Or open `macos/Lockbox.xcodeproj` after `./scripts/build-core.sh`.

Vault path: `~/Library/Application Support/Lockbox/vault.db` (sandbox container when signed).

## Tests

```bash
cargo test --workspace
```

## Scope

Create vault, unlock/lock, secrets with named fields, type + environment + folders, search, templates, duplicate, TOTP codes (field named `totp`/`otp` or an `otpauth://` value), clipboard auto-clear. No attachments or Windows.
