# Lockbox

[![CI](https://github.com/IrhadFejzic/lockbox/actions/workflows/ci.yml/badge.svg)](https://github.com/IrhadFejzic/lockbox/actions/workflows/ci.yml)

An encrypted secrets vault for developers on macOS. It keeps API keys, tokens, SSH keys and .env files in one encrypted file on your Mac, and comes with a `lockbox` command so scripts and AI coding agents can use a secret without you pasting it anywhere.

This is version 0.1.0 and nobody outside the project has reviewed it yet. Read the [security model](#security-model) before you put anything important in it.

![The Lockbox main window](docs/images/library.png)

1. Browse by type or folder.
2. Each secret shows its environment and field names. Values are never in the list.
3. Hidden fields stay masked until you reveal them.

Everything stays on your Mac. There is no account and no sync, and the app does not use the network.

## What it does

- Stores secrets with named fields, a type, an environment (dev, staging, prod), a folder, notes and an optional expiry date
- Searches titles, folders, notes and field names, with a quick-open palette (⌘K) and a global one (⇧⌘Space)
- Reads a pasted .env file into fields and copies a secret back out as .env
- Shows TOTP codes and generates passwords
- Keeps 10 versions of each secret (the original and the 9 latest), and keeps trashed secrets for 30 days
- Unlocks with Touch ID, and has a recovery key in case you forget the master password
- Locks when the screen locks, when the Mac sleeps, and after an idle timeout
- Clears the clipboard after a copy (30 seconds by default)
- Makes encrypted backups and restores from them
- Gives scripts and agents secrets as environment variables through the `lockbox` command
- Comes in English and Bosnian

## Install

There is no signed download yet, so you build it yourself. You need:

- macOS 14 or newer to run the app (built and tested on Apple Silicon)
- Xcode 26 or newer to build it
- Rust 1.91 or newer

```sh
git clone https://github.com/IrhadFejzic/lockbox
cd lockbox
./scripts/run_macos.sh
```

The script builds the Rust core, generates the Swift bindings, builds the app and opens it. The app lands in `macos/build/Build/Products/Debug/Lockbox.app`.

On first launch you set a master password of at least 15 characters, and the app offers you a recovery key.

The vault file is at `~/Library/Application Support/Lockbox/vault.db`.

## Using the CLI with agents

Open Settings > Security in the app and turn on "Enable command-line access".

![The command-line settings](docs/images/settings-cli.png)

1. Off by default. While it is off, every call is refused.
2. A second switch for writes. While it is off, the CLI can only read.

`./scripts/release.sh` builds an app with the `lockbox` command inside (`dist/build/Lockbox.app`), and the Install button in the same settings pane links it to `/usr/local/bin/lockbox`. If you built with `run_macos.sh`, build the command and link it yourself:

```sh
cargo build --release -p lockbox_cli
sudo mkdir -p /usr/local/bin
sudo ln -sf "$PWD/target/release/lockbox" /usr/local/bin/lockbox
```

Put a `.lockbox` file in your project. It maps environment variable names to secrets. It holds names only, so you can commit it:

```
STRIPE_SECRET_KEY = Stripe/secret_key
DATABASE_URL = Postgres/url
```

Then run anything that needs those secrets through `lockbox run`:

```sh
lockbox run -- npm run dev                # the variables from .lockbox, for that one command
lockbox run --env prod -- npm run deploy  # the same titles, from the prod environment
lockbox run stripe -- npm run dev         # or one secret by name: its fields become env vars
lockbox list                              # titles, types, folders and environments, never values
lockbox fields stripe                     # field names and the env var each one becomes
lockbox get github | gh auth login --with-token
lockbox totp cloudflare
```

The CLI talks to the running app over a local socket. If the vault is locked, the app asks you to unlock it with Touch ID or your master password, and the command waits for up to a minute. The app asks you to allow the CLI the first time after each unlock. It also shows you a project's `.lockbox` file and asks you to allow it, once per unlock and again if its lines change.

When an agent runs a command through `lockbox run`, it [masks secret values](docs/CLI.md#masked-output) in the output. The [menu bar icon](docs/CLI.md#the-menu-bar) shows what the command line read and lets you revoke access.

An agent that is allowed to run `lockbox` can read any secret in the vault until it locks or you revoke access. It cannot unlock the vault, reach archived or trashed secrets, or change anything unless you turned on "Allow command-line changes". Tell agents to use `lockbox run`, which keeps the value out of their context.

The full reference, with a block you can paste into your agent's instructions, is in [docs/CLI.md](docs/CLI.md).

## Security model

What is encrypted:

- Your master password goes through Argon2id (128 MiB of memory, 3 passes). The result unwraps a random vault key.
- Titles, folders, fields, notes and URLs are encrypted with XChaCha20-Poly1305 under that key, in current rows and in history.
- Type, environment, expiry date and timestamps are stored in the clear. Type, environment and expiry are tied to the encrypted data, so changing them makes the secret fail to open.
- The vault is one SQLite file that only your user can read (mode 0600).
- Touch ID unlock uses a key in the Secure Enclave. The recovery key is a second, independent way to unwrap the vault key.

What Lockbox protects against:

- Someone who gets a copy of `vault.db` or a backup, for example from a stolen laptop that is powered off or a synced folder.
- Other user accounts on the same Mac. The vault file and the CLI socket are readable only by you.
- Secrets ending up in shell history, dotfiles and chat logs, if you use `lockbox run` instead of pasting.

What it does not protect against:

- Malware, or anything else, running as your macOS user while the vault is unlocked. The decrypted secrets are in the app's memory, and once you allow the CLI any of your programs can call it until the vault locks.
- A weak master password. Argon2id slows offline guessing down but does not stop it.
- Losing both the master password and the recovery key. There is no reset.
- A tool you hand a secret to. Lockbox cannot stop a child process or an agent from printing or uploading an environment variable.

The known open issues are listed in [SECURITY.md](SECURITY.md), along with how to report a vulnerability.

## Development

Rust (`rust/`) owns the crypto and the storage. Swift (`macos/`) is the UI.

```sh
cargo test --workspace --locked
./scripts/build-core.sh
xcodebuild -project macos/Lockbox.xcodeproj -scheme Lockbox test CODE_SIGNING_ALLOWED=NO
```

Run `./scripts/build-core.sh` before opening `macos/Lockbox.xcodeproj` in Xcode, and again after any change under `rust/`. It builds the core library and regenerates the Swift bindings, which are not checked in.

CI runs on every push and pull request: `cargo fmt`, `clippy`, the Rust tests, `cargo-deny`, and the app tests on macOS 26 with Xcode 26.

The project layout and the rules for coding agents are in [AGENTS.md](AGENTS.md). Signing and notarization are covered in [docs/RELEASING.md](docs/RELEASING.md).

## License

MIT. See [LICENSE](LICENSE).
