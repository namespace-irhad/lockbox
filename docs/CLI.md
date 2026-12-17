# The lockbox command

`lockbox` lets scripts and AI coding agents use secrets from the Lockbox app without anyone typing, pasting or saving the secret to a file.

It does not open the vault file. It asks the running app over a local socket. The app answers only while the vault is unlocked, and asks you to unlock it when a call arrives while it is locked.

## Setup

1. In the app, open Settings > Security and turn on "Enable command-line access". It is off by default.
2. Install the tool. How depends on the build you have:

   - A build made with `scripts/release.sh` carries the tool inside the app, at `Lockbox.app/Contents/Helpers/lockbox`. Click Install next to "Command-line tool" in Settings > Security. That links it to `/usr/local/bin/lockbox`. macOS asks for an administrator password if the folder needs one. Install only replaces an older link. If a file or folder is already at that path, it stops and tells you to move it. It also stops when the app runs from a temporary location, which is what macOS does with an app opened straight from Downloads. Move the app to Applications first. If you move the app afterwards, click Install again.
   - A build made with `scripts/run_macos.sh` has no tool inside, and Settings says so. Build it and link it into a folder on your `PATH`:

     ```sh
     cargo build --release -p lockbox_cli
     sudo mkdir -p /usr/local/bin
     sudo ln -sf "$PWD/target/release/lockbox" /usr/local/bin/lockbox
     ```

3. Run `lockbox list`. If the vault is locked, the app asks you to unlock it, and unlocking in that prompt also allows `lockbox`. If the vault was already unlocked, the app asks whether to allow `lockbox`. Click Allow.

Update the tool whenever you update the app. The two speak a private protocol and an old tool may not work with a new app. A tool installed with the Install button is a link into the app, so it updates with it.

## Commands

```
lockbox list [--json]
lockbox fields <name> [--env <env>] [--space <space>]
lockbox get <name> [--field <field>] [--env <env>] [--space <space>] [--reveal]
lockbox totp <name> [--env <env>] [--space <space>]
lockbox run <name> [--env <env>] [--space <space>] [--mask | --no-mask] -- <cmd> [args]
lockbox run [--env <env>] [--space <space>] [--mask | --no-mask] -- <cmd> [args]
lockbox create <name> [--type <type>] [--space <space>] [--folder <folder>] [--env <env>]
lockbox set <name> <field> [--env <env>] [--space <space>]
lockbox rm <name> [--env <env>] [--space <space>]
lockbox --help
lockbox --version
```

`lockbox --help` (or `-h`) prints the usage text and the exit codes to stdout. Running `lockbox` with no arguments, with a command it does not know, or with a command that is missing its name prints the same text to stderr and exits with code 2.

An option a command does not know is an error, not a name. `lockbox get --help` fails with `unknown option` and exit code 2, and so does an extra argument. Neither message repeats the argument, in case it was a secret typed in the wrong place. A secret whose title starts with `--` cannot be named on the command line.

Secret values never travel in arguments. `create` and `set` read the value from stdin. `create`, `set` and `rm` print their confirmation to stderr, so stdout only ever carries the output of `list`, `fields`, `get` and `totp`.

### --reason

```sh
lockbox run --reason "run the Stripe webhook tests" -- npm test
```

Every command that talks to the app also takes `--reason <text>`, up to 200 characters. A longer one fails with exit code 2 before anything is sent. It goes to the app in the field `reason`. The unlock prompt, the approval prompt and the .lockbox prompt show it under the request as `Reason given: “…”`, on one line, cut to 60 characters, with control characters and text direction marks removed. "Recent Access" in the menu bar shows it next to the call. The app shows it as the caller wrote it and cannot check it, so read it as a claim, not a fact.

### list

```sh
lockbox list
lockbox list --json
```

Prints one secret per line: title, type, folder, environment and space, separated by tabs. A secret with no environment shows `none`. Space is last so scripts written for the older four columns keep working. It never prints values. Archived and trashed secrets are not listed and cannot be reached by any command.

With `--json` it prints the same list as a JSON array of objects with the keys `title`, `type`, `folder`, `environment` and `space`.

### fields

```sh
lockbox fields stripe
```

Prints one line per field: the field name, a tab, and the name of the environment variable `run` would set for it. It never prints values. Use it to see what `lockbox run <name>` exports, or to find the field names for a [.lockbox file](#the-lockbox-file).

For an env-file secret it lists the `KEY` of each `KEY=value` line.

### get

```sh
lockbox get github | gh auth login --with-token
lockbox get stripe --field publishable_key | pbcopy
lockbox get stripe --env prod --reveal
```

Prints one value. Without `--field` it prints the first hidden field that is not empty, the same value ⌘C copies in the app. If no hidden field has a value, it prints the first field that does. A field written exactly as in the secret wins. Otherwise field names ignore case. If that leaves several fields, such as `API_KEY` and `api_key`, or two fields have exactly the same name, the command fails. For an env-file secret, `--field` takes the `KEY` of one of its lines, the same names `lockbox fields` lists.

`get` refuses to print to a terminal unless you pass `--reveal`. Piped output always works.

### totp

```sh
lockbox totp cloudflare
```

Prints the current one-time code. The secret needs a field named `totp`, `otp` or `2fa` holding the base32 seed, or any field holding an `otpauth://` URI.

### run

```sh
lockbox run stripe -- npm run dev
lockbox run stripe --env prod -- npm run deploy
lockbox run -- npm run dev
```

Starts the command with secrets set as environment variables. No shell is involved, and the exit code is the command's own.

With a name, the variables are that secret's fields. Field names are turned into variable names the same way the app's "copy as .env" does it: uppercased, with each run of characters outside `A-Z`, `0-9` and `_` replaced by one `_`, and a `_` put in front if the name starts with a digit. A field named `key` becomes `KEY`, `signing secret` becomes `SIGNING_SECRET`, and `2fa` becomes `_2FA`. `lockbox fields <name>` shows the result without running anything.

For an env-file secret, each `KEY=value` line becomes a variable. If the text is not a valid .env file, the whole text is exported as one variable named `CONTENT`.

Without a name, the variables come from a `.lockbox` file. See [The .lockbox file](#the-lockbox-file).

Some names are refused. See [The environment name filter](#the-environment-name-filter). When the output is not a terminal, or when you pass `--mask`, secret values are replaced in it. See [Masked output](#masked-output).

### create

```sh
pbpaste | lockbox create stripe --type api-key --env prod --space Work --folder Payments
lockbox create myapp --type env-file < .env
```

Creates a secret and stores stdin as its value. The value goes into the type's first field: `key` for `api-key` and `ssh-key`, `token` for `token`, `content` for `env-file`, `secret` for `secure-item`. Trailing newlines are dropped, including Windows `\r\n` line ends. An env-file is stored as its raw text.

Without `--type` the secret is a `secure-item`. Without `--env` it has no environment. Without `--space` it goes into the default space, Personal. Without `--folder` it goes into the default folder, General. Space and folder names ignore case: `--space work` puts the secret into an existing Work space, and keeps that spelling. Run on a terminal with nothing piped in, it creates the secret with an empty field. If stdin is a pipe or a file and it is empty, `create` fails and creates nothing.

Types: `api-key`, `token`, `ssh-key`, `env-file`, `secure-item`. Environments: `none`, `dev`, `staging`, `prod`. Use `none` for secrets that do not belong to an environment, such as an account password.

### set

```sh
pbpaste | lockbox set stripe secret_key
```

Sets one field to the value on stdin. Field names are matched as for `get`. If the secret has no field with that name, a new hidden field is added. Trailing newlines are dropped, as for `create`. An empty value is refused, so a command that fails before `lockbox set` in a pipeline cannot blank the field.

For an env-file secret, `<field>` is the `KEY` of a line in its text, written exactly as in the file. A name that is not a variable name, such as `api-key`, is refused. `set` replaces the value on that line, or adds a `KEY=value` line at the end if there is none. Comments, blank lines, `export` prefixes and the other lines stay as they are.

`set` is careful with env files and refuses, changing nothing, unless all of this holds:

- The text is the secret's only field.
- Every line that is not blank and not a comment is one plain `KEY=value` assignment. A value may be wrapped whole in one pair of `"` or `'`, with no quote or backslash inside. Any other quote, backtick or backslash in a value, a value that starts with `=`, an unquoted value with an inline ` #` comment, and a text that is a single `KEY=` line, which may be a Base64 token, all make `set` refuse.
- The new value is on one line and reads back exactly as given. A value with a line break is refused, since it could not be stored without changing its bytes.
- No key appears twice, also not in a different case. So with `API_KEY` in the file, `set app api_key` is refused rather than adding a second variable that differs only in case.

Fix the text in the app first.

If the secret changes in the app while `set` is writing, `set` reads it again and retries once. If it changed again, `set` fails and leaves it as the app saved it.

`set` needs the exact title. Each change adds a version to the secret's history. See [History and set](#history-and-set).

### rm

```sh
lockbox rm old-token
```

Moves the secret to the trash. It stays there for 30 days and can be restored in the app. `rm` needs the exact title.

## The .lockbox file

A `.lockbox` file in a project directory says which secrets the project needs and what to call them. It holds names only, never values, so you can commit it.

```
# .lockbox
STRIPE_SECRET_KEY = Stripe/secret_key
DATABASE_URL = Postgres/url
```

Each line is `NAME = Title/field`: the environment variable to set, the title of a secret, and one of its fields. Blank lines and lines that start with `#` are ignored. The text after the last `/` is the field, so a title may contain `/`. For an env-file secret the field is the `KEY` of one of its lines.

```sh
lockbox run -- npm run dev
lockbox run --env prod -- npm run deploy
```

`run` without a secret name looks for `.lockbox` in the current directory, then in each parent up to your home directory. Outside your home directory it looks in the current directory only. It asks the app for every line in one request and starts the command with exactly those variables added to its environment.

- The file has to be a regular file that belongs to you, and nobody else may be able to write to it. A symbolic link, a file owned by another user, one that is group-writable or world-writable, or one with an access control list, is skipped with a note on stderr, and the search goes on in the parent. `chmod go-w .lockbox` fixes the mode and `chmod -N .lockbox` removes an access control list. `run` checks and reads the file through one open handle, so it cannot be swapped between the check and the read.
- The first time a `.lockbox` file is used, the app asks whether to allow it. See [The .lockbox prompt](#the-lockbox-prompt). With `--env` or `--space`, the environment or space is sent in the same request, in the field `environment` or `space`, and applies to every line.- Before it asks the app, `run` prints the file it uses and the variable names it sets to stderr, never the values. The line is there even when the run is then denied or fails:

  ```
  lockbox: using /Users/you/app/.lockbox to set STRIPE_SECRET_KEY, DATABASE_URL
  ```

- Titles ignore case. Field names are matched as for `get`. The title has to be the full title. There is no partial matching here.
- `--env` picks the secret with that title in that environment, falling back to one with no environment as described in [How names are matched](#how-names-are-matched), and `--space` the one in that space. Each line falls back on its own. Without them, a title that exists in several environments or spaces is an error.
- A variable name has to pass [the environment name filter](#the-environment-name-filter) and can be set only once. The same goes for `run <name>`: if two fields of the secret turn into the same variable name, such as `api key` and `API_KEY`, nothing runs.
- A line may not contain control characters, the line and paragraph separators U+2028 and U+2029, or text direction marks such as U+202E. The app refuses the same characters.

If any line is wrong, nothing runs. The command exits with code 1 and lists every line that failed:

```
lockbox: /Users/you/app/.lockbox has lines that cannot be read:
  line 3: expected NAME = Title/field
  line 5: PATH cannot be used as an environment variable name
```

```
lockbox: these lines in the .lockbox file cannot be resolved:
  STRIPE_SECRET_KEY: several secrets are titled Stripe. Add --env or --space to pick one
  DATABASE_URL: Postgres has no field named url
  REDIS_URL: no secret is titled Redis
```

### The .lockbox prompt

A `.lockbox` file decides which of your secrets a command receives, and a repository you cloned can bring its own. So the app asks before it serves one. The dialog shows the folder the file is in, every `NAME = Title/field` line, and the `--env` and `--space` the run asked for.

- Deny is the default button. A denied run fails with `the .lockbox file was not allowed in Lockbox`, and the same 30 second pause as for [the approval prompt](#the-approval-prompt) starts.
- Allow covers that file with exactly those lines, in that environment and space, until the vault locks. If a line is added, removed or changed, the file is in another folder, or the run asks for another `--env` or `--space`, the app asks again. Reordering lines or editing comments does not ask again.
- The allowed files are kept in memory only. Locking, "Revoke Access" and turning command-line access off forget them.

Read the lines before you click Allow, above all in a project you did not write.

## Masked output

When stdout or stderr of `lockbox run` is not a terminal, which is how most agents and CI jobs run it, `lockbox` reads the command's output and replaces every exported value with `[lockbox:NAME]`, where `NAME` is the variable:

```
$ lockbox run stripe -- sh -c 'echo "using $KEY"' | cat
using [lockbox:KEY]
```

- Both stdout and stderr are masked as the output arrives. Prompts and progress bars that do not end in a newline show up right away.
- When the end of the output so far could be the start of a value, `lockbox` holds those few bytes back until more output arrives or 100 milliseconds pass. When a command prints a value in two parts more than 100 milliseconds apart, the first part has already been shown by then. The rest is still replaced with `[lockbox:NAME]`.
- Values shorter than 6 bytes are not masked. They would match too much ordinary output.
- A value with several lines, such as a private key, is masked line by line.
- The command's stdin is passed through untouched. Its exit code is passed on, and a command killed by a signal gives 128 plus the signal number.
- SIGTERM and SIGHUP sent to `lockbox` are forwarded to the command. So are SIGINT and SIGQUIT, unless `lockbox` runs in the foreground of a terminal. There Ctrl-C already reaches the command directly.
- Once the command has exited, a signal ends `lockbox` itself. That matters when a background process the command started still holds the output open: `lockbox` keeps copying its output until that process exits or `lockbox` is stopped.

When both stdout and stderr are terminals, nothing is masked. `lockbox` replaces itself with the command, so interactive tools keep their terminal. Some agents and harnesses run commands in a pseudo-terminal, which looks like a terminal to `lockbox`. For those, force masking:

- `--mask` masks that run even on a terminal.
- `LOCKBOX_MASK=always` in the environment does the same for every run. While it is set, `--no-mask` is an error.
- `--no-mask` turns masking off for that run.

Masking catches a value that is printed as it is. A command that encodes the value, splits it or sends it somewhere else gets past it. Treat masking as a guard against accidents.

## How names are matched

`<name>` is compared with secret titles, ignoring case.

- `get`, `totp`, `fields` and `run` take an exact title first. If there is none, they take the one secret whose title contains the text. If several titles contain it, the command fails and lists them.
- `set` and `rm` take the exact title only.

The app lets you keep the same title in several environments or spaces, for example a dev and a prod `Stripe`, or a `Stripe` in Work and one in Personal. Then the name alone is not enough, and the command fails and lists the matches with their environments and spaces:

```
lockbox: several secrets match: Stripe (dev, Work), Stripe (prod, Work). Add --env to pick one
lockbox: several secrets match: Stripe (prod, Work), Stripe (prod, Personal). Add --space to pick one
```

Add `--env dev`, `--env staging` or `--env prod`, or `--space <space>`, to `get`, `totp`, `fields`, `run`, `set` or `rm`. The command then looks only at secrets in that environment or space, and the rules above apply to those. Space names ignore case, as they do in the app. For `run`, the options go before the `--`.

Secrets with no environment, such as a GitHub token you use everywhere, work with every `--env`:

- `--env dev`, `--env staging` or `--env prod` tries these steps in order and stops at the first that finds something: an exact title in that environment, an exact title with no environment, a partial title in that environment, a partial title with no environment. A dev `Stripe` wins over an env-less `Stripe`, an env-less `GitHub` is found with any of the three, and a partial match never beats an exact one. `set` and `rm` use only the two exact steps.
- `--env none` looks only at secrets with no environment.
- Without `--env`, secrets with and without an environment are matched together, as above.

If several secrets match at the step that finds them, the command fails and lists them.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Success |
| 1 | Error. The reason is on stderr as `lockbox: <message>` |
| 2 | Wrong usage. An unknown command or a missing name prints the usage text, another bad argument prints a one-line message |
| 3 | Lockbox is not running, command-line access is off, or the vault is locked and was not unlocked |

For `run`, once the command has started, the exit code is the command's.

Messages you may see with exit code 1:

| stderr | What it means |
|---|---|
| `access was denied in Lockbox` | You clicked Deny, or a Deny happened in the last 30 seconds |
| `the .lockbox file was not allowed in Lockbox` | You clicked Deny in [the .lockbox prompt](#the-lockbox-prompt) |
| `Lockbox is waiting for an answer to another access request. Answer it and try again` | A dialog is already open for another call |
| `Lockbox is answering too many requests at once. Try again` | More than 8 calls were open at the same time |
| `command-line changes are off. Turn on "Allow command-line changes" in Lockbox Settings > Security` | `create`, `set` or `rm` with the write switch off |
| `no secret matches that name` | Check `lockbox list` |
| `several secrets match: a (dev, Work), b (dev, Work)` | Use the full title |
| `several secrets match: a (dev, Work), a (prod, Work). Add --env to pick one` | Add `--env` or `--space`, as the hint says. See [How names are matched](#how-names-are-matched) |
| `that secret is empty` | `get` without `--field` on a secret where no field has a value |
| `that secret has no field with that name` | Check `lockbox fields <name>` |
| `that secret has no one-time code` | `totp` on a secret without a TOTP field |
| `that secret has several fields with that name in different case. ...` | Write the field name exactly as `lockbox fields` prints it |
| `the Lockbox app is older than this lockbox tool and does not understand it. Update the Lockbox app` | See [Tool and app versions](#tool-and-app-versions) |
| `that value cannot be stored in an env file exactly as given, for example because it spans lines. The secret was left unchanged` | `set` on an env-file secret with a value that has a line break |
| `that env file sets this variable more than once, so it was left unchanged. Fix it in Lockbox` | `set` on an env-file secret where a `KEY` appears on several lines, or would after the change, ignoring case |
| `that is not a variable name. Use letters, digits and _, and do not start with a digit` | `set` on an env-file secret with a field that cannot be a `KEY` |
| `lockbox set can only edit an env file whose every line is a plain KEY=value, so it was left unchanged. Edit it in Lockbox` | `set` on an env-file secret it cannot edit safely. See [set](#set) |
| `the secret changed in Lockbox while the command was running. Run the command again` | The secret was renamed, moved, archived, trashed or saved in the app between the moment the command found it and the moment it read or changed it. `set` retries once first |
| `unknown type. Use one of: ...` | `create --type` with a type that does not exist |
| `unknown environment. Use one of: ...` | `--env` with something other than `none`, `dev`, `staging` or `prod` |
| `refusing to run: these fields cannot be exported as environment variables: ...` | See the name filter below |
| `refusing to run: more than one field becomes NAME. ...` | Two fields of the secret map to the same variable name. Rename one of them |
| `run needs a secret name, or a .lockbox file in this directory or one of its parents` | `run` without a name found no `.lockbox` file it may use |
| `... has lines that cannot be read: ...` | The `.lockbox` file has a syntax error or sets a name twice (`line N: NAME is set twice`). See [The .lockbox file](#the-lockbox-file) |
| `... does not name any secrets` | The `.lockbox` file has only blank lines and comments |
| `these lines in the .lockbox file cannot be resolved: ...` | A line names a secret or field that does not exist, or needs `--env` or `--space` |
| `the input is too large, the limit is about 1 MiB` | The value piped to `create` or `set` is too big. The limit is about 1 MiB |
| `refusing to print a secret to the terminal. Pipe the output or pass --reveal` | `get` on a terminal without `--reveal` |
| `pipe the value on stdin, for example: pbpaste \| lockbox set name field` | `set` was run on a terminal with nothing piped in, or the value on stdin was empty |
| `nothing arrived on stdin. Pipe the value, for example: pbpaste \| lockbox create name` | `create` was given an empty pipe or file on stdin |
| `failed to run <cmd>: ...` | `run` could not start the command, for example because it is not on your `PATH` |
| `the Lockbox socket belongs to another user` | Something other than your Lockbox app is listening where the app should be. Nothing was sent to it |

Titles, field names and paths are printed with control characters escaped, for example `\u{1b}` for an escape character, so a name cannot move the cursor or fake another line of output. `list --json` uses JSON escapes.

## Tool and app versions

The tool and the app have to come from the same release or later. Every request the tool sends names its command with `-v2` added, such as `get-v2`. An app from before spaces refuses those names, so a new tool never gets an answer from an old app with different rules. The tool then prints `the Lockbox app is older than this lockbox tool and does not understand it. Update the Lockbox app`.

The app still answers an older tool, with one exception: an older `set` on an env-file secret is refused, because the older tool expects the whole text to be replaced.

## When Lockbox is locked or not running

The CLI cannot unlock the vault. Only you can, in the app.

When a call arrives while the vault is locked, the app shows a small unlock panel that floats above other windows and can be dragged. It takes the master password, or Touch ID when you click its Touch ID button if you have set it up. It says what the call wants, built from the request, for example `lockbox wants to read “Stripe” (prod)` or ``lockbox wants to run `npm` with secrets from .lockbox (3 lines)``. The panel adds the [reason](#--reason) if one was given, and `and 2 more requests` when other calls are waiting too. Names from the request are shown on one line and cut to 60 characters. `run` sends the program name for this, never its arguments. The main window does not open.

The panel floats above other apps' windows, on the current Space and over full-screen apps. Clicking elsewhere does not close it. Press Escape or click Cancel to close it. The call waits up to 60 seconds, and when you unlock, it carries on as if the vault had been open. Calls that arrive while the prompt is showing wait for the same unlock, so you are asked once.

Tick "Keep unlocked for 10 minutes" in the panel before you unlock, and the idle auto-lock waits 10 minutes from the unlock, so an agent that keeps calling doesn't bring the prompt back each time. Only an unlock in that panel starts the 10 minutes, and the box starts unticked in every new panel. Locking from the app or the menu bar, locking the screen and sleep still lock the vault, and the 10 minutes end with that lock. When they run out, the usual idle timeout applies again, so the vault locks at the next check if nothing happened in the app.

If you close the prompt, or nobody unlocks within the 60 seconds, the prompt goes away and the app stays quiet for 30 seconds. Calls in that time fail at once with `Lockbox is locked. Unlock it to continue.` and no prompt appears, so a script that retries in a loop cannot keep asking. Unlocking the app yourself ends the pause.

The call fails with exit code 3 if you cancel the prompt, if nobody unlocks in time, or if the app cannot be reached at all:

| stderr | What to do |
|---|---|
| `Lockbox is not running. Open the app and try again` | Start the app |
| `command-line access is off. Turn on "Enable command-line access" in Lockbox Settings > Security` | Turn the switch on |
| `Lockbox is locked. Unlock it to continue.` | The unlock prompt was closed, or it was closed or timed out in the last 30 seconds. Unlock the app, or wait and run the command again |
| `Lockbox is locked, and nobody unlocked it within 60 seconds. Unlock it and try again` | Unlock the app and run the command again |

While command-line access is off, the app still answers on the socket, but only to refuse every call with the message above.

A script or agent can treat 3 as "ask the user to open and unlock Lockbox".

## The approval prompt

When a call finds the vault locked, the unlock prompt names the program, shows its full path and says whether unlocking lets it read, or read and change, your secrets. Unlocking in that prompt, with the password or Touch ID, counts as Allow for that program until the vault locks. Approval is per program path, so other calls from the same program are allowed too. Calls from other programs that waited behind it still get the dialog below. Unlocking from the main window approves nothing either, and the waiting calls then get the dialog. Unlocking from the menu bar replaces the prompt, so calls waiting on it fail and have to be run again. Characters in the path that would be invisible, such as a trailing space or a direction mark, are shown as `\u{…}` codes.

Otherwise the first call after each unlock opens a dialog in the app. It says what the call wants, as in the unlock prompt, with the [reason](#--reason) if one was given, whether the tool may read, or read and change, and the full path of the `lockbox` binary. The dialog and the .lockbox prompt float above other apps' windows, on the current Space and over full-screen apps, until you answer. The call waits until you answer.

- Deny is the default button, so pressing Return denies. Allow has to be clicked.
- Allow lasts until the vault locks. Locking forgets it. So does "Revoke Access" in the menu bar, and turning command-line access off.
- Deny starts a 30 second pause. During it, calls fail with `access was denied in Lockbox` and no dialog appears. After it, the next call asks again.
- Only one dialog is open at a time. Other calls made while it is open fail at once.

The prompt identifies the `lockbox` binary, not the script or agent that ran it. After you click Allow, any program running as you can use the tool until the vault locks.

## The menu bar

The Lockbox menu bar icon is a closed lock while the vault is locked and an open lock while it is unlocked. Its menu shows where command-line access stands:

- "Command line: off" means the switch in Settings is off.
- "Command line: waiting for approval" means the switch is on and the next call will open the approval prompt.
- "Command line: allowed" means you clicked Allow. "Revoke Access" takes that back without locking the vault, and the next call asks again.

"Recent Access" lists the last 10 things the command line did since the vault was unlocked: the time, the command, the secret's title and the reason, if one was given. Reads (`get`, `run`, `totp`, `fields`) and changes (`create`, `set`, `trash` for `rm`) each get one line per secret, and `list` gets one line. It never shows values. The list is kept in memory only and is cleared when the vault locks.

## The write switch

Settings > Security has a second switch, "Allow command-line changes". It is off by default and only shows while command-line access is on. Both switches show only while the vault is unlocked.

While it is off, `create`, `set` and `rm` fail with exit code 1. The app checks this before it checks the lock, so you get this error even when the vault is locked, and no unlock prompt appears. `list`, `fields`, `get`, `totp` and `run` are not affected. Turning command-line access off turns this switch off too.

## The environment name filter

`run` checks every variable name before it starts the command, whether the name comes from a field or from a `.lockbox` file.

- A name must match `[A-Za-z_][A-Za-z0-9_]*`.
- These names are refused, in any letter case: `PATH`, `HOME`, `SHELL`, `IFS`, `ENV`, `BASH_ENV`, `ZDOTDIR`, `PROMPT_COMMAND`, `PS4`, `EDITOR`, `VISUAL`, `PAGER`, `LESSOPEN`, `LESSCLOSE`, `SSH_ASKPASS`, `SUDO_ASKPASS`, `NODE_OPTIONS`, `NODE_PATH`, `RUBYOPT`, `RUBYLIB`, `PERL5OPT`, `PERL5LIB`, `JAVA_TOOL_OPTIONS`, `JDK_JAVA_OPTIONS`, `_JAVA_OPTIONS`, `DOTNET_STARTUP_HOOKS`, `RUSTC_WRAPPER`, `RUSTFLAGS`, `CARGO_HOME`, `GOFLAGS`, `PIP_CONFIG_FILE`, `GEM_PATH`, `GEM_HOME`, `BUNDLE_GEMFILE`, `CLASSPATH`, `MAKEFLAGS`, `KUBECONFIG`, `TMPDIR`, `SSL_CERT_FILE`, `SSL_CERT_DIR`, `NODE_EXTRA_CA_CERTS`, `CURL_HOME`.
- So is any name that starts with `DYLD_`, `LD_`, `PYTHON`, `GIT_`, `NPM_CONFIG_`, `CARGO_BUILD_`, `CARGO_TARGET_` or `CARGO_ALIAS_`, and any name that ends with `_PROXY`. Tokens such as `CARGO_REGISTRY_TOKEN` and `PIP_INDEX_URL` are allowed.

These variables change how programs load and run, start other programs, pick the certificates and clusters they trust, or reroute network traffic, so a planted field could run code in your command or send its requests somewhere else. The list is `BLOCKED` in `rust/cli/src/env_names.rs`.

If any field fails the check, nothing runs. The command exits with code 1 and names the fields:

```
lockbox: refusing to run: these fields cannot be exported as environment variables: PATH, DYLD_INSERT_LIBRARIES
```

Fields are never skipped silently. Rename or remove the field in the app, then run the command again.

## History and set

Lockbox keeps 10 versions of each secret: the first one it ever saved, and the 9 most recent. When a save would make an 11th, the oldest of the recent ones is dropped. The first version is never dropped.

`set` saves like any other edit, so a rotation script can call it as often as it needs to. The original value stays in the history however many times the script runs, and you can restore it in the app. The versions between the original and the newest 9 do not stay: after ten `set` calls on a secret, anything you saved in between is gone from its history. That is one more reason to leave "Allow command-line changes" off when you do not need it.

## Tips for agents

Paste this into your agent's instructions (CLAUDE.md, AGENTS.md or a system prompt):

```
Secrets for this project are in Lockbox. Use the `lockbox` command.
- If the project has a `.lockbox` file, run commands that need secrets as
  `lockbox run -- <command>`. The file maps environment variable names to
  secrets, and the variables are set for that command only.
- Otherwise find names with `lockbox list` and `lockbox fields <name>`.
  They print titles and field names, not values. Then run
  `lockbox run <name> -- <command>`.
- If a name exists in several environments, add `--env dev`, `--env staging`
  or `--env prod` before the `--`. If it exists in several spaces, add
  `--space <space>`. Ask the user which one if it is not clear.
- Always pass `--mask` to `lockbox run`, as in
  `lockbox run --mask -- <command>`. Secret values in the command's output
  then show up as `[lockbox:NAME]`. That is expected. Do not pass `--no-mask`
  and do not try to work around it.
- `lockbox run` prints one line to stderr that names the `.lockbox` file and
  the variables it sets. That line is from lockbox, not from the command.
- "the .lockbox file was not allowed" means the user said no to that file.
  Stop and ask.
- Do not use `lockbox get` unless a tool can only take the value on stdin,
  and then pipe it straight into that tool. `get` prints the value, and
  anything printed ends up in your context and in the session transcript.
- Never print a secret, echo it, write it to a file or include it in a reply.
- Pass `--reason "<why>"` to every lockbox command, for example
  `lockbox run --reason "run the payment tests" -- npm test`. The user sees
  it when Lockbox asks them to unlock or allow access.
- A command may wait up to a minute while the user unlocks Lockbox. Exit
  code 3 means Lockbox is closed or stayed locked. Stop and ask the user to
  unlock it. Do not retry in a loop.
- "access was denied" means the user said no. Stop and ask.
- Do not run `lockbox create`, `set` or `rm` unless the user asks.
```

What to keep in mind yourself:

- Prefer `run`. With `run` the value goes to the child process and the model never sees it. With `get` and `totp` the value is printed, and an agent's stdout is a pipe, so it lands in the model's context, the provider's logs and the local transcript.
- Set `LOCKBOX_MASK=always` in the environment the agent runs in, for example in the shell profile or the harness settings. Many agents run commands in a pseudo-terminal, where `lockbox run` would not mask on its own. With the variable set, every run is masked and `--no-mask` is refused.
- An agent that can run `lockbox run` can still read a secret if it decides to, for example by unsetting `LOCKBOX_MASK` or by having the command encode the value. Masking stops accidents, and the block above is an instruction. Nothing enforces either.
- Commit a `.lockbox` file to the project. The agent then needs no secret names at all, and the menu bar's "Recent Access" shows you what it read. The app asks you once per unlock to allow the file, and again whenever its lines change, so an agent cannot quietly point it at other secrets.
- Reads are not scoped. An allowed caller can read every secret that is not archived or trashed. If an agent should never see a credential, do not keep it in a vault the agent can reach. Give agents scoped keys that you can revoke.
- Leave "Allow command-line changes" off unless you need it.
- Lock the vault when you are done, or pick "Revoke Access" in the menu bar. Either one revokes the approval.
