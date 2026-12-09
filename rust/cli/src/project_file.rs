use crate::env_names;
use crate::terminal::{is_plain, printable};
use std::fs::{File, OpenOptions};
use std::io::ErrorKind;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};

pub const FILE_NAME: &str = ".lockbox";

const EXPECTED_SHAPE: &str = "expected NAME = Title/field";
const WRITABLE_BY_OTHERS: u32 = 0o022;

#[derive(Debug, PartialEq)]
pub struct Reference {
    pub variable: String,
    pub title: String,
    pub field: String,
}

#[derive(Debug, Default)]
pub struct Search {
    pub file: Option<(PathBuf, File)>,
    pub untrusted: Vec<PathBuf>,
}

enum Candidate {
    Missing,
    Trusted(File),
    Untrusted,
}

pub fn find(start: &Path, home: &Path) -> Search {
    let user = unsafe { libc::getuid() };
    let depth = if start.starts_with(home) {
        usize::MAX
    } else {
        1
    };
    let mut search = Search::default();
    for directory in start.ancestors().take(depth) {
        let candidate = directory.join(FILE_NAME);
        match open(&candidate, user) {
            Candidate::Missing => {}
            Candidate::Trusted(file) => {
                search.file = Some((candidate, file));
                break;
            }
            Candidate::Untrusted => search.untrusted.push(candidate),
        }
        if directory == home {
            break;
        }
    }
    search
}

fn open(candidate: &Path, user: u32) -> Candidate {
    let opened = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(candidate);
    let file = match opened {
        Ok(file) => file,
        Err(error) if error.kind() == ErrorKind::NotFound => return Candidate::Missing,
        Err(_) => return Candidate::Untrusted,
    };
    match file.metadata() {
        Ok(metadata) if !metadata.is_file() => Candidate::Missing,
        Ok(metadata) if is_trusted(metadata.uid(), metadata.mode(), user) => {
            Candidate::Trusted(file)
        }
        _ => Candidate::Untrusted,
    }
}

fn is_trusted(owner: u32, mode: u32, user: u32) -> bool {
    owner == user && mode & WRITABLE_BY_OTHERS == 0
}

pub fn parse(text: &str) -> Result<Vec<Reference>, Vec<String>> {
    let mut references: Vec<Reference> = Vec::new();
    let mut problems = Vec::new();
    for (index, line) in text.lines().enumerate() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        match parse_line(line) {
            Ok(reference)
                if references
                    .iter()
                    .any(|known| known.variable == reference.variable) =>
            {
                problems.push(format!(
                    "line {}: {} is set twice",
                    index + 1,
                    reference.variable
                ));
            }
            Ok(reference) => references.push(reference),
            Err(problem) => problems.push(format!("line {}: {problem}", index + 1)),
        }
    }
    if problems.is_empty() {
        Ok(references)
    } else {
        Err(problems)
    }
}

fn parse_line(line: &str) -> Result<Reference, String> {
    if !line.chars().all(is_plain) {
        return Err("control and text direction characters are not allowed".into());
    }
    let (variable, target) = line.split_once('=').ok_or(EXPECTED_SHAPE)?;
    let (title, field) = target.rsplit_once('/').ok_or(EXPECTED_SHAPE)?;
    let (variable, title, field) = (variable.trim(), title.trim(), field.trim());
    if variable.is_empty() || title.is_empty() || field.is_empty() {
        return Err(EXPECTED_SHAPE.into());
    }
    if !env_names::is_exportable(variable) {
        return Err(format!(
            "{} cannot be used as an environment variable name",
            printable(variable)
        ));
    }
    Ok(Reference {
        variable: variable.into(),
        title: title.into(),
        field: field.into(),
    })
}

#[cfg(test)]
mod tests {
    use super::{find, is_trusted, parse, Reference, Search, FILE_NAME};
    use std::fs;
    use std::os::unix::fs::PermissionsExt;
    use std::path::{Path, PathBuf};

    fn reference(variable: &str, title: &str, field: &str) -> Reference {
        Reference {
            variable: variable.into(),
            title: title.into(),
            field: field.into(),
        }
    }

    #[test]
    fn lines_map_variables_to_a_title_and_field() {
        let text = "\
# payments
STRIPE_SECRET_KEY = Stripe/secret_key

DATABASE_URL=Postgres/url
  API_TOKEN =  Team / Internal API / token  \r
";
        assert_eq!(
            parse(text).unwrap(),
            [
                reference("STRIPE_SECRET_KEY", "Stripe", "secret_key"),
                reference("DATABASE_URL", "Postgres", "url"),
                reference("API_TOKEN", "Team / Internal API", "token"),
            ]
        );
    }

    #[test]
    fn an_empty_file_has_no_references() {
        assert_eq!(parse("\n# nothing yet\n").unwrap(), []);
    }

    #[test]
    fn every_bad_line_is_reported_with_its_number() {
        let text = "\
GOOD = Stripe/key
no equals sign
MISSING_FIELD = Stripe
EMPTY_FIELD = Stripe/
= Stripe/key
PATH = Shell/path
my-var = Stripe/key
GOOD = Other/key
ESC = Stri\u{1b}[2Jpe/key
RLO = Stripe/\u{202e}key
ISOLATE = Stri\u{2066}pe/key
LINE = Stripe\u{2028}/key
PARAGRAPH = Stripe/key\u{2029}x
";
        assert_eq!(
            parse(text).unwrap_err(),
            [
                "line 2: expected NAME = Title/field",
                "line 3: expected NAME = Title/field",
                "line 4: expected NAME = Title/field",
                "line 5: expected NAME = Title/field",
                "line 6: PATH cannot be used as an environment variable name",
                "line 7: my-var cannot be used as an environment variable name",
                "line 8: GOOD is set twice",
                "line 9: control and text direction characters are not allowed",
                "line 10: control and text direction characters are not allowed",
                "line 11: control and text direction characters are not allowed",
                "line 12: control and text direction characters are not allowed",
                "line 13: control and text direction characters are not allowed",
            ]
        );
    }

    fn write(path: &Path, mode: u32) {
        fs::write(path, "").unwrap();
        fs::set_permissions(path, fs::Permissions::from_mode(mode)).unwrap();
    }

    type Paths = (Option<PathBuf>, Vec<PathBuf>);

    fn search(start: &Path, home: &Path) -> Paths {
        let Search { file, untrusted } = find(start, home);
        (file.map(|(path, _)| path), untrusted)
    }

    fn found(path: PathBuf) -> Paths {
        (Some(path), vec![])
    }

    #[test]
    fn the_nearest_file_up_to_home_is_used() {
        let root = tempfile::tempdir().unwrap();
        let home = root.path().join("home");
        let project = home.join("code/app");
        let nested = project.join("src/deep");
        fs::create_dir_all(&nested).unwrap();

        assert_eq!(search(&nested, &home), Paths::default());

        write(&root.path().join(FILE_NAME), 0o644);
        assert_eq!(search(&nested, &home), Paths::default());

        write(&home.join(FILE_NAME), 0o644);
        assert_eq!(search(&nested, &home), found(home.join(FILE_NAME)));

        write(&project.join(FILE_NAME), 0o600);
        assert_eq!(search(&nested, &home), found(project.join(FILE_NAME)));
        assert_eq!(search(&project, &home), found(project.join(FILE_NAME)));
    }

    #[test]
    fn outside_home_only_the_current_directory_is_searched() {
        let root = tempfile::tempdir().unwrap();
        let home = root.path().join("home");
        let project = root.path().join("srv/app");
        fs::create_dir_all(&project).unwrap();
        write(&root.path().join("srv").join(FILE_NAME), 0o644);
        assert_eq!(search(&project, &home), Paths::default());

        write(&project.join(FILE_NAME), 0o644);
        assert_eq!(search(&project, &home), found(project.join(FILE_NAME)));
    }

    #[test]
    fn a_file_others_can_write_is_skipped_and_reported() {
        let home = tempfile::tempdir().unwrap();
        let project = home.path().join("app");
        fs::create_dir_all(&project).unwrap();
        write(&home.path().join(FILE_NAME), 0o644);

        for mode in [0o664, 0o646, 0o666] {
            write(&project.join(FILE_NAME), mode);
            assert_eq!(
                search(&project, home.path()),
                (
                    Some(home.path().join(FILE_NAME)),
                    vec![project.join(FILE_NAME)]
                ),
                "{mode:o}"
            );
        }
    }

    #[test]
    fn a_symbolic_link_is_skipped_and_reported() {
        let home = tempfile::tempdir().unwrap();
        let target = home.path().join("elsewhere");
        let link = home.path().join(FILE_NAME);
        write(&target, 0o644);
        std::os::unix::fs::symlink(&target, &link).unwrap();
        assert_eq!(search(home.path(), home.path()), (None, vec![link]));
    }

    #[test]
    fn the_file_is_read_through_the_handle_that_was_checked() {
        let home = tempfile::tempdir().unwrap();
        let path = home.path().join(FILE_NAME);
        fs::write(&path, "A = Stripe/key\n").unwrap();
        let (_, checked) = find(home.path(), home.path()).file.unwrap();
        fs::remove_file(&path).unwrap();
        fs::write(&path, "B = Other/key\n").unwrap();
        assert_eq!(
            std::io::read_to_string(checked).unwrap(),
            "A = Stripe/key\n"
        );
    }

    #[test]
    fn a_directory_named_like_the_file_is_ignored() {
        let home = tempfile::tempdir().unwrap();
        fs::create_dir(home.path().join(FILE_NAME)).unwrap();
        assert_eq!(search(home.path(), home.path()), Paths::default());
    }

    #[test]
    fn only_a_file_owned_by_the_caller_and_writable_by_nobody_else_is_trusted() {
        assert!(is_trusted(501, 0o100644, 501));
        assert!(is_trusted(501, 0o100600, 501));
        assert!(is_trusted(501, 0o100755, 501));
        assert!(!is_trusted(0, 0o100644, 501));
        assert!(!is_trusted(502, 0o100600, 501));
        assert!(!is_trusted(501, 0o100664, 501));
        assert!(!is_trusted(501, 0o100646, 501));
    }
}
