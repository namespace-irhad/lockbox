const BLOCKED: &[&str] = &[
    "PATH",
    "HOME",
    "SHELL",
    "IFS",
    "ENV",
    "BASH_ENV",
    "ZDOTDIR",
    "PROMPT_COMMAND",
    "PS4",
    "EDITOR",
    "VISUAL",
    "PAGER",
    "LESSOPEN",
    "LESSCLOSE",
    "SSH_ASKPASS",
    "SUDO_ASKPASS",
    "DYLD_*",
    "LD_*",
    "PYTHON*",
    "GIT_*",
    "NODE_OPTIONS",
    "NODE_PATH",
    "NPM_CONFIG_*",
    "RUBYOPT",
    "RUBYLIB",
    "PERL5OPT",
    "PERL5LIB",
    "JAVA_TOOL_OPTIONS",
    "JDK_JAVA_OPTIONS",
    "_JAVA_OPTIONS",
    "DOTNET_STARTUP_HOOKS",
    "RUSTC_WRAPPER",
    "RUSTFLAGS",
    "CARGO_HOME",
    "CARGO_BUILD_*",
    "CARGO_TARGET_*",
    "CARGO_ALIAS_*",
    "GOFLAGS",
    "PIP_CONFIG_FILE",
    "GEM_PATH",
    "GEM_HOME",
    "BUNDLE_GEMFILE",
    "CLASSPATH",
    "MAKEFLAGS",
    "KUBECONFIG",
    "TMPDIR",
    "SSL_CERT_FILE",
    "SSL_CERT_DIR",
    "NODE_EXTRA_CA_CERTS",
    "CURL_HOME",
    "*_PROXY",
];

pub fn is_exportable(name: &str) -> bool {
    is_valid(name) && !is_blocked(name)
}

fn is_valid(name: &str) -> bool {
    let mut chars = name.chars();
    chars
        .next()
        .is_some_and(|first| first.is_ascii_alphabetic() || first == '_')
        && chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
}

fn is_blocked(name: &str) -> bool {
    let name = name.to_ascii_uppercase();
    BLOCKED.iter().any(|pattern| matches(pattern, &name))
}

fn matches(pattern: &str, name: &str) -> bool {
    if let Some(prefix) = pattern.strip_suffix('*') {
        name.starts_with(prefix)
    } else if let Some(suffix) = pattern.strip_prefix('*') {
        name.ends_with(suffix)
    } else {
        name == pattern
    }
}

#[cfg(test)]
mod tests {
    use super::is_exportable;

    #[test]
    fn ordinary_names_are_exportable() {
        for name in [
            "API_KEY",
            "token",
            "_PRIVATE",
            "DATABASE_URL",
            "GITHUB_TOKEN",
            "LDAP_PASSWORD",
            "PATHS",
            "KEY2",
            "PROXY_URL",
            "NODE_ENV",
            "JAVA_HOME",
            "EDITOR_TOKEN",
            "GEM_TOKEN",
            "PIPELINE_ID",
            "CARGO",
            "CARGO_REGISTRY_TOKEN",
            "PIP_INDEX_URL",
        ] {
            assert!(is_exportable(name), "{name}");
        }
    }

    #[test]
    fn malformed_names_are_refused() {
        for name in ["", "2FA", "API KEY", "API-KEY", "A=B", "KLJUČ", "A\nB"] {
            assert!(!is_exportable(name), "{name:?}");
        }
    }

    #[test]
    fn loader_and_interpreter_names_are_refused() {
        for name in [
            "DYLD_INSERT_LIBRARIES",
            "LD_PRELOAD",
            "PATH",
            "path",
            "HOME",
            "SHELL",
            "IFS",
            "ENV",
            "BASH_ENV",
            "ZDOTDIR",
            "PROMPT_COMMAND",
            "PS4",
            "NODE_OPTIONS",
            "NODE_PATH",
            "npm_config_registry",
            "NPM_CONFIG_PREFIX",
            "PYTHONPATH",
            "PYTHONSTARTUP",
            "RUBYOPT",
            "RUBYLIB",
            "PERL5OPT",
            "PERL5LIB",
            "JAVA_TOOL_OPTIONS",
            "JDK_JAVA_OPTIONS",
            "_JAVA_OPTIONS",
            "DOTNET_STARTUP_HOOKS",
            "RUSTC_WRAPPER",
            "RUSTFLAGS",
            "CARGO_HOME",
            "cargo_build_rustc_wrapper",
            "CARGO_TARGET_AARCH64_APPLE_DARWIN_RUNNER",
            "GOFLAGS",
            "PIP_CONFIG_FILE",
            "GEM_PATH",
            "GEM_HOME",
            "BUNDLE_GEMFILE",
            "CLASSPATH",
            "MAKEFLAGS",
            "GIT_SSH_COMMAND",
        ] {
            assert!(!is_exportable(name), "{name}");
        }
    }

    #[test]
    fn names_that_start_other_programs_or_reroute_traffic_are_refused() {
        for name in [
            "EDITOR",
            "VISUAL",
            "PAGER",
            "LESSOPEN",
            "LESSCLOSE",
            "SSH_ASKPASS",
            "SUDO_ASKPASS",
            "HTTP_PROXY",
            "https_proxy",
            "ALL_PROXY",
            "NO_PROXY",
            "KUBECONFIG",
            "TMPDIR",
            "SSL_CERT_FILE",
            "SSL_CERT_DIR",
            "NODE_EXTRA_CA_CERTS",
            "CURL_HOME",
        ] {
            assert!(!is_exportable(name), "{name}");
        }
    }
}
