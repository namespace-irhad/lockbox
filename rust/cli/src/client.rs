use crate::terminal::printable;
use crate::CliError;
use serde_json::Value;
use std::ffi::{CStr, OsStr};
use std::io::{Read, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};

pub mod command {
    pub const LIST: &str = "list";
    pub const GET: &str = "get";
    pub const RUN: &str = "run";
    pub const FIELDS: &str = "fields";
    pub const TOTP: &str = "totp";
    pub const CREATE: &str = "create";
    pub const SET: &str = "set";
    pub const TRASH: &str = "trash";
    pub const PROTOCOL_SUFFIX: &str = "-v2";
}

pub const MALFORMED: &str = "malformed response from Lockbox";

const NOT_RUNNING: &str = "Lockbox is not running. Open the app and try again";
const NO_HOME: &str = "cannot find your home directory";
const FOREIGN_SOCKET: &str = "the Lockbox socket belongs to another user";
const ACCESS_OFF: &str = "command-line access is off. Turn on \"Enable command-line access\" \
                          in Lockbox Settings > Security";
const LOCKED: &str = "Lockbox is locked. Unlock it to continue.";
const UNLOCK_TIMED_OUT: &str =
    "Lockbox is locked, and nobody unlocked it within 60 seconds. Unlock it and try again";
const DENIED: &str = "access was denied in Lockbox";
const PROJECT_DENIED: &str = "the .lockbox file was not allowed in Lockbox";
const APPROVAL_PENDING: &str =
    "Lockbox is waiting for an answer to another access request. Answer it and try again";
const CHANGES_OFF: &str = "command-line changes are off. Turn on \"Allow command-line changes\" \
                           in Lockbox Settings > Security";
const TOO_LARGE: &str = "the input is too large, the limit is about 1 MiB";
const BUSY: &str = "Lockbox is answering too many requests at once. Try again";
const NOT_FOUND: &str = "no secret matches that name";
const EMPTY: &str = "that secret is empty";
const NO_FIELD: &str = "that secret has no field with that name";
const AMBIGUOUS_FIELD: &str = "that secret has several fields with that name in different case. \
                               Write the name exactly as in the secret";
const NO_TOTP: &str = "that secret has no one-time code";
const CHANGED: &str =
    "the secret changed in Lockbox while the command was running. Run the command again";
const UNREADABLE_ENV_FILE: &str =
    "lockbox set can only edit an env file whose every line is a plain KEY=value, so it was \
     left unchanged. Edit it in Lockbox";
const INVALID_VARIABLE: &str =
    "that is not a variable name. Use letters, digits and _, and do not start with a digit";
const APP_TOO_OLD: &str =
    "the Lockbox app is older than this lockbox tool and does not understand it. Update the \
     Lockbox app";
const TOOL_TOO_OLD: &str =
    "this lockbox tool is older than the app. Update it to set env-file variables";
const UNSUPPORTED_VALUE: &str = "that value cannot be stored in an env file exactly as given, for \
                                 example because it spans lines. The secret was left unchanged";
const DUPLICATE_VARIABLE: &str =
    "that env file sets this variable more than once, so it was left unchanged. Fix it in Lockbox";
const FAILED: &str = "Lockbox could not do that";

pub fn request(payload: &Value) -> Result<Value, CliError> {
    let mut stream = UnixStream::connect(socket_path_in(&home_dir()?))
        .map_err(|_| CliError::Unavailable(NOT_RUNNING.into()))?;
    if !peer_is_current_user(&stream) {
        return Err(FOREIGN_SOCKET.into());
    }
    let sent = stream.write_all(format!("{}\n", on_the_wire(payload)).as_bytes());
    let mut raw = String::new();
    let received = stream.read_to_string(&mut raw);
    if raw.is_empty() {
        sent.and(received).map_err(|error| error.to_string())?;
    }
    parse_response(&raw)
}

fn on_the_wire(payload: &Value) -> Value {
    let mut wire = payload.clone();
    let name = payload["cmd"].as_str().unwrap_or_default();
    wire["cmd"] = Value::String(format!("{name}{}", command::PROTOCOL_SUFFIX));
    wire
}

pub fn home_dir() -> Result<PathBuf, CliError> {
    let entry = unsafe { libc::getpwuid(libc::getuid()) };
    if entry.is_null() {
        return Err(NO_HOME.into());
    }
    let dir = unsafe { CStr::from_ptr((*entry).pw_dir) };
    Ok(PathBuf::from(OsStr::from_bytes(dir.to_bytes())))
}

fn socket_path_in(home: &Path) -> PathBuf {
    home.join("Library/Application Support/Lockbox/cli.sock")
}

#[cfg(target_os = "macos")]
fn peer_is_current_user(stream: &UnixStream) -> bool {
    use std::os::fd::AsRawFd;
    let (mut user, mut group) = (0, 0);
    unsafe {
        libc::getpeereid(stream.as_raw_fd(), &mut user, &mut group) == 0 && user == libc::getuid()
    }
}

#[cfg(not(target_os = "macos"))]
fn peer_is_current_user(_stream: &UnixStream) -> bool {
    true
}

fn parse_response(raw: &str) -> Result<Value, CliError> {
    let response: Value = serde_json::from_str(raw.trim()).map_err(|_| MALFORMED)?;
    if response["ok"].as_bool() == Some(true) {
        return Ok(response);
    }
    let message = match response["error"].as_str().ok_or(MALFORMED)? {
        "disabled" => return Err(CliError::Unavailable(ACCESS_OFF.into())),
        "locked" => return Err(CliError::Unavailable(LOCKED.into())),
        "unlock-timed-out" => return Err(CliError::Unavailable(UNLOCK_TIMED_OUT.into())),
        "denied" => DENIED.into(),
        "project-denied" => PROJECT_DENIED.into(),
        "approval-pending" => APPROVAL_PENDING.into(),
        "changes-disabled" => CHANGES_OFF.into(),
        "too-large" => TOO_LARGE.into(),
        "bad-request" if response["protocol"].is_null() => APP_TOO_OLD.into(),
        "duplicate-variable" => DUPLICATE_VARIABLE.into(),
        "unsupported-value" => UNSUPPORTED_VALUE.into(),
        "update-the-lockbox-tool-to-set-env-file-variables" => TOOL_TOO_OLD.into(),
        "busy" => BUSY.into(),
        "not-found" => NOT_FOUND.into(),
        "empty" => EMPTY.into(),
        "no-field" => NO_FIELD.into(),
        "ambiguous-field" => AMBIGUOUS_FIELD.into(),
        "no-totp" => NO_TOTP.into(),
        "changed" => CHANGED.into(),
        "unreadable-env-file" => UNREADABLE_ENV_FILE.into(),
        "invalid-variable" => INVALID_VARIABLE.into(),
        "unknown-type" => unknown("type", &response["allowed"]).ok_or(MALFORMED)?,
        "unknown-environment" => unknown("environment", &response["allowed"]).ok_or(MALFORMED)?,
        "ambiguous" => ambiguous(&response["candidates"]).ok_or(MALFORMED)?,
        "unresolved" => unresolved(&response).ok_or(MALFORMED)?,
        "failed" => response["reason"]
            .as_str()
            .map_or_else(|| FAILED.into(), printable),
        code => printable(code),
    };
    Err(CliError::Message(message))
}

fn unknown(kind: &str, allowed: &Value) -> Option<String> {
    let allowed = allowed
        .as_array()?
        .iter()
        .map(Value::as_str)
        .collect::<Option<Vec<_>>>()?;
    Some(format!(
        "unknown {kind}. Use one of: {}",
        printable(&allowed.join(", "))
    ))
}

fn ambiguous(candidates: &Value) -> Option<String> {
    let candidates = candidates
        .as_array()?
        .iter()
        .map(|candidate| {
            Some((
                candidate["title"].as_str()?,
                candidate["environment"].as_str()?,
                candidate["space"].as_str()?,
            ))
        })
        .collect::<Option<Vec<_>>>()?;
    let (_, first_environment, first_space) = candidates.first()?;
    let listed: Vec<String> = candidates
        .iter()
        .map(|(title, environment, space)| printable(&format!("{title} ({environment}, {space})")))
        .collect();
    let hint = pick_hint(
        candidates
            .iter()
            .any(|(_, environment, _)| environment != first_environment),
        candidates.iter().any(|(_, _, space)| space != first_space),
    );
    Some(format!(
        "several secrets match: {}{hint}",
        listed.join(", ")
    ))
}

fn pick_hint(by_environment: bool, by_space: bool) -> &'static str {
    match (by_environment, by_space) {
        (true, true) => ". Add --env or --space to pick one",
        (true, false) => ". Add --env to pick one",
        (false, true) => ". Add --space to pick one",
        (false, false) => "",
    }
}

fn unresolved(response: &Value) -> Option<String> {
    let environment = response["environment"].as_str();
    let space = response["space"].as_str();
    let hint = pick_hint(environment.is_none(), space.is_none());
    let scope: String = [
        environment.map(|environment| match environment {
            "none" => " without an environment".to_string(),
            environment => format!(" in {environment}"),
        }),
        space.map(|space| format!(" in space {space}")),
    ]
    .into_iter()
    .flatten()
    .collect();
    let lines = response["references"]
        .as_array()?
        .iter()
        .map(|reference| {
            let name = reference["name"].as_str()?;
            let title = reference["title"].as_str()?;
            let reason = match reference["reason"].as_str()? {
                "not-found" => format!("no secret is titled {title}{scope}"),
                "ambiguous" => format!("several secrets are titled {title}{hint}"),
                "no-field" => format!(
                    "{title} has no field named {}",
                    reference["field"].as_str()?
                ),
                "ambiguous-field" => format!(
                    "{title} has several fields named {} in different case. Write the name \
                     exactly as in the secret",
                    reference["field"].as_str()?
                ),
                _ => return None,
            };
            Some(format!("\n  {}", printable(&format!("{name}: {reason}"))))
        })
        .collect::<Option<String>>()?;
    Some(format!(
        "these lines in the .lockbox file cannot be resolved:{lines}"
    ))
}

#[cfg(test)]
mod tests {
    use super::{home_dir, on_the_wire, parse_response, socket_path_in};
    use crate::CliError;
    use serde_json::json;
    use std::path::Path;

    fn message(raw: &str) -> String {
        match parse_response(raw) {
            Err(CliError::Message(message)) => message,
            _ => panic!("expected an error message for {raw}"),
        }
    }

    fn unavailable(code: &str) -> String {
        match parse_response(&format!(r#"{{"ok":false,"error":"{code}"}}"#)) {
            Err(CliError::Unavailable(message)) => message,
            _ => panic!("expected {code} to be reported as unavailable"),
        }
    }

    #[test]
    fn socket_lives_in_application_support() {
        assert_eq!(
            socket_path_in(Path::new("/Users/someone")),
            Path::new("/Users/someone/Library/Application Support/Lockbox/cli.sock")
        );
    }

    #[test]
    fn home_comes_from_the_user_database() {
        assert!(home_dir().is_ok_and(|home| home.is_absolute()));
    }

    #[test]
    fn ok_response_is_returned() {
        let response = parse_response("{\"ok\":true,\"value\":\"abc\"}\n").unwrap_or_default();
        assert_eq!(response["value"], "abc");
    }

    #[test]
    fn every_command_goes_out_under_a_name_older_apps_refuse() {
        assert_eq!(
            on_the_wire(&json!({"cmd": "get", "query": "stripe"})),
            json!({"cmd": "get-v2", "query": "stripe"})
        );
        assert_eq!(
            on_the_wire(&json!({"cmd": "trash", "query": "x", "space": "Work"})),
            json!({"cmd": "trash-v2", "query": "x", "space": "Work"})
        );
        assert_eq!(
            on_the_wire(&json!({"cmd": "list", "reason": "deploy"})),
            json!({"cmd": "list-v2", "reason": "deploy"})
        );

        assert!(message(r#"{"ok":false,"error":"bad-request"}"#).contains("Update the Lockbox app"));
        assert_eq!(
            message(r#"{"ok":false,"error":"bad-request","protocol":2}"#),
            "bad-request"
        );
    }

    #[test]
    fn access_off_locked_and_timed_out_are_unavailable_with_their_own_message() {
        assert!(unavailable("disabled").starts_with("command-line access is off"));
        assert_eq!(
            unavailable("locked"),
            "Lockbox is locked. Unlock it to continue."
        );
        assert!(unavailable("unlock-timed-out").contains("within 60 seconds"));
    }

    #[test]
    fn unresolved_project_lines_are_listed_with_their_reason() {
        assert_eq!(
            message(
                r#"{"ok":false,"error":"unresolved","references":[
                    {"name":"STRIPE_SECRET_KEY","reason":"ambiguous","title":"Stripe","field":"key"},
                    {"name":"DATABASE_URL","reason":"no-field","title":"Postgres","field":"url"},
                    {"name":"REDIS_URL","reason":"not-found","title":"Redis","field":"url"},
                    {"name":"API_KEY","reason":"ambiguous-field","title":"App","field":"api_KEY"}]}"#
            ),
            "these lines in the .lockbox file cannot be resolved:\n  \
             STRIPE_SECRET_KEY: several secrets are titled Stripe. Add --env or --space to pick one\n  \
             DATABASE_URL: Postgres has no field named url\n  \
             REDIS_URL: no secret is titled Redis\n  \
             API_KEY: App has several fields named api_KEY in different case. Write the name \
             exactly as in the secret"
        );
    }

    #[test]
    fn unresolved_project_lines_name_the_environment_that_was_asked_for() {
        assert_eq!(
            message(
                r#"{"ok":false,"error":"unresolved","environment":"staging","references":[
                    {"name":"A","reason":"not-found","title":"Stripe","field":"key"},
                    {"name":"B","reason":"ambiguous","title":"Postgres","field":"url"}]}"#
            ),
            "these lines in the .lockbox file cannot be resolved:\n  \
             A: no secret is titled Stripe in staging\n  \
             B: several secrets are titled Postgres. Add --space to pick one"
        );
    }

    #[test]
    fn unresolved_project_lines_say_when_only_secrets_without_an_environment_were_searched() {
        assert_eq!(
            message(
                r#"{"ok":false,"error":"unresolved","environment":"none","references":[
                    {"name":"A","reason":"not-found","title":"Gmail","field":"password"}]}"#
            ),
            "these lines in the .lockbox file cannot be resolved:\n  \
             A: no secret is titled Gmail without an environment"
        );
    }

    #[test]
    fn unresolved_project_lines_name_the_space_that_was_asked_for() {
        assert_eq!(
            message(
                r#"{"ok":false,"error":"unresolved","space":"Work","references":[
                    {"name":"A","reason":"not-found","title":"Stripe","field":"key"},
                    {"name":"B","reason":"ambiguous","title":"Postgres","field":"url"}]}"#
            ),
            "these lines in the .lockbox file cannot be resolved:\n  \
             A: no secret is titled Stripe in space Work\n  \
             B: several secrets are titled Postgres. Add --env to pick one"
        );
    }

    #[test]
    fn known_error_codes_get_readable_messages() {
        for (code, expected) in [
            ("not-found", "no secret matches that name"),
            ("changes-disabled", "Allow command-line changes"),
            ("denied", "access was denied"),
            ("project-denied", ".lockbox file was not allowed"),
            ("approval-pending", "waiting"),
            ("too-large", "1 MiB"),
            ("busy", "too many requests"),
            ("empty", "that secret is empty"),
            ("no-field", "that secret has no field with that name"),
            ("ambiguous-field", "several fields with that name"),
            ("no-totp", "that secret has no one-time code"),
            ("changed", "Run the command again"),
            ("unreadable-env-file", "it was left unchanged"),
            ("invalid-variable", "not a variable name"),
            ("duplicate-variable", "more than once"),
            ("unsupported-value", "exactly as given"),
            (
                "update-the-lockbox-tool-to-set-env-file-variables",
                "Update it to set env-file variables",
            ),
            ("failed", "Lockbox could not do that"),
        ] {
            let text = message(&format!(r#"{{"ok":false,"error":"{code}"}}"#));
            assert!(text.contains(expected), "{code}: {text}");
        }
    }

    #[test]
    fn unknown_types_and_environments_list_what_is_allowed() {
        assert_eq!(
            message(r#"{"ok":false,"error":"unknown-type","allowed":["api-key","token"]}"#),
            "unknown type. Use one of: api-key, token"
        );
        assert_eq!(
            message(r#"{"ok":false,"error":"unknown-environment","allowed":["dev","prod"]}"#),
            "unknown environment. Use one of: dev, prod"
        );
    }

    #[test]
    fn ambiguous_names_list_each_match_with_its_environment() {
        assert_eq!(
            message(
                r#"{"ok":false,"error":"ambiguous","candidates":[
                    {"title":"Stripe","environment":"dev","space":"Work"},
                    {"title":"Stripe","environment":"prod","space":"Work"}]}"#
            ),
            "several secrets match: Stripe (dev, Work), Stripe (prod, Work). Add --env to pick one"
        );
        assert_eq!(
            message(
                r#"{"ok":false,"error":"ambiguous","candidates":[
                    {"title":"Stripe","environment":"prod","space":"Work"},
                    {"title":"Stripe","environment":"prod","space":"Personal"}]}"#
            ),
            "several secrets match: Stripe (prod, Work), Stripe (prod, Personal). \
             Add --space to pick one"
        );
        assert_eq!(
            message(
                r#"{"ok":false,"error":"ambiguous","candidates":[
                    {"title":"Stripe","environment":"dev","space":"Work"},
                    {"title":"Stripe","environment":"prod","space":"Personal"}]}"#
            ),
            "several secrets match: Stripe (dev, Work), Stripe (prod, Personal). \
             Add --env or --space to pick one"
        );
        assert_eq!(
            message(
                r#"{"ok":false,"error":"ambiguous","candidates":[
                    {"title":"prod-db","environment":"prod","space":"Work"},
                    {"title":"prod-api","environment":"prod","space":"Work"}]}"#
            ),
            "several secrets match: prod-db (prod, Work), prod-api (prod, Work)"
        );
    }

    #[test]
    fn a_vault_error_shows_its_reason_and_other_codes_show_themselves() {
        assert_eq!(
            message(r#"{"ok":false,"error":"failed","reason":"secret title cannot be empty"}"#),
            "secret title cannot be empty"
        );
        assert_eq!(
            message(r#"{"ok":false,"error":"no-such-code","protocol":2}"#),
            "no-such-code"
        );
    }

    #[test]
    fn titles_from_the_vault_cannot_send_escape_sequences_to_the_terminal() {
        assert_eq!(
            message(
                r#"{"ok":false,"error":"ambiguous","candidates":[
                    {"title":"a\u001b[2J","environment":"dev","space":"Work"},
                    {"title":"b\nlockbox: done","environment":"dev","space":"W\u001b[0m"}]}"#
            ),
            "several secrets match: a\\u{1b}[2J (dev, Work), b\\nlockbox: done (dev, W\\u{1b}[0m). \
             Add --space to pick one"
        );
        assert_eq!(
            message(
                r#"{"ok":false,"error":"unresolved","references":[
                    {"name":"A","reason":"no-field","title":"T\u001b[0m","field":"f\rg"}]}"#
            ),
            "these lines in the .lockbox file cannot be resolved:\n  \
             A: T\\u{1b}[0m has no field named f\\rg"
        );
    }

    #[test]
    fn garbage_is_a_malformed_response() {
        for raw in [
            "",
            "not json",
            "{}",
            r#"{"ok":false}"#,
            r#"{"ok":false,"error":"ambiguous","candidates":["a","b"]}"#,
            r#"{"ok":false,"error":"ambiguous","candidates":[{"title":"a","environment":"dev"}]}"#,
            r#"{"ok":false,"error":"unresolved","references":[{"name":"A"}]}"#,
            r#"{"ok":false,"error":"unresolved","references":[
                {"name":"A","reason":"other","title":"T","field":"f"}]}"#,
            r#"{"ok":false,"error":"unknown-type"}"#,
        ] {
            assert_eq!(message(raw), "malformed response from Lockbox", "{raw:?}");
        }
    }
}
