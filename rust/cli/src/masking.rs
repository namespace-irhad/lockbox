use std::fs::File;
use std::io::{self, ErrorKind, Read, Write};
use std::os::fd::{AsFd, AsRawFd};
use std::os::unix::process::ExitStatusExt;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicI32, Ordering};
use std::thread;

const MIN_MASKED_LENGTH: usize = 6;
const SIGNAL_EXIT_BASE: i32 = 128;
const READ_SIZE: usize = 64 * 1024;
const IDLE_FLUSH_MILLISECONDS: libc::c_int = 100;

static CHILD: AtomicI32 = AtomicI32::new(0);

struct Mask {
    secret: Vec<u8>,
    label: Vec<u8>,
}

pub struct Masks(Vec<Mask>);

impl Masks {
    pub fn new(variables: &[(&str, &str)]) -> Self {
        let mut masks: Vec<Mask> = variables
            .iter()
            .flat_map(|(name, value)| {
                value
                    .lines()
                    .filter(|line| line.len() >= MIN_MASKED_LENGTH)
                    .map(move |line| Mask {
                        secret: line.as_bytes().to_vec(),
                        label: format!("[lockbox:{name}]").into_bytes(),
                    })
            })
            .collect();
        masks.sort_by_key(|mask| std::cmp::Reverse(mask.secret.len()));
        Self(masks)
    }

    fn matching(&self, output: &[u8]) -> Option<&Mask> {
        self.0.iter().find(|mask| output.starts_with(&mask.secret))
    }

    fn may_match_with_more(&self, output: &[u8]) -> bool {
        self.0
            .iter()
            .any(|mask| mask.secret.len() > output.len() && mask.secret.starts_with(output))
    }
}

struct Masker<'a> {
    masks: &'a Masks,
    held: Vec<u8>,
    shown: usize,
}

impl<'a> Masker<'a> {
    fn new(masks: &'a Masks) -> Self {
        Self {
            masks,
            held: Vec::new(),
            shown: 0,
        }
    }

    fn holds_back_output(&self) -> bool {
        self.held.len() > self.shown
    }

    fn feed(&mut self, output: &[u8]) -> Vec<u8> {
        self.held.extend_from_slice(output);
        let (masked, kept) = self.masked(false);
        self.shown = self.shown.saturating_sub(self.held.len() - kept);
        self.held.drain(..self.held.len() - kept);
        masked
    }

    fn flush(&mut self) -> Vec<u8> {
        let (masked, _) = self.masked(true);
        self.shown = self.held.len();
        masked
    }

    fn masked(&self, everything: bool) -> (Vec<u8>, usize) {
        let mut masked = Vec::with_capacity(self.held.len());
        let mut rest = self.held.as_slice();
        let mut shown = self.shown;
        while !rest.is_empty() && (everything || !self.masks.may_match_with_more(rest)) {
            let (output, length) = match self.masks.matching(rest) {
                Some(mask) => (mask.label.as_slice(), mask.secret.len()),
                None => (&rest[..1], 1),
            };
            if length > shown {
                masked.extend_from_slice(output);
            }
            shown = shown.saturating_sub(length);
            rest = &rest[length..];
        }
        (masked, rest.len())
    }
}

pub fn run(command: Command, masks: &Masks) -> io::Result<i32> {
    let child = spawn_piped(command)?;
    hand_signals_to(child.id());
    stream(child, masks)
}

fn spawn_piped(mut command: Command) -> io::Result<Child> {
    command
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
}

fn stream(mut child: Child, masks: &Masks) -> io::Result<i32> {
    let stdout = child.stdout.take();
    let stderr = child.stderr.take();
    let status = thread::scope(|scope| {
        scope.spawn(|| stdout.map(|pipe| copy_masked(pipe, io::stdout(), masks)));
        scope.spawn(|| stderr.map(|pipe| copy_masked(pipe, io::stderr(), masks)));
        let status = child.wait();
        handle_signals(libc::SIG_DFL, libc::SIG_DFL);
        status
    })?;
    Ok(status
        .code()
        .or_else(|| status.signal().map(|signal| SIGNAL_EXIT_BASE + signal))
        .unwrap_or(1))
}

fn copy_masked(
    mut reader: impl Read + AsFd,
    mut writer: impl Write,
    masks: &Masks,
) -> io::Result<()> {
    let mut masker = Masker::new(masks);
    let mut chunk = vec![0; READ_SIZE];
    loop {
        let masked = if masker.holds_back_output() && is_idle(&reader) {
            masker.flush()
        } else {
            match reader.read(&mut chunk) {
                Ok(0) => break,
                Ok(count) => masker.feed(&chunk[..count]),
                Err(error) if error.kind() == ErrorKind::Interrupted => continue,
                Err(error) => return Err(error),
            }
        };
        writer.write_all(&masked)?;
        writer.flush()?;
    }
    writer.write_all(&masker.flush())?;
    writer.flush()
}

fn is_idle(reader: &impl AsFd) -> bool {
    let mut waiting = libc::pollfd {
        fd: reader.as_fd().as_raw_fd(),
        events: libc::POLLIN,
        revents: 0,
    };
    unsafe { libc::poll(&mut waiting, 1, IDLE_FLUSH_MILLISECONDS) == 0 }
}

fn hand_signals_to(child: u32) {
    CHILD.store(child.cast_signed(), Ordering::Relaxed);
    let forward = forward_to_child as extern "C" fn(libc::c_int) as libc::sighandler_t;
    let from_keyboard = if terminal_signals_the_child() {
        libc::SIG_IGN
    } else {
        forward
    };
    handle_signals(from_keyboard, forward);
}

fn handle_signals(from_keyboard: libc::sighandler_t, from_elsewhere: libc::sighandler_t) {
    unsafe {
        libc::signal(libc::SIGINT, from_keyboard);
        libc::signal(libc::SIGQUIT, from_keyboard);
        libc::signal(libc::SIGTERM, from_elsewhere);
        libc::signal(libc::SIGHUP, from_elsewhere);
    }
}

fn terminal_signals_the_child() -> bool {
    File::open("/dev/tty")
        .is_ok_and(|terminal| unsafe { libc::tcgetpgrp(terminal.as_raw_fd()) == libc::getpgrp() })
}

extern "C" fn forward_to_child(signal: libc::c_int) {
    unsafe {
        libc::kill(CHILD.load(Ordering::Relaxed), signal);
    }
}

#[cfg(test)]
mod tests {
    use super::{
        copy_masked, forward_to_child, run, spawn_piped, stream, Masker, Masks, CHILD, READ_SIZE,
    };
    use std::io::{self, Read, Write};
    use std::os::unix::process::ExitStatusExt;
    use std::process::{Command, Stdio};
    use std::sync::atomic::Ordering;
    use std::thread;
    use std::time::{Duration, Instant};

    const API_KEY: [(&str, &str); 1] = [("API_KEY", "sk_live_123")];
    const RUNS_THE_COMMAND: &str = "LOCKBOX_TEST_RUNS_THE_COMMAND";

    fn exit_code(script: &str) -> io::Result<i32> {
        let mut command = Command::new("sh");
        command.args(["-c", script]);
        stream(spawn_piped(command)?, &Masks::new(&[]))
    }

    fn masked_bytes(variables: &[(&str, &str)], chunks: &[&[u8]]) -> Vec<u8> {
        let masks = Masks::new(variables);
        let mut masker = Masker::new(&masks);
        let mut written = Vec::new();
        for chunk in chunks {
            written.extend(masker.feed(chunk));
        }
        written.extend(masker.flush());
        written
    }

    fn masked(variables: &[(&str, &str)], output: &str) -> String {
        String::from_utf8(masked_bytes(variables, &[output.as_bytes()])).unwrap()
    }

    #[test]
    fn exported_values_are_replaced_with_their_variable_name() {
        let variables = [
            ("API_KEY", "sk_live_123"),
            ("DB_URL", "postgres://u:p@h/db"),
        ];
        assert_eq!(
            masked(
                &variables,
                "key=sk_live_123 again sk_live_123\nconnecting to postgres://u:p@h/db\nno newline at the end sk_live_123"
            ),
            "key=[lockbox:API_KEY] again [lockbox:API_KEY]\nconnecting to [lockbox:DB_URL]\nno newline at the end [lockbox:API_KEY]"
        );
    }

    #[test]
    fn output_without_secrets_passes_through_unchanged() {
        assert_eq!(
            masked(&API_KEY, "ready\n\nsk_live_12\n"),
            "ready\n\nsk_live_12\n"
        );
        assert_eq!(masked(&[], "ready\n"), "ready\n");
    }

    #[test]
    fn values_shorter_than_six_bytes_are_left_alone() {
        let variables = [("PORT", "5432"), ("REGION", "eu-1"), ("TOKEN", "abcdef")];
        assert_eq!(
            masked(&variables, "listening on 5432 in eu-1 with abcdef\n"),
            "listening on 5432 in eu-1 with [lockbox:TOKEN]\n"
        );
    }

    #[test]
    fn the_longest_matching_value_wins() {
        let variables = [("SHORT", "secret"), ("LONG", "secret-and-more")];
        assert_eq!(
            masked(&variables, "secret-and-more secret\n"),
            "[lockbox:LONG] [lockbox:SHORT]\n"
        );
        assert_eq!(
            masked_bytes(&variables, &[b"secret-and", b"-more secret-and", b"-less"]),
            b"[lockbox:LONG] [lockbox:SHORT]-and-less"
        );
    }

    #[test]
    fn each_line_of_a_multiline_value_is_masked() {
        let variables = [(
            "SSH_KEY",
            "-----BEGIN KEY-----\nAAAAB3NzaC1\nab\n-----END KEY-----",
        )];
        assert_eq!(
            masked(
                &variables,
                "-----BEGIN KEY-----\nAAAAB3NzaC1\nab\n-----END KEY-----\n"
            ),
            "[lockbox:SSH_KEY]\n[lockbox:SSH_KEY]\nab\n[lockbox:SSH_KEY]\n"
        );
    }

    #[test]
    fn bytes_that_are_not_utf8_pass_through() {
        assert_eq!(
            masked_bytes(&API_KEY, &[b"\xff\xfe sk_live_123 \xff\n"]),
            b"\xff\xfe [lockbox:API_KEY] \xff\n"
        );
    }

    #[test]
    fn a_value_split_across_reads_is_still_masked() {
        assert_eq!(
            masked_bytes(&API_KEY, &[b"key=sk_", b"live", b"_123 done"]),
            b"key=[lockbox:API_KEY] done"
        );
        assert_eq!(
            masked_bytes(&API_KEY, &[b"key=sk_live", b" is not it"]),
            b"key=sk_live is not it"
        );
    }

    #[test]
    fn output_is_released_at_once_unless_it_may_be_the_start_of_a_value() {
        let masks = Masks::new(&API_KEY);
        let mut masker = Masker::new(&masks);
        assert_eq!(masker.feed(b"Password: "), b"Password: ");
        assert_eq!(masker.feed(b"50%\r"), b"50%\r");
        assert_eq!(masker.feed(b"token sk_li"), b"token ");
        assert_eq!(masker.held, b"sk_li");
        assert!(masker.holds_back_output());
        assert_eq!(masker.flush(), b"sk_li");
        assert!(!masker.holds_back_output());
        assert_eq!(masker.flush(), b"");
    }

    #[test]
    fn the_rest_of_a_value_is_masked_after_its_start_was_shown() {
        let masks = Masks::new(&API_KEY);
        let mut masker = Masker::new(&masks);
        assert_eq!(masker.feed(b"key=sk_live"), b"key=");
        assert_eq!(masker.flush(), b"sk_live");
        assert_eq!(masker.feed(b"_1"), b"");
        assert_eq!(masker.flush(), b"_1");
        assert_eq!(masker.feed(b"23 done"), b"[lockbox:API_KEY] done");
        assert!(masker.held.is_empty());
    }

    #[test]
    fn output_shown_early_is_not_written_twice() {
        let variables = [("SHORT", "secret"), ("LONG", "secret-and-more")];
        let masks = Masks::new(&variables);
        let mut masker = Masker::new(&masks);
        assert_eq!(masker.feed(b"secret"), b"");
        assert_eq!(masker.flush(), b"[lockbox:SHORT]");
        assert_eq!(masker.feed(b"-an"), b"");
        assert_eq!(masker.flush(), b"-an");
        assert_eq!(masker.feed(b"d-less sk"), b"d-less sk");
        assert_eq!(masker.feed(b"secret-and"), b"");
        assert_eq!(masker.flush(), b"[lockbox:SHORT]-and");
        assert_eq!(masker.feed(b"-more\n"), b"[lockbox:LONG]\n");
    }

    #[test]
    fn output_without_newlines_never_holds_more_than_one_value() {
        let masks = Masks::new(&API_KEY);
        let mut masker = Masker::new(&masks);
        let chunk = b"sk_live_12".repeat(READ_SIZE / 10);
        let mut released = 0;
        for _ in 0..32 {
            released += masker.feed(&chunk).len();
            assert!(masker.held.len() < "sk_live_123".len());
        }
        released += masker.flush().len();
        assert_eq!(released, 32 * chunk.len());
    }

    #[test]
    fn a_prompt_without_a_newline_shows_while_the_command_keeps_running() {
        let (reader, mut command_output) = io::pipe().unwrap();
        let (mut shown, writer) = io::pipe().unwrap();
        let masks = Masks::new(&API_KEY);
        thread::scope(|scope| {
            scope.spawn(|| copy_masked(reader, writer, &masks));
            let mut seen = [0; 64];

            command_output.write_all(b"Password: ").unwrap();
            let count = shown.read(&mut seen).unwrap();
            assert_eq!(&seen[..count], b"Password: ");

            command_output.write_all(b"sk_live").unwrap();
            let count = shown.read(&mut seen).unwrap();
            assert_eq!(&seen[..count], b"sk_live");

            command_output.write_all(b"sk_live_123\n").unwrap();
            let count = shown.read(&mut seen).unwrap();
            assert_eq!(&seen[..count], b"[lockbox:API_KEY]\n");

            command_output.write_all(b"sk_live").unwrap();
            let count = shown.read(&mut seen).unwrap();
            assert_eq!(&seen[..count], b"sk_live");

            command_output.write_all(b"_123\n").unwrap();
            let count = shown.read(&mut seen).unwrap();
            assert_eq!(&seen[..count], b"[lockbox:API_KEY]\n");

            drop(command_output);
        });
    }

    #[test]
    fn the_exit_code_of_the_command_is_passed_on() {
        assert_eq!(exit_code("exit 7").unwrap(), 7);
        assert_eq!(exit_code("kill -KILL $$").unwrap(), 128 + libc::SIGKILL);
        assert!(spawn_piped(Command::new("/nonexistent/lockbox-test-command")).is_err());
    }

    #[test]
    fn a_forwarded_signal_stops_the_command() {
        let mut command = Command::new("sleep");
        command.arg("30");
        let child = spawn_piped(command).unwrap();
        CHILD.store(child.id().cast_signed(), Ordering::Relaxed);
        forward_to_child(libc::SIGTERM);
        assert_eq!(
            stream(child, &Masks::new(&[])).unwrap(),
            128 + libc::SIGTERM
        );
    }

    #[test]
    fn sigterm_ends_a_run_whose_output_is_held_open_by_a_background_process() {
        if std::env::var_os(RUNS_THE_COMMAND).is_some() {
            let mut command = Command::new("sh");
            command.args(["-c", "sleep 8 & exit 0"]);
            std::process::exit(run(command, &Masks::new(&[])).unwrap());
        }
        let mut lockbox = Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "masking::tests::sigterm_ends_a_run_whose_output_is_held_open_by_a_background_process",
                "--nocapture",
            ])
            .env(RUNS_THE_COMMAND, "1")
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        thread::sleep(Duration::from_secs(1));
        assert_eq!(lockbox.try_wait().unwrap(), None);
        unsafe {
            libc::kill(lockbox.id().cast_signed(), libc::SIGTERM);
        }
        let deadline = Instant::now() + Duration::from_secs(3);
        let status = loop {
            if let Some(status) = lockbox.try_wait().unwrap() {
                break status;
            }
            assert!(Instant::now() < deadline, "lockbox outlived SIGTERM");
            thread::sleep(Duration::from_millis(50));
        };
        assert_eq!(status.signal(), Some(libc::SIGTERM));
    }
}
