# Lockbox

[![CI](https://github.com/namespace-irhad/lockbox/actions/workflows/ci.yml/badge.svg)](https://github.com/namespace-irhad/lockbox/actions/workflows/ci.yml)

A macOS vault for developer secrets, with a `lockbox` command that hands them to your scripts and AI coding agents without writing them to a file.

![The Lockbox main window](docs/images/library.png)

1. Browse by type or folder.
2. Each row shows the secret's environment and field names. Values are never in the list.
3. Hidden fields stay masked until you reveal them.

Everything stays on your Mac. There is no account and no sync. The only thing the app downloads is its update feed from GitHub, and only if you allow it.

Version 0.1, signed and notarized by Apple. The [security model](#security-model) lists what it protects against and what it does not.

## Why

API keys end up in `.env` files, shell history and old chat messages. A coding agent working in your repository can open that `.env` like any other file, and then the key is in its context and in a transcript somewhere. Password managers keep secrets safe, but they are shaped around website logins. A Stripe key with a dev value and a prod value does not fit them well.

Lockbox keeps those secrets in one encrypted file. When a command needs them, `lockbox run` asks the unlocked app and sets them as environment variables for that one process. Your project keeps a `.lockbox` file that holds names only.

## Quick start

[Download Lockbox.zip](https://github.com/namespace-irhad/lockbox/releases/latest/download/Lockbox.zip), unzip it and move Lockbox to your Applications folder. It runs on macOS 14 or newer, on Apple Silicon and Intel. To build it yourself, see [Build from source](#build-from-source).

In the app:

1. Set a master password of at least 15 characters, and save the recovery key when the app offers it.
2. Add a secret, for example an API key titled `Stripe` with a field named `secret_key`.
3. Open Settings > Security, turn on "Enable command-line access", and click Install next to "Command-line tool".

In your project, create a `.lockbox` file. Each line maps an environment variable to a secret's title and one of its fields. There are no values in it, so you can commit it:

```
STRIPE_SECRET_KEY = Stripe/secret_key
DATABASE_URL = Postgres/url
```

The name on the left is yours to choose.

Then start your command through `lockbox run`:

```sh
lockbox run -- npm run dev
```

`npm run dev` starts with both variables set. Nothing was written to disk, and the variables are gone when the process exits.

## Using it with AI agents

An agent can find out which secrets exist and run commands with them. It does not need to see a value to do either.

```console
$ lockbox fields stripe
secret_key       SECRET_KEY
publishable_key  PUBLISHABLE_KEY

$ lockbox run --mask -- sh -c 'echo "key: $STRIPE_SECRET_KEY"'
lockbox: using /Users/you/shop/.lockbox to set STRIPE_SECRET_KEY, DATABASE_URL
key: [lockbox:STRIPE_SECRET_KEY]
```

`lockbox list` and `lockbox fields` print titles and field names, never values. When its output is piped, or with `--mask`, `lockbox run` replaces every exported value in the command's output with `[lockbox:NAME]`, so a key that a script prints by accident does not reach the model.

The first call after each unlock makes the app ask whether to allow the `lockbox` binary. It shows the binary's path, Deny is the default button, and Allow lasts until the vault locks.

A second prompt covers the `.lockbox` file. The app shows the folder and every line in it, and asks again whenever a line changes. A repository you cloned cannot quietly ask for other secrets, and neither can an agent that edits the file.

![The .lockbox approval prompt](docs/images/approval.png)

If the vault is locked when a call arrives, the app asks for Touch ID or your master password and the command waits up to 60 seconds. The CLI cannot unlock the vault itself.

Limits:

- Access is not scoped. After you click Allow, any program running as you can read every secret that is not archived or trashed, until the vault locks or you pick "Revoke Access" in the menu bar. Keep credentials an agent must never see in a different vault, and give agents scoped keys that you can revoke.
- Many agents run commands in a pseudo-terminal, where output is not masked by default. Pass `--mask`, or set `LOCKBOX_MASK=always` in the agent's environment.
- Masking catches a value that is printed as it is, which covers accidents. A command that encodes or splits the value gets past it.

[docs/CLI.md](docs/CLI.md#tips-for-agents) has the full reference and a block to paste into your agent's instructions.

## Features

### In the app

- Five types of secret: API keys, tokens, SSH keys, env files and secure items
- Named fields, an optional environment (dev, staging, prod), a folder, notes and an optional expiry date on each secret
- Search over titles, folders, notes and field names, never values
- Quick Open (⌘K) in the app, and a global search (⇧⌘Space) from anywhere

  ![The Quick Open palette](docs/images/palette.png)

- Paste a `.env` file to fill a secret's fields, and copy a secret back out as `.env`
- One-time codes (TOTP) and a password generator
- 10 versions of each secret: the original and the 9 latest
- A trash that keeps secrets for 30 days
- Encrypted backups, and restore from them
- English and Bosnian

### In the terminal

```sh
lockbox run -- npm run dev                # the variables from .lockbox, for that one command
lockbox run --env prod -- npm run deploy  # the same titles, from the prod environment
lockbox run stripe -- npm run dev         # one secret by name: its fields become env vars
lockbox list                              # titles, types, folders and environments
lockbox fields stripe                     # field names and the env var each one becomes
lockbox get github | gh auth login --with-token
lockbox totp cloudflare
pbpaste | lockbox set stripe secret_key   # values come in on stdin, never as arguments
```

- `get` refuses to print to a terminal unless you pass `--reveal`.
- `create`, `set` and `rm` are refused until you turn on "Allow command-line changes".
- Exit code 3 means the app is closed, command-line access is off, or the vault stayed locked. A script can treat it as "ask the user".

### Safety

- Touch ID unlock, and a recovery key in case you forget the master password
- Locks when the screen locks, when the Mac sleeps, and after an idle timeout (5 minutes by default)
- Clears the clipboard after a copy (30 seconds by default)
- `lockbox run` refuses variable names that change how programs load or run, such as `PATH`, `NODE_OPTIONS` and `DYLD_*`
- The menu bar icon lists the last 10 things the command line did, and has "Revoke Access"

## How it compares

| | Lockbox | 1Password with `op` | `.env` files | Doppler, Infisical |
|---|---|---|---|---|
| Where secrets live | One encrypted file on your Mac | 1Password's servers, encrypted, with a local copy | Plain text in the project folder | The vendor's servers, or your own with self-hosted Infisical |
| Account | None | Required | None | Required |
| Works offline | Always | The apps read a cached copy | Yes | Only from a cached copy of the last fetch |
| Sync between machines | No | Yes | By hand | Yes |
| Team sharing | No | Yes | By sending the file | Yes, with access control |
| Made for dev secrets | Yes: secret types, dev/staging/prod, `.env` paste and copy | A general password manager with developer tools (SSH agent, API credential items, Environments) | Yes, it is the format every tool reads | Yes: projects, environments, integrations |
| CLI for scripts and agents | `lockbox run` | `op run` | Not needed. Any process can read the file, agents included | `doppler run`, `infisical run` |
| Masks secrets in command output | Yes when piped, or with `--mask` | Yes, on by default | No | No |
| Independent audit | None | Yes | Does not apply | SOC 2 reports |
| Price and license | Free, MIT | Subscription, closed source | Free | Free tiers and paid plans. Infisical's core is MIT, Doppler is closed source |
| Platform | macOS 14 or newer | macOS, Windows, Linux, iOS, Android, browsers | Anywhere | CLI on macOS, Linux and Windows, with a web dashboard |

### When not to use Lockbox

If you need your secrets on a second machine, shared with a team, or in CI, use one of the others.

## Security model

- Your master password goes through Argon2id (128 MiB of memory, 3 passes). The result unwraps a random vault key.
- Titles, folders, fields, notes and URLs are encrypted with XChaCha20-Poly1305 under that key, in current rows and in history.
- Type, environment, expiry date and timestamps are stored in the clear. Type, environment and expiry are tied to the encrypted data, so changing them makes the secret fail to open.
- The vault is one SQLite file that only your user can read (mode 0600).
- Touch ID unlock uses a key in the Secure Enclave. The recovery key is a second, independent way to unwrap the vault key.

What Lockbox protects against:

- Someone who gets a copy of `vault.db` or a backup, for example from a stolen laptop that is powered off.
- Other user accounts on the same Mac. The vault file and the CLI socket are readable only by you.
- Secrets ending up in shell history, dotfiles and chat logs, if you use `lockbox run` instead of pasting.

What it does not protect against:

- Code running as your macOS user while the vault is unlocked. The decrypted secrets are in the app's memory, and the CLI answers any of your programs once you have allowed it.
- A weak master password. Argon2id slows offline guessing down but does not stop it.
- Losing both the master password and the recovery key. There is no reset.
- A program you hand a secret to. A process started by `lockbox run` can print or upload its environment variables.

The release build is signed with a Developer ID and notarized by Apple. It is not sandboxed. [SECURITY.md](SECURITY.md) lists every known open issue and says how to report a vulnerability.

## Install

Download `Lockbox.zip` from the [latest release](https://github.com/namespace-irhad/lockbox/releases/latest), unzip it and move Lockbox to Applications. The app needs macOS 14 or newer and runs on Apple Silicon and Intel. Move it before you click Install in Settings, because the `lockbox` command is a link into the app.

From version 0.1.1 the app updates itself. On the second launch it asks whether to check for updates automatically, and Lockbox → Check for Updates… works at any time. Version 0.1.0 has no updater, so download 0.1.1 by hand once.

### Build from source

You need Xcode 26 and Rust 1.91, or newer:

```sh
git clone https://github.com/namespace-irhad/lockbox
cd lockbox
./scripts/release.sh
cp -R dist/build/Lockbox.app /Applications/
open /Applications/Lockbox.app
```

`release.sh` builds a universal `dist/build/Lockbox.app` with the `lockbox` command inside. Without a signing identity the app is ad hoc signed, which works on the Mac that built it. Copy it to `/Applications` before you open it. `release.sh` deletes `dist` on every run, so a rebuild breaks the command link of an app left there.

`./scripts/run_macos.sh` makes a debug build and opens it. The app lands in `macos/build/Build/Products/Debug/Lockbox.app` and has no `lockbox` command inside.

The vault file is at `~/Library/Application Support/Lockbox/vault.db`.

### Command-line setup

Open Settings > Security while the vault is unlocked. The switches are under Command Line.

![The command-line settings](docs/images/settings-cli.png)

1. "Enable command-line access" is off by default. While it is off, every call is refused.
2. Install, next to "Command-line tool", links `lockbox` to `/usr/local/bin/lockbox`. macOS asks for an administrator password if that folder needs one.
3. "Allow command-line changes" is a second switch for writes. While it is off, the CLI can only read.

The Install row shows only in a `release.sh` build. With a `run_macos.sh` build, build the command and link it yourself:

```sh
cargo build --release -p lockbox_cli
sudo mkdir -p /usr/local/bin
sudo ln -sf "$PWD/target/release/lockbox" /usr/local/bin/lockbox
```

If you move the app, click Install again. The link points into the app.

## FAQ

### Does it sync?

No. The vault is one file on one Mac. The app can make an encrypted backup and restore from it, and moving that file around is up to you.

### What if I forget the master password?

The recovery key opens the vault, and so does Touch ID if you turned it on. Without the master password and the recovery key, nobody can open it.

### Why not just use 1Password?

If you already pay for 1Password and `op run` works for you, keep it. It syncs and it has been audited. Lockbox is for developers who want their secrets in a local file with no account, in an app laid out around environments and `.env` files.

## Development

Rust (`rust/`) owns the crypto and the storage. Swift (`macos/`) is the UI.

```sh
cargo test --workspace --locked
./scripts/build-core.sh
xcodebuild -project macos/Lockbox.xcodeproj -scheme Lockbox test CODE_SIGNING_ALLOWED=NO
```

The app tests use Swift Testing, which prints "Test run with N tests". XCTest's "Executed 0 tests" line is expected.

Run `./scripts/build-core.sh` before opening `macos/Lockbox.xcodeproj` in Xcode, and again after any change under `rust/`. It builds the core library and regenerates the Swift bindings, which are not checked in.

CI runs on pushes to `main` and on pull requests: `cargo fmt`, `clippy`, the Rust tests, `cargo-deny`, and the app tests on macOS 26 with Xcode 26.

The project layout and the rules for coding agents are in [AGENTS.md](AGENTS.md). Signing and notarization are covered in [docs/RELEASING.md](docs/RELEASING.md).

## License

MIT. See [LICENSE](LICENSE).
