use crate::CoreError;
use serde::{Deserialize, Serialize};
use std::fmt;
use zeroize::Zeroize;

pub const DEFAULT_FOLDER: &str = "General";
pub const DEFAULT_SPACE: &str = "Personal";
pub const DEFAULT_SPACES: [&str; 2] = [DEFAULT_SPACE, "Work"];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum SecretType {
    ApiKey = 0,
    Token = 1,
    SshKey = 2,
    EnvFile = 3,
    SecureItem = 4,
}

impl SecretType {
    pub(crate) fn search_name(self) -> &'static str {
        match self {
            Self::ApiKey => "api key",
            Self::Token => "token",
            Self::SshKey => "ssh key",
            Self::EnvFile => "env file",
            Self::SecureItem => "secure item",
        }
    }
}

impl TryFrom<u8> for SecretType {
    type Error = CoreError;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            0 => Ok(Self::ApiKey),
            1 => Ok(Self::Token),
            2 => Ok(Self::SshKey),
            3 => Ok(Self::EnvFile),
            4 => Ok(Self::SecureItem),
            _ => Err(CoreError::TamperDetected),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum Environment {
    Development = 0,
    Staging = 1,
    Production = 2,
    None = 3,
}

impl Environment {
    pub(crate) fn search_name(self) -> &'static str {
        match self {
            Self::Development => "development",
            Self::Staging => "staging",
            Self::Production => "production",
            Self::None => "none",
        }
    }
}

impl TryFrom<u8> for Environment {
    type Error = CoreError;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            0 => Ok(Self::Development),
            1 => Ok(Self::Staging),
            2 => Ok(Self::Production),
            3 => Ok(Self::None),
            _ => Err(CoreError::TamperDetected),
        }
    }
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Eq, Zeroize)]
pub struct SecretField {
    pub name: String,
    pub value: String,
    pub hidden: bool,
}

impl fmt::Debug for SecretField {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SecretField")
            .field("name", &self.name)
            .field("value", &"<redacted>")
            .field("hidden", &self.hidden)
            .finish()
    }
}

#[derive(Debug, Clone)]
pub struct SecretDraft {
    pub id: Option<String>,
    pub title: String,
    pub space: String,
    pub folder: String,
    pub environment: Environment,
    pub secret_type: SecretType,
    pub fields: Vec<SecretField>,
    pub notes: String,
    pub url: String,
    pub expires_at: Option<String>,
}

#[derive(Debug, Clone)]
pub struct SecretSummary {
    pub id: String,
    pub title: String,
    pub space: String,
    pub folder: String,
    pub environment: Environment,
    pub secret_type: SecretType,
    pub expires_at: Option<String>,
    pub updated_at: String,
    pub deleted_at: Option<String>,
    pub archived_at: Option<String>,
    pub field_names: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct Secret {
    pub id: String,
    pub title: String,
    pub space: String,
    pub folder: String,
    pub environment: Environment,
    pub secret_type: SecretType,
    pub fields: Vec<SecretField>,
    pub notes: String,
    pub url: String,
    pub expires_at: Option<String>,
    pub created_at: String,
    pub updated_at: String,
    pub deleted_at: Option<String>,
    pub archived_at: Option<String>,
}

#[derive(Debug, Clone)]
pub struct SecretVersion {
    pub version: u32,
    pub title: String,
    pub space: String,
    pub folder: String,
    pub environment: Environment,
    pub secret_type: SecretType,
    pub fields: Vec<SecretField>,
    pub notes: String,
    pub url: String,
    pub saved_at: String,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stored_discriminants_are_stable() {
        let secret_types = [
            (SecretType::ApiKey, 0),
            (SecretType::Token, 1),
            (SecretType::SshKey, 2),
            (SecretType::EnvFile, 3),
            (SecretType::SecureItem, 4),
        ];
        for (secret_type, stored) in secret_types {
            assert_eq!(secret_type as u8, stored);
            assert_eq!(SecretType::try_from(stored).unwrap(), secret_type);
        }
        let environments = [
            (Environment::Development, 0),
            (Environment::Staging, 1),
            (Environment::Production, 2),
            (Environment::None, 3),
        ];
        for (environment, stored) in environments {
            assert_eq!(environment as u8, stored);
            assert_eq!(Environment::try_from(stored).unwrap(), environment);
        }
    }

    #[test]
    fn unknown_discriminants_are_tampering() {
        assert!(matches!(
            SecretType::try_from(5).unwrap_err(),
            CoreError::TamperDetected
        ));
        assert!(matches!(
            Environment::try_from(4).unwrap_err(),
            CoreError::TamperDetected
        ));
    }

    #[test]
    fn debug_output_never_shows_field_values() {
        let field = SecretField {
            name: "key".into(),
            value: "sk_live_123".into(),
            hidden: true,
        };
        let printed = format!("{field:?}");
        assert!(printed.contains("key"));
        assert!(!printed.contains("sk_live_123"));
    }
}
