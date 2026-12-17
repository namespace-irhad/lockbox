# Security

## Reporting a vulnerability

Please do not open a public issue for a security problem.

Report it privately through GitHub: open the [Security tab](https://github.com/namespace-irhad/lockbox/security/advisories/new) of this repository and choose "Report a vulnerability". Say what you found, how to reproduce it, and which commit you tested.

This is a one-person project. I try to reply within a week. If you want credit, I will name you in the release notes once a fix is out.

## Supported versions

Only the latest commit on `main`. There are no maintained older releases.

## Threat model

Lockbox is a local vault. There is no server and no sync. The only network traffic is for updates. The app downloads the update feed from GitHub Releases once a day if you allow automatic checks, or when you choose Check for Updates, and downloads the new version's zip when you install it. Those requests carry a User-Agent with the app and macOS version, as any download does. Nothing about you or your vault is sent. Updates are verified with an EdDSA signature and the Developer ID signature before they are installed.

It is built to protect against:

- Someone who has a copy of the vault file or a backup but not the master password, recovery key or enrolled fingerprint. Titles, spaces, folders, fields, notes, URLs and the saved folder order are encrypted with XChaCha20-Poly1305 under a random vault key. That key is wrapped by a key derived from the master password with Argon2id (128 MiB, 3 passes).
- Ciphertext being moved around inside the file. Each encrypted value is bound to its secret, its column, the secret's type, environment and expiry, which of the optional notes, URL and space columns are present, and for history rows the version number. Record ids that are not UUIDs are refused, and so is a vault or backup file with tables, indexes, triggers or views Lockbox did not create.
- A leaked recovery key. Replacing the recovery key needs the master password and generates a new vault key, so the old recovery key and any copy of the vault made before cannot open what is saved afterwards.
- Other user accounts on the same Mac. The vault file and the CLI socket are mode 0600 and their folder is created with mode 0700. The app checks that every socket connection comes from your user id, and the `lockbox` tool checks the same about the socket it connects to.
- Use while locked. Locking wipes the vault key from memory, and the CLI gets no data until you unlock again.

It is not built to protect against:

- Code running as your macOS user while the vault is unlocked. That code can read the app's memory, drive the UI, or call the `lockbox` CLI once you have allowed it. The CLI approval prompt is a consent step. It does not separate one of your processes from another.
- A weak master password. The only limit on offline guessing is the cost of Argon2id.
- A program you gave a secret to. Once `lockbox run` or `lockbox get` has handed a value to a process, Lockbox has no control over it.
- Someone with physical access to an unlocked Mac and an unlocked vault.

## Known limitations

These are open and I know about them. A report is still useful if you found a way to make one of them worse than described here.

Command-line access:

- Approval is keyed to the path of the calling executable, taken from the connection's audit token. There is no code-signature check on the caller.
- The caller the app sees is the `lockbox` binary, not the script or agent that started it. After you click Allow, every program running as you can use that binary until the vault locks.
- Unlocking from the prompt a locked call opens counts as Allow for the program that prompt names. Approval is per program path, so the same program's other calls are allowed too. Calls from other programs that waited behind it still get their own Allow prompt. Unlocking from the main window or the menu bar instead approves nothing, and calls that were waiting on the prompt fail if it is closed.
- If the binary at an approved path is replaced, the replacement keeps the approval until the vault locks.
- macOS records the caller when the app accepts a connection, not when the caller connects. A process that connects and then execs another binary in the moment before the accept is seen as that other binary.
- Reads are not scoped. An approved caller can read every secret that is not archived or trashed, including TOTP seeds. There is no per-secret or per-folder switch.
- `lockbox get` and `lockbox totp` print values to stdout. There is no setting that leaves only `lockbox run`.
- The two command-line switches are stored in UserDefaults. The running app ignores outside changes, but a process that runs `defaults write` while Lockbox is closed can turn them on for the next launch. The approval prompt still applies.
- When Lockbox is not running, another process running as you could listen on the socket path and receive what you pipe into `lockbox set` or `lockbox create`. The tool only refuses a socket that belongs to a different user.
- The socket exists whenever the app runs. While command-line access is off, the app refuses every call on it before it reads the request. At most 8 calls are served at a time.
- Any process running as you can make the unlock prompt appear by calling the tool while the vault is locked. The prompt names the calling binary, and after it is closed or times out the app shows none for 30 seconds. A binary can be given any file name, so the name is a hint and not proof.
- The unlock prompt's "Keep unlocked for 10 minutes" box keeps the whole vault open for 10 minutes, for the app window and for every approved caller, not only the caller that asked. Only someone who unlocks in that prompt can tick it, and screen lock, sleep and locking by hand still end it.
- `lockbox run` masks exported values only when they are printed as they are. A command that encodes a value, splits it, or prints it in two parts more than 100 milliseconds apart gets past it. So does a caller that passes `--no-mask`. On a terminal, which includes the pseudo-terminal some agents use, nothing is masked unless `--mask` or `LOCKBOX_MASK=always` is set.
- A `.lockbox` file decides which secrets a command receives. The app asks before it serves a file it has not seen since the last unlock, and shows the folder and every line. The tool ignores a `.lockbox` file that belongs to another user, that others can write to, or that has an access control list, and outside your home folder it does not look in parent folders. What is left is the dialog itself: if you click Allow on a file from a repository you did not write, it gets the secrets it names.
- With "Allow command-line changes" on, an approved caller can fill a secret's history. Lockbox keeps the first version and the newest 9, so ten `lockbox set` calls push out everything you saved in between. The first version is always kept.
- The environment name filter in `lockbox run` is a fixed list. A variable that is not on it and that some program treats as code or as a path to load can still be planted in a field.
- Recent Access in the menu bar is kept in memory, holds 10 entries and is cleared on lock. It is not an audit log.

The vault and the app:

- Trashed and archived state, timestamps and row presence are not authenticated. Someone who can write to the vault file can restore a trashed secret, delete a row, or roll a row back to an older copy without detection. They cannot read or forge content.
- Rows saved before the space feature carry the older format, where blanking the optional encrypted columns is not detected: notes and URL then read as empty, and the space as Personal. A row moves to the current format the next time it is saved, and every row does when the password or recovery key is changed.
- The app's own layout, which today is the order of folders you dragged, is kept in the vault, encrypted with the vault key. Someone who can write to the vault file can swap it for an older copy or remove it, which resets the folder order. A folder order that fails to decrypt is ignored, and dropped when the password or recovery key changes, so it cannot lock you out. Favorites, the manual order of secrets and the last opened secret stay in UserDefaults in plain text, as secret ids only: random UUIDs that do not reveal titles, folders or spaces.
- Decrypted secrets live in ordinary strings while the vault is unlocked and are not wiped from memory when it locks. Only the vault key is locked in memory and zeroed.
- The auto-lock and clipboard-clear timeouts are stored in UserDefaults. The app reads them once at launch and after that changes them only from Settings, so an outside `defaults write` does nothing to a running app. A process that writes them while Lockbox is closed can still change them for the next launch.
- Restoring a backup leaves the previous vault next to the new one as `vault.db.pre-restore-<timestamp>`. It still opens with its old password. Delete it by hand when you no longer need it.
- App windows are not excluded from screen sharing and recordings.
- The master password is not Unicode-normalized. A password with accented characters can produce different bytes on a different keyboard layout.
- The app is not sandboxed. The release build is signed with a Developer ID and notarized. A build from source is ad hoc signed.
- Nobody outside the project has reviewed the code.
