use crate::CliError;
use std::ops::RangeInclusive;

pub const UNKNOWN_OPTION: &str = "unknown option. Run lockbox --help to see the options";
pub const EXTRA_ARGUMENT: &str =
    "unexpected extra argument. Secret values are read from stdin, never from arguments";

pub struct Spec {
    pub values: &'static [&'static str],
    pub switches: &'static [&'static str],
    pub positionals: RangeInclusive<usize>,
}

#[derive(Debug, Default, PartialEq)]
pub struct Parsed<'a> {
    pub positionals: Vec<&'a str>,
    values: Vec<(&'static str, &'a str)>,
    switches: Vec<&'static str>,
}

impl<'a> Parsed<'a> {
    pub fn value(&self, flag: &str) -> Option<&'a str> {
        self.values
            .iter()
            .rev()
            .find(|(name, _)| *name == flag)
            .map(|(_, value)| *value)
    }

    pub fn has(&self, switch: &str) -> bool {
        self.switches.contains(&switch)
    }
}

pub fn parse<'a>(args: &'a [String], spec: &Spec) -> Result<Parsed<'a>, CliError> {
    let mut parsed = Parsed::default();
    let mut iter = args.iter();
    while let Some(arg) = iter.next() {
        if let Some(flag) = spec.values.iter().find(|flag| *flag == arg) {
            let value = iter
                .next()
                .ok_or_else(|| CliError::Arguments(format!("{flag} needs a value")))?;
            parsed.values.push((flag, value));
        } else if let Some(switch) = spec.switches.iter().find(|switch| *switch == arg) {
            parsed.switches.push(switch);
        } else if arg.starts_with("--") {
            return Err(CliError::Arguments(UNKNOWN_OPTION.into()));
        } else if parsed.positionals.len() == *spec.positionals.end() {
            return Err(CliError::Arguments(EXTRA_ARGUMENT.into()));
        } else {
            parsed.positionals.push(arg);
        }
    }
    if parsed.positionals.len() < *spec.positionals.start() {
        return Err(CliError::Usage);
    }
    Ok(parsed)
}

#[cfg(test)]
mod tests {
    use super::{parse, Spec, EXTRA_ARGUMENT, UNKNOWN_OPTION};
    use crate::test_support::words;
    use crate::CliError;

    const SPEC: Spec = Spec {
        values: &["--env", "--field"],
        switches: &["--reveal"],
        positionals: 1..=2,
    };

    fn argument_error(input: &str) -> String {
        match parse(&words(input), &SPEC) {
            Err(CliError::Arguments(message)) => message,
            _ => panic!("expected an argument error for {input}"),
        }
    }

    #[test]
    fn flags_and_positionals_can_come_in_any_order() {
        let args = words("--reveal stripe --field key secret_key --env prod");
        let parsed = parse(&args, &SPEC).unwrap();
        assert_eq!(parsed.positionals, ["stripe", "secret_key"]);
        assert_eq!(parsed.value("--field"), Some("key"));
        assert_eq!(parsed.value("--env"), Some("prod"));
        assert!(parsed.has("--reveal"));
    }

    #[test]
    fn flags_that_were_not_given_are_absent() {
        let args = words("stripe");
        let parsed = parse(&args, &SPEC).unwrap();
        assert_eq!(parsed.positionals, ["stripe"]);
        assert_eq!(parsed.value("--env"), None);
        assert!(!parsed.has("--reveal"));
    }

    #[test]
    fn a_repeated_value_flag_keeps_the_last_value() {
        let args = words("stripe --env dev --env prod");
        assert_eq!(parse(&args, &SPEC).unwrap().value("--env"), Some("prod"));
    }

    #[test]
    fn a_value_may_look_like_a_flag() {
        let args = words("stripe --field --reveal");
        let parsed = parse(&args, &SPEC).unwrap();
        assert_eq!(parsed.value("--field"), Some("--reveal"));
        assert!(!parsed.has("--reveal"));
    }

    #[test]
    fn too_few_positionals_is_wrong_usage() {
        for input in ["", "--env prod", "--reveal"] {
            assert!(matches!(parse(&words(input), &SPEC), Err(CliError::Usage)));
        }
    }

    #[test]
    fn bad_arguments_are_explained() {
        assert_eq!(argument_error("a b c"), EXTRA_ARGUMENT);
        assert_eq!(argument_error("a --env"), "--env needs a value");
        assert_eq!(argument_error("a --help"), UNKNOWN_OPTION);
        assert_eq!(argument_error("--bogus a"), UNKNOWN_OPTION);
        assert_eq!(argument_error("a --type token"), UNKNOWN_OPTION);
    }

    #[test]
    fn a_stray_argument_never_appears_in_the_error() {
        let sentinel = "sk_live_SENTINEL_4242";
        for input in [format!("a b {sentinel}"), format!("a --{sentinel}")] {
            let error = argument_error(&input);
            assert!(!error.contains("SENTINEL"), "{error}");
        }
    }
}
