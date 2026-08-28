use serde_json::{json, Value};
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::process::{Command, ExitCode};

const USAGE: &str = "\
Usage:
  lockbox list                          List secrets
  lockbox get <name> [--field <name>]   Print a secret value (pipe it, or pass --reveal)
  lockbox totp <name>                   Print the current one-time code
  lockbox run <name> -- <cmd> [args]    Run a command with the secret's fields as env vars
  lockbox create <name> [--type <t>] [--folder <f>] [--env <e>]
                                        Create a secret; values are read from stdin
                                        (env-file type parses KEY=VALUE lines)
  lockbox set <name> <field>            Set one field; the value is read from stdin
  lockbox rm <name>                     Move a secret to the trash

Types: api-key, token, ssh-key, env-file, secure-item. Environments: dev, staging, prod.
Secret values never pass through arguments, only stdin.
The Lockbox app must be running with command-line access enabled in Settings.";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let result = match args.first().map(String::as_str) {
        Some("list") => list(),
        Some("get") => get(&args[1..]),
        Some("totp") => totp(&args[1..]),
        Some("run") => run(&args[1..]),
        Some("create") => create(&args[1..]),
        Some("set") => set(&args[1..]),
        Some("rm") => remove(&args[1..]),
        _ => {
            eprintln!("{USAGE}");
            return ExitCode::from(2);
        }
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("lockbox: {message}");
            ExitCode::FAILURE
        }
    }
}

fn list() -> Result<(), String> {
    let response = request(json!({"cmd": "list"}))?;
    let secrets = response["secrets"].as_array().ok_or("malformed response")?;
    for secret in secrets {
        println!(
            "{}\t{}\t{}",
            secret["title"].as_str().unwrap_or(""),
            secret["type"].as_str().unwrap_or(""),
            secret["folder"].as_str().unwrap_or("")
        );
    }
    Ok(())
}

fn get(args: &[String]) -> Result<(), String> {
    let mut name = None;
    let mut field = None;
    let mut reveal = false;
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        match arg.as_str() {
            "--field" => field = Some(iter.next().ok_or("--field needs a value")?.clone()),
            "--reveal" => reveal = true,
            other if name.is_none() => name = Some(other.to_string()),
            other => return Err(format!("unexpected argument: {other}")),
        }
    }
    let name = name.ok_or(USAGE)?;
    if !reveal && unsafe { libc::isatty(1) } == 1 {
        return Err(
            "refusing to print a secret to the terminal. Pipe the output or pass --reveal".into(),
        );
    }
    let mut payload = json!({"cmd": "get", "query": name});
    if let Some(field) = field {
        payload["field"] = Value::String(field);
    }
    let response = request(payload)?;
    println!(
        "{}",
        response["value"].as_str().ok_or("malformed response")?
    );
    Ok(())
}

fn totp(args: &[String]) -> Result<(), String> {
    let name = args.first().ok_or(USAGE)?;
    let response = request(json!({"cmd": "totp", "query": name}))?;
    println!(
        "{}",
        response["value"].as_str().ok_or("malformed response")?
    );
    Ok(())
}

fn run(args: &[String]) -> Result<(), String> {
    let separator = args
        .iter()
        .position(|arg| arg == "--")
        .ok_or("run needs a command after --")?;
    let positional = &args[..separator];
    if positional.len() > 1 {
        return Err(format!("unexpected argument: {}", positional[1]));
    }
    let name = positional
        .first()
        .ok_or("run needs a secret name before --")?;
    let command = args
        .get(separator + 1)
        .ok_or("run needs a command after --")?;
    let rest = &args[separator + 2..];

    let response = request(json!({"cmd": "fields", "query": name}))?;
    let fields = response["fields"].as_array().ok_or("malformed response")?;

    let mut child = Command::new(command);
    child.args(rest);
    for field in fields {
        let key = field["name"].as_str().unwrap_or("");
        let value = field["value"].as_str().unwrap_or("");
        if !key.is_empty() {
            child.env(key, value);
        }
    }
    Err(format!("failed to run {command}: {}", child.exec()))
}

fn create(args: &[String]) -> Result<(), String> {
    let mut name = None;
    let mut kind = "secure-item".to_string();
    let mut folder = None;
    let mut environment = "dev".to_string();
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        match arg.as_str() {
            "--type" => kind = iter.next().ok_or("--type needs a value")?.clone(),
            "--folder" => folder = Some(iter.next().ok_or("--folder needs a value")?.clone()),
            "--env" => environment = iter.next().ok_or("--env needs a value")?.clone(),
            other if name.is_none() => name = Some(other.to_string()),
            other => return Err(format!("unexpected argument: {other}")),
        }
    }
    let name = name.ok_or(USAGE)?;

    let fields = if unsafe { libc::isatty(0) } == 1 {
        Vec::new()
    } else {
        let mut input = String::new();
        std::io::stdin()
            .read_to_string(&mut input)
            .map_err(|error| error.to_string())?;
        if kind == "env-file" {
            parse_env(&input)
        } else {
            let value = input.trim_end_matches('\n');
            if value.is_empty() {
                Vec::new()
            } else {
                vec![(default_field_name(&kind).to_string(), value.to_string())]
            }
        }
    };

    let mut payload = json!({
        "cmd": "create",
        "title": name,
        "type": kind,
        "environment": environment,
        "fields": fields
            .iter()
            .map(|(key, value)| json!({"name": key, "value": value}))
            .collect::<Vec<_>>(),
    });
    if let Some(folder) = folder {
        payload["folder"] = Value::String(folder);
    }
    let response = request(payload)?;
    eprintln!("created {}", response["value"].as_str().unwrap_or(&name));
    Ok(())
}

fn set(args: &[String]) -> Result<(), String> {
    let [name, field] = args else {
        return Err(USAGE.into());
    };
    if unsafe { libc::isatty(0) } == 1 {
        return Err(
            "pipe the value on stdin, for example: pbpaste | lockbox set name field".into(),
        );
    }
    let mut value = String::new();
    std::io::stdin()
        .read_to_string(&mut value)
        .map_err(|error| error.to_string())?;
    let value = value.trim_end_matches('\n');
    let response = request(json!({
        "cmd": "set", "query": name, "field": field, "value": value,
    }))?;
    eprintln!("updated {}", response["value"].as_str().unwrap_or(name));
    Ok(())
}

fn remove(args: &[String]) -> Result<(), String> {
    let name = args.first().ok_or(USAGE)?;
    if args.len() > 1 {
        return Err(format!("unexpected argument: {}", args[1]));
    }
    let response = request(json!({"cmd": "trash", "query": name}))?;
    eprintln!(
        "moved {} to the trash",
        response["value"].as_str().unwrap_or(name)
    );
    Ok(())
}

fn default_field_name(kind: &str) -> &'static str {
    match kind {
        "api-key" | "ssh-key" => "key",
        "token" => "token",
        _ => "secret",
    }
}

fn parse_env(input: &str) -> Vec<(String, String)> {
    input
        .lines()
        .filter_map(|line| {
            let line = line.trim().strip_prefix("export ").unwrap_or(line.trim());
            if line.is_empty() || line.starts_with('#') {
                return None;
            }
            let (key, value) = line.split_once('=')?;
            let key = key.trim();
            if key.is_empty() {
                return None;
            }
            let value = value.trim();
            let value = value
                .strip_prefix('"')
                .and_then(|rest| rest.strip_suffix('"'))
                .or_else(|| {
                    value
                        .strip_prefix('\'')
                        .and_then(|rest| rest.strip_suffix('\''))
                })
                .unwrap_or(value);
            Some((key.to_string(), value.to_string()))
        })
        .collect()
}

fn socket_path() -> Result<String, String> {
    let home = std::env::var("HOME").map_err(|_| "HOME is not set")?;
    Ok(format!(
        "{home}/Library/Application Support/Lockbox/cli.sock"
    ))
}

fn request(payload: Value) -> Result<Value, String> {
    let path = socket_path()?;
    let mut stream = UnixStream::connect(&path).map_err(|_| {
        "the Lockbox app is not running, or command-line access is disabled in Settings"
    })?;
    let mut line = payload.to_string();
    line.push('\n');
    stream
        .write_all(line.as_bytes())
        .map_err(|error| error.to_string())?;
    let mut raw = String::new();
    stream
        .read_to_string(&mut raw)
        .map_err(|error| error.to_string())?;
    let response: Value =
        serde_json::from_str(raw.trim()).map_err(|_| "malformed response from the app")?;
    if response["ok"].as_bool() == Some(true) {
        return Ok(response);
    }
    match response["error"].as_str() {
        Some("locked") => Err("the vault is locked. Unlock Lockbox first".into()),
        Some("not-found") => Err("no secret matches that name".into()),
        Some("ambiguous") => {
            let candidates = response["candidates"]
                .as_array()
                .map(|list| {
                    list.iter()
                        .filter_map(Value::as_str)
                        .collect::<Vec<_>>()
                        .join(", ")
                })
                .unwrap_or_default();
            Err(format!("several secrets match: {candidates}"))
        }
        Some(other) => Err(other.to_string()),
        None => Err("malformed response from the app".into()),
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn parses_env_lines() {
        let parsed =
            super::parse_env("# comment\nexport A=1\nB = \"two\"\n\nC='three'\nbroken\n=nokey\n");
        assert_eq!(
            parsed,
            vec![
                ("A".to_string(), "1".to_string()),
                ("B".to_string(), "two".to_string()),
                ("C".to_string(), "three".to_string()),
            ]
        );
    }

    #[test]
    fn socket_path_uses_home() {
        std::env::set_var("HOME", "/tmp/testhome");
        assert_eq!(
            super::socket_path().unwrap(),
            "/tmp/testhome/Library/Application Support/Lockbox/cli.sock"
        );
    }
}
