#![allow(clippy::print_stdout, clippy::print_stderr)]

mod client;
mod env_names;
mod flags;
mod masking;
mod project_file;
mod run;
mod terminal;
#[cfg(test)]
mod test_support;

use client::{command, request, MALFORMED};
use flags::{Parsed, Spec};
use serde_json::{json, Value};
use std::io::{IsTerminal, Read};
use std::process::ExitCode;
use terminal::printable;

const USAGE: &str = "\
Usage:
  lockbox list [--json]                 List secrets: title, type, folder, environment
  lockbox fields <name> [--env <env>]   List a secret's field names and the env vars run sets
  lockbox get <name> [--field <field>] [--env <env>] [--reveal]
                                        Print a secret value (pipe it, or pass --reveal)
  lockbox totp <name> [--env <env>]     Print the current one-time code
  lockbox run <name> [--env <env>] [--mask | --no-mask] -- <cmd> [args]
                                        Run a command with the secret's fields as env vars
  lockbox run [--env <env>] [--mask | --no-mask] -- <cmd> [args]
                                        Run a command with the env vars from the .lockbox file
  lockbox create <name> [--type <type>] [--folder <folder>] [--env <env>]
                                        Create a secret; the value is read from stdin
  lockbox set <name> <field> [--env <env>]
                                        Set one field; the value is read from stdin
  lockbox rm <name> [--env <env>]       Move a secret to the trash
  lockbox --help                        Print this text
  lockbox --version                     Print the version

Types: api-key, token, ssh-key, env-file, secure-item. Environments: dev, staging, prod.
Secret values never pass through arguments, only stdin.
When secrets in different environments share a name, --env picks one.

A .lockbox file maps env var names to secrets, one per line. It holds names only:
  STRIPE_SECRET_KEY = Stripe/secret_key
  DATABASE_URL = Postgres/url
run without a name looks for it in the current directory and its parents, up to your
home directory. The app asks you to allow each .lockbox file the first time it is used,
and run prints the file and the variable names it exports to stderr.

When stdout or stderr is not a terminal, run replaces exported values in the
command's output with [lockbox:NAME]. --mask does that on a terminal too, and so
does LOCKBOX_MASK=always in the environment. --no-mask turns it off.

The Lockbox app must be running, with command-line access turned on in
Settings > Security. If the vault is locked, the app asks you to unlock it and the
command waits up to 60 seconds. create, set and rm also need \"Allow command-line
changes\". set and rm take the exact secret name. run refuses names that are not
plain environment variable names or would change how programs load (PATH, DYLD_*, ...).

Exit codes:
  0  success
  1  error
  2  wrong usage
  3  Lockbox is not running, command-line access is off, or the vault is locked";

const EXIT_ERROR: u8 = 1;
const EXIT_USAGE: u8 = 2;
const EXIT_UNAVAILABLE: u8 = 3;

const LIST: Spec = Spec {
    values: &[],
    switches: &["--json"],
    positionals: 0..=0,
};
const NAMED: Spec = Spec {
    values: &["--env"],
    switches: &[],
    positionals: 1..=1,
};
const GET: Spec = Spec {
    values: &["--field", "--env"],
    switches: &["--reveal"],
    positionals: 1..=1,
};
const CREATE: Spec = Spec {
    values: &["--type", "--folder", "--env"],
    switches: &[],
    positionals: 1..=1,
};
const SET: Spec = Spec {
    values: &["--env"],
    switches: &[],
    positionals: 2..=2,
};

const PAYLOAD_KEYS: &[(&str, &str)] = &[
    ("--env", "environment"),
    ("--field", "field"),
    ("--type", "type"),
    ("--folder", "folder"),
];

#[derive(Debug)]
enum CliError {
    Usage,
    Arguments(String),
    Unavailable(String),
    Message(String),
}

impl From<String> for CliError {
    fn from(value: String) -> Self {
        Self::Message(value)
    }
}

impl From<&str> for CliError {
    fn from(value: &str) -> Self {
        Self::Message(value.to_string())
    }
}

impl CliError {
    fn exit_code(&self) -> u8 {
        match self {
            Self::Usage | Self::Arguments(_) => EXIT_USAGE,
            Self::Unavailable(_) => EXIT_UNAVAILABLE,
            Self::Message(_) => EXIT_ERROR,
        }
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let result = match args.first().map(String::as_str) {
        Some("--help" | "-h") => {
            println!("{USAGE}");
            Ok(())
        }
        Some("--version") => {
            println!("lockbox {}", env!("CARGO_PKG_VERSION"));
            Ok(())
        }
        Some("list") => list(&args[1..]),
        Some("fields") => fields(&args[1..]),
        Some("get") => get(&args[1..]),
        Some("totp") => totp(&args[1..]),
        Some("run") => run::run(&args[1..]),
        Some("create") => create(&args[1..]),
        Some("set") => set(&args[1..]),
        Some("rm") => remove(&args[1..]),
        _ => Err(CliError::Usage),
    };
    let Err(error) = result else {
        return ExitCode::SUCCESS;
    };
    match &error {
        CliError::Usage => eprintln!("{USAGE}"),
        CliError::Arguments(message)
        | CliError::Unavailable(message)
        | CliError::Message(message) => eprintln!("lockbox: {message}"),
    }
    ExitCode::from(error.exit_code())
}

fn payload(command: &str, positionals: &[&str], parsed: &Parsed<'_>) -> Value {
    let mut payload = json!({"cmd": command});
    for (key, value) in positionals.iter().zip(&parsed.positionals) {
        payload[*key] = json!(value);
    }
    for (flag, key) in PAYLOAD_KEYS {
        if let Some(value) = parsed.value(flag) {
            payload[*key] = json!(value);
        }
    }
    payload
}

fn named(command: &str, args: &[String]) -> Result<Value, CliError> {
    Ok(payload(command, &["query"], &flags::parse(args, &NAMED)?))
}

fn list(args: &[String]) -> Result<(), CliError> {
    let as_json = flags::parse(args, &LIST)?.has("--json");
    let response = request(&json!({"cmd": command::LIST}))?;
    let secrets = response["secrets"].as_array().ok_or(MALFORMED)?;
    if as_json {
        println!("{:#}", response["secrets"]);
    } else {
        print_rows(secrets, &["title", "type", "folder", "environment"]);
    }
    Ok(())
}

fn fields(args: &[String]) -> Result<(), CliError> {
    let response = request(&named(command::FIELDS, args)?)?;
    let fields = response["fields"].as_array().ok_or(MALFORMED)?;
    print_rows(fields, &["name", "variable"]);
    Ok(())
}

fn print_rows(rows: &[Value], columns: &[&str]) {
    for row in rows {
        println!("{}", tab_separated(row, columns));
    }
}

fn tab_separated(row: &Value, columns: &[&str]) -> String {
    columns
        .iter()
        .map(|column| printable(row[*column].as_str().unwrap_or("")))
        .collect::<Vec<_>>()
        .join("\t")
}

fn get(args: &[String]) -> Result<(), CliError> {
    let parsed = flags::parse(args, &GET)?;
    if !parsed.has("--reveal") && std::io::stdout().is_terminal() {
        return Err(
            "refusing to print a secret to the terminal. Pipe the output or pass --reveal".into(),
        );
    }
    print_value(&payload(command::GET, &["query"], &parsed))
}

fn totp(args: &[String]) -> Result<(), CliError> {
    print_value(&named(command::TOTP, args)?)
}

fn print_value(payload: &Value) -> Result<(), CliError> {
    let response = request(payload)?;
    println!("{}", response["value"].as_str().ok_or(MALFORMED)?);
    Ok(())
}

fn create(args: &[String]) -> Result<(), CliError> {
    let mut payload = payload(command::CREATE, &["title"], &flags::parse(args, &CREATE)?);
    if !std::io::stdin().is_terminal() {
        payload["content"] = json!(read_stdin()?);
    }
    eprintln!("created {}", changed_title(&request(&payload)?));
    Ok(())
}

fn set(args: &[String]) -> Result<(), CliError> {
    let mut payload = payload(
        command::SET,
        &["query", "field"],
        &flags::parse(args, &SET)?,
    );
    if std::io::stdin().is_terminal() {
        return Err(
            "pipe the value on stdin, for example: pbpaste | lockbox set name field".into(),
        );
    }
    payload["value"] = json!(read_stdin()?);
    eprintln!("updated {}", changed_title(&request(&payload)?));
    Ok(())
}

fn remove(args: &[String]) -> Result<(), CliError> {
    let response = request(&named(command::TRASH, args)?)?;
    eprintln!("moved {} to the trash", changed_title(&response));
    Ok(())
}

fn changed_title(response: &Value) -> String {
    printable(response["value"].as_str().unwrap_or_default())
}

fn read_stdin() -> Result<String, String> {
    let mut input = String::new();
    std::io::stdin()
        .read_to_string(&mut input)
        .map_err(|error| error.to_string())?;
    Ok(input.trim_end_matches('\n').to_string())
}

#[cfg(test)]
mod tests {
    use super::{flags, named, payload, tab_separated, CliError, CREATE, GET, LIST, SET, USAGE};
    use crate::test_support::words;
    use serde_json::json;

    #[test]
    fn exit_codes_are_distinct() {
        assert_eq!(CliError::Message(String::new()).exit_code(), 1);
        assert_eq!(CliError::Usage.exit_code(), 2);
        assert_eq!(CliError::Arguments(String::new()).exit_code(), 2);
        assert_eq!(CliError::Unavailable(String::new()).exit_code(), 3);
    }

    #[test]
    fn get_takes_a_name_and_optional_flags() {
        let args = words("--reveal stripe --field key --env prod");
        let parsed = flags::parse(&args, &GET).unwrap();
        assert_eq!(
            payload("get", &["query"], &parsed),
            json!({"cmd": "get", "query": "stripe", "field": "key", "environment": "prod"})
        );
        assert!(parsed.has("--reveal"));
    }

    #[test]
    fn named_commands_take_a_name_and_an_environment() {
        assert_eq!(
            named("totp", &words("stripe")).unwrap(),
            json!({"cmd": "totp", "query": "stripe"})
        );
        assert_eq!(
            named("trash", &words("--env prod stripe")).unwrap(),
            json!({"cmd": "trash", "query": "stripe", "environment": "prod"})
        );
    }

    #[test]
    fn named_commands_reject_missing_extra_and_unknown_arguments() {
        assert!(matches!(named("totp", &words("")), Err(CliError::Usage)));
        for (input, expected) in [
            ("a b", "unexpected argument: b"),
            ("a --env", "--env needs a value"),
            ("--help", "unknown option: --help"),
            ("a --reveal", "unknown option: --reveal"),
        ] {
            assert!(matches!(
                named("totp", &words(input)),
                Err(CliError::Arguments(message)) if message == expected
            ));
        }
    }

    #[test]
    fn set_takes_a_name_and_a_field() {
        let args = words("stripe key --env dev");
        assert_eq!(
            payload(
                "set",
                &["query", "field"],
                &flags::parse(&args, &SET).unwrap()
            ),
            json!({"cmd": "set", "query": "stripe", "field": "key", "environment": "dev"})
        );
        assert!(matches!(
            flags::parse(&words("a --env dev"), &SET),
            Err(CliError::Usage)
        ));
    }

    #[test]
    fn create_sends_only_the_flags_that_were_given() {
        let args = words("stripe");
        assert_eq!(
            payload("create", &["title"], &flags::parse(&args, &CREATE).unwrap()),
            json!({"cmd": "create", "title": "stripe"})
        );
        let args = words("--type api-key stripe --folder Work --env prod");
        assert_eq!(
            payload("create", &["title"], &flags::parse(&args, &CREATE).unwrap()),
            json!({
                "cmd": "create",
                "title": "stripe",
                "type": "api-key",
                "folder": "Work",
                "environment": "prod",
            })
        );
        assert!(matches!(
            flags::parse(&words("--type token"), &CREATE),
            Err(CliError::Usage)
        ));
    }

    #[test]
    fn list_takes_only_the_json_flag() {
        assert!(!flags::parse(&words(""), &LIST).unwrap().has("--json"));
        assert!(flags::parse(&words("--json"), &LIST).unwrap().has("--json"));
        for (input, extra) in [("stripe", "stripe"), ("--json more", "more")] {
            assert!(matches!(
                flags::parse(&words(input), &LIST),
                Err(CliError::Arguments(message)) if message == format!("unexpected argument: {extra}")
            ));
        }
    }

    #[test]
    fn rows_are_tab_separated_and_never_carry_other_keys() {
        let row = json!({"title": "Stripe", "type": "api-key", "folder": "Work", "value": "x"});
        assert_eq!(
            tab_separated(&row, &["title", "type", "folder", "environment"]),
            "Stripe\tapi-key\tWork\t"
        );
    }

    #[test]
    fn a_title_with_tabs_or_escape_sequences_stays_in_its_own_cell() {
        let row = json!({"title": "a\tb\n\u{1b}[31m", "type": "token"});
        assert_eq!(
            tab_separated(&row, &["title", "type"]),
            "a\\tb\\n\\u{1b}[31m\ttoken"
        );
    }

    #[test]
    fn usage_names_every_command() {
        for command in [
            "list", "fields", "get", "totp", "run", "create", "set", "rm",
        ] {
            assert!(
                USAGE.contains(&format!("  lockbox {command} ")),
                "{command}"
            );
        }
    }
}
