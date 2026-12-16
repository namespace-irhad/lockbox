use crate::client::{self, command, request, MALFORMED};
use crate::flags::{self, Spec};
use crate::masking::{self, Masks};
use crate::project_file::{self, Reference};
use crate::terminal::{note, printable};
use crate::{env_names, CliError};
use serde_json::{json, Value};
use std::collections::HashSet;
use std::io::IsTerminal;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::Command;

const MASK_VARIABLE: &str = "LOCKBOX_MASK";
const MASK_ALWAYS: &str = "always";

const RUN: Spec = Spec {
    values: &["--env", "--space", "--reason"],
    switches: &["--mask", "--no-mask"],
    positionals: 0..=1,
};

#[derive(Debug, PartialEq)]
enum Masking {
    WhenCaptured,
    Always,
    Never,
}

#[derive(Debug, PartialEq)]
struct RunArgs<'a> {
    name: Option<&'a str>,
    environment: Option<&'a str>,
    space: Option<&'a str>,
    reason: Option<&'a str>,
    masking: Masking,
    program: &'a str,
    arguments: &'a [String],
}

struct Project {
    file: PathBuf,
    references: Vec<Reference>,
}

pub fn run(args: &[String]) -> Result<(), CliError> {
    let forced = std::env::var(MASK_VARIABLE).is_ok_and(|value| value == MASK_ALWAYS);
    let run = parse_run(args, forced)?;
    let mut payload = request_payload(&run);
    if run.name.is_none() {
        let directory = std::env::current_dir().map_err(|error| error.to_string())?;
        let project = project_references(&directory, &client::home_dir()?)?;
        payload["project"] = json!(project.file.to_string_lossy());
        payload["references"] = wire(&project.references);
        note(project_notice(&project));
    }
    let response = request(&payload)?;
    let variables = exportable_variables(&response)?;

    let mut child = Command::new(run.program);
    child.args(run.arguments).envs(variables.iter().copied());
    let output_is_captured = !std::io::stdout().is_terminal() || !std::io::stderr().is_terminal();
    let masks_output = match run.masking {
        Masking::Always => true,
        Masking::Never => false,
        Masking::WhenCaptured => output_is_captured,
    };
    let error = if masks_output {
        match masking::run(child, &Masks::new(&variables)) {
            Ok(code) => std::process::exit(code),
            Err(error) => error,
        }
    } else {
        child.exec()
    };
    Err(format!("failed to run {}: {error}", run.program).into())
}

fn request_payload(run: &RunArgs<'_>) -> Value {
    let mut payload = json!({"cmd": command::RUN, "program": run.program});
    for (key, value) in [
        ("query", run.name),
        ("environment", run.environment),
        ("space", run.space),
        ("reason", run.reason),
    ] {
        if let Some(value) = value {
            payload[key] = json!(value);
        }
    }
    payload
}

fn parse_run(args: &[String], forced: bool) -> Result<RunArgs<'_>, CliError> {
    let missing_command = || CliError::Arguments("run needs a command after --".into());
    let separator = args
        .iter()
        .position(|arg| arg == "--")
        .ok_or_else(missing_command)?;
    let [program, arguments @ ..] = &args[separator + 1..] else {
        return Err(missing_command());
    };
    let parsed = flags::parse(&args[..separator], &RUN)?;
    crate::check_reason(parsed.value("--reason"))?;
    let masking = match (parsed.has("--mask"), parsed.has("--no-mask")) {
        (true, true) => {
            return Err(CliError::Arguments(
                "--mask and --no-mask cannot be used together".into(),
            ))
        }
        (false, true) if forced => {
            return Err(CliError::Arguments(format!(
                "--no-mask cannot be used while {MASK_VARIABLE}={MASK_ALWAYS} is set"
            )))
        }
        (false, true) => Masking::Never,
        (true, false) => Masking::Always,
        (false, false) if forced => Masking::Always,
        (false, false) => Masking::WhenCaptured,
    };
    Ok(RunArgs {
        name: parsed.positionals.first().copied(),
        environment: parsed.value("--env"),
        space: parsed.value("--space"),
        reason: parsed.value("--reason"),
        masking,
        program,
        arguments,
    })
}

fn project_references(directory: &Path, home: &Path) -> Result<Project, String> {
    let search = project_file::find(directory, home);
    for skipped in &search.untrusted {
        note(format!(
            "lockbox: skipping {}: it is a symbolic link, cannot be read, \
             belongs to another user, or others can write to it",
            shown(skipped)
        ));
    }
    let (file, contents) = search.file.ok_or(
        "run needs a secret name, or a .lockbox file in this directory or one of its parents",
    )?;
    let text = std::io::read_to_string(contents)
        .map_err(|error| format!("cannot read {}: {error}", shown(&file)))?;
    let references = project_file::parse(&text).map_err(|problems| {
        format!(
            "{} has lines that cannot be read:\n  {}",
            shown(&file),
            problems.join("\n  ")
        )
    })?;
    if references.is_empty() {
        return Err(format!("{} does not name any secrets", shown(&file)));
    }
    Ok(Project { file, references })
}

fn wire(references: &[Reference]) -> Value {
    references
        .iter()
        .map(|reference| {
            json!({
                "name": reference.variable,
                "title": reference.title,
                "field": reference.field,
            })
        })
        .collect()
}

fn shown(path: &Path) -> String {
    printable(&path.display().to_string())
}

fn project_notice(project: &Project) -> String {
    let names: Vec<&str> = project
        .references
        .iter()
        .map(|reference| reference.variable.as_str())
        .collect();
    format!(
        "lockbox: using {} to set {}",
        shown(&project.file),
        names.join(", ")
    )
}

fn exportable_variables(response: &Value) -> Result<Vec<(&str, &str)>, String> {
    let variables = response["variables"].as_array().ok_or(MALFORMED)?;
    let variables = variables
        .iter()
        .map(|variable| Some((variable["name"].as_str()?, variable["value"].as_str()?)))
        .collect::<Option<Vec<(&str, &str)>>>()
        .ok_or(MALFORMED)?;
    let refused: Vec<&str> = variables
        .iter()
        .map(|(name, _)| *name)
        .filter(|name| !env_names::is_exportable(name))
        .collect();
    if !refused.is_empty() {
        return Err(format!(
            "refusing to run: these fields cannot be exported as environment variables: {}",
            printable(&refused.join(", "))
        ));
    }
    let mut seen = HashSet::new();
    let mut reported = HashSet::new();
    let mut repeated: Vec<&str> = Vec::new();
    for (name, _) in &variables {
        if !seen.insert(*name) && reported.insert(*name) {
            repeated.push(name);
        }
    }
    if !repeated.is_empty() {
        return Err(format!(
            "refusing to run: more than one field becomes {}. Rename the fields so each \
             environment variable is set once",
            printable(&repeated.join(", "))
        ));
    }
    Ok(variables)
}

#[cfg(test)]
mod tests {
    use super::{
        exportable_variables, parse_run, project_notice, project_references, request_payload, wire,
        Masking, Project, RunArgs,
    };
    use crate::client::MALFORMED;
    use crate::flags::{EXTRA_ARGUMENT, UNKNOWN_OPTION};
    use crate::project_file::{self, FILE_NAME};
    use crate::test_support::words;
    use crate::CliError;
    use serde_json::json;
    use std::fs;
    use std::os::unix::fs::PermissionsExt;
    use std::path::Path;

    fn run_error(input: &str, forced: bool) -> String {
        match parse_run(&words(input), forced) {
            Err(CliError::Arguments(message)) => message,
            _ => panic!("expected an argument error for {input}"),
        }
    }

    fn masking(input: &str, forced: bool) -> Masking {
        parse_run(&words(input), forced).unwrap().masking
    }

    fn write_project_file(path: &Path, text: &str) {
        fs::write(path, text).unwrap();
        fs::set_permissions(path, fs::Permissions::from_mode(0o644)).unwrap();
    }

    #[test]
    fn run_without_a_command_is_rejected() {
        for input in ["", "name", "name --", "--"] {
            assert_eq!(run_error(input, false), "run needs a command after --");
        }
    }

    #[test]
    fn run_rejects_extra_positional_unknown_flags_and_a_flag_without_its_value() {
        assert_eq!(run_error("a b -- echo", false), EXTRA_ARGUMENT);
        assert_eq!(run_error("a --env -- echo", false), "--env needs a value");
        assert_eq!(run_error("--bogus -- echo", false), UNKNOWN_OPTION);
    }

    #[test]
    fn run_splits_name_command_and_args() {
        let args = words("a --space Work --reason deploy -- echo hi");
        assert_eq!(
            parse_run(&args, false).unwrap(),
            RunArgs {
                name: Some("a"),
                environment: None,
                space: Some("Work"),
                reason: Some("deploy"),
                masking: Masking::WhenCaptured,
                program: "echo",
                arguments: &words("hi"),
            }
        );
    }

    #[test]
    fn run_without_a_name_uses_the_project_file() {
        let args = words("--env prod -- npm start");
        assert_eq!(
            parse_run(&args, false).unwrap(),
            RunArgs {
                name: None,
                environment: Some("prod"),
                space: None,
                reason: None,
                masking: Masking::WhenCaptured,
                program: "npm",
                arguments: &words("start"),
            }
        );
    }

    #[test]
    fn run_reads_its_flags_only_before_the_separator() {
        let args = words("a --no-mask --env prod -- deploy --env staging --mask --bogus");
        assert_eq!(
            parse_run(&args, false).unwrap(),
            RunArgs {
                name: Some("a"),
                environment: Some("prod"),
                space: None,
                reason: None,
                masking: Masking::Never,
                program: "deploy",
                arguments: &words("--env staging --mask --bogus"),
            }
        );
    }

    #[test]
    fn run_tells_the_app_the_program_and_the_reason_but_not_the_arguments() {
        let args = words("stripe --env prod --reason deploy -- npm start --token x");
        assert_eq!(
            request_payload(&parse_run(&args, false).unwrap()),
            json!({
                "cmd": "run",
                "program": "npm",
                "query": "stripe",
                "environment": "prod",
                "reason": "deploy",
            })
        );
        assert_eq!(
            request_payload(&parse_run(&words("-- make"), false).unwrap()),
            json!({"cmd": "run", "program": "make"})
        );
        let long = format!("--reason {} -- echo", "r".repeat(201));
        assert_eq!(
            run_error(&long, false),
            "--reason is too long, the limit is 200 characters"
        );
    }

    #[test]
    fn masking_can_be_forced_by_a_flag_or_by_the_environment() {
        assert_eq!(masking("a -- echo", false), Masking::WhenCaptured);
        assert_eq!(masking("a --mask -- echo", false), Masking::Always);
        assert_eq!(masking("a --no-mask -- echo", false), Masking::Never);
        assert_eq!(masking("a -- echo", true), Masking::Always);
        assert_eq!(masking("a --mask -- echo", true), Masking::Always);
    }

    #[test]
    fn masking_cannot_be_turned_off_once_it_is_forced() {
        assert_eq!(
            run_error("a --no-mask -- echo", true),
            "--no-mask cannot be used while LOCKBOX_MASK=always is set"
        );
        assert_eq!(
            run_error("a --mask --no-mask -- echo", false),
            "--mask and --no-mask cannot be used together"
        );
    }

    #[test]
    fn project_file_becomes_one_reference_per_line() {
        let home = tempfile::tempdir().unwrap();
        let project = home.path().join("app");
        fs::create_dir_all(project.join("src")).unwrap();
        write_project_file(
            &project.join(FILE_NAME),
            "# local\nSTRIPE_SECRET_KEY = Stripe/secret_key\nDATABASE_URL = Postgres/url\n",
        );
        let found = project_references(&project.join("src"), home.path()).unwrap();
        assert_eq!(found.file, project.join(FILE_NAME));
        assert_eq!(
            project_notice(&found),
            format!(
                "lockbox: using {} to set STRIPE_SECRET_KEY, DATABASE_URL",
                found.file.display()
            )
        );
        assert_eq!(
            wire(&found.references),
            json!([
                {"name": "STRIPE_SECRET_KEY", "title": "Stripe", "field": "secret_key"},
                {"name": "DATABASE_URL", "title": "Postgres", "field": "url"},
            ])
        );
    }

    #[test]
    fn missing_empty_and_broken_project_files_are_explained() {
        let home = tempfile::tempdir().unwrap();
        let file = home.path().join(FILE_NAME);
        let problem = || project_references(home.path(), home.path()).err().unwrap();
        assert_eq!(
            problem(),
            "run needs a secret name, or a .lockbox file in this directory or one of its parents"
        );

        write_project_file(&file, "# nothing yet\n");
        assert_eq!(
            problem(),
            format!("{} does not name any secrets", file.display())
        );

        write_project_file(&file, "A = Stripe/key\nbroken\nPATH = Shell/path\n");
        assert_eq!(
            problem(),
            format!(
                "{} has lines that cannot be read:\n  \
                 line 2: expected NAME = Title/field\n  \
                 line 3: PATH cannot be used as an environment variable name",
                file.display()
            )
        );
    }

    #[test]
    fn a_project_file_others_can_write_is_not_used() {
        let home = tempfile::tempdir().unwrap();
        let file = home.path().join(FILE_NAME);
        fs::write(&file, "A = Stripe/key\n").unwrap();
        fs::set_permissions(&file, fs::Permissions::from_mode(0o666)).unwrap();
        assert!(project_references(home.path(), home.path()).is_err());
    }

    #[test]
    fn a_project_file_behind_a_symbolic_link_is_not_used() {
        let home = tempfile::tempdir().unwrap();
        write_project_file(&home.path().join("elsewhere"), "A = Stripe/key\n");
        std::os::unix::fs::symlink(home.path().join("elsewhere"), home.path().join(FILE_NAME))
            .unwrap();
        assert!(project_references(home.path(), home.path()).is_err());
    }

    #[test]
    fn the_notice_shows_escape_sequences_in_the_path_instead_of_sending_them() {
        let project = Project {
            file: "/tmp/\u{1b}[2J/.lockbox".into(),
            references: project_file::parse("API_KEY = Stripe/key").unwrap(),
        };
        assert_eq!(
            project_notice(&project),
            "lockbox: using /tmp/\\u{1b}[2J/.lockbox to set API_KEY"
        );
    }

    #[test]
    fn run_exports_plain_variable_names() {
        let response = json!({"variables": [
            {"name": "API_KEY", "value": "abc"},
            {"name": "DATABASE_URL", "value": "postgres://db"},
        ]});
        assert_eq!(
            exportable_variables(&response).unwrap(),
            [("API_KEY", "abc"), ("DATABASE_URL", "postgres://db")]
        );
    }

    #[test]
    fn run_refuses_the_whole_secret_when_a_name_is_unsafe() {
        let response = json!({"variables": [
            {"name": "API_KEY", "value": "abc"},
            {"name": "DYLD_INSERT_LIBRARIES", "value": "/tmp/evil.dylib"},
            {"name": "PATH", "value": "/tmp"},
            {"name": "A\u{1b}[2J", "value": "x"},
        ]});
        assert_eq!(
            exportable_variables(&response).unwrap_err(),
            "refusing to run: these fields cannot be exported as environment variables: \
             DYLD_INSERT_LIBRARIES, PATH, A\\u{1b}[2J"
        );
    }

    #[test]
    fn run_refuses_fields_that_become_the_same_variable() {
        let response = json!({"variables": [
            {"name": "API_KEY", "value": "a"},
            {"name": "TOKEN", "value": "b"},
            {"name": "API_KEY", "value": "c"},
            {"name": "API_KEY", "value": "d"},
        ]});
        assert_eq!(
            exportable_variables(&response).unwrap_err(),
            "refusing to run: more than one field becomes API_KEY. Rename the fields so each \
             environment variable is set once"
        );
    }

    #[test]
    fn a_variable_without_a_name_or_value_is_malformed() {
        for variable in [json!({"name": "A"}), json!({"value": "x"}), json!("A")] {
            assert_eq!(
                exportable_variables(&json!({"variables": [variable]})).unwrap_err(),
                MALFORMED
            );
        }
    }
}
