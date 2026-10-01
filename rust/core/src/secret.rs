use serde::{Deserialize, Serialize};
use zeroize::Zeroize;

pub(crate) const DEFAULT_PROJECT: &str = "Personal";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SecretType {
    ApiKey,
    Token,
    SshKey,
    EnvFile,
    SecureItem,
}

impl SecretType {
    pub fn as_u8(self) -> u8 {
        match self {
            Self::ApiKey => 0,
            Self::Token => 1,
            Self::SshKey => 2,
            Self::EnvFile => 3,
            Self::SecureItem => 4,
        }
    }
}

impl TryFrom<u8> for SecretType {
    type Error = super::CoreError;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            0 => Ok(Self::ApiKey),
            1 => Ok(Self::Token),
            2 => Ok(Self::SshKey),
            3 => Ok(Self::EnvFile),
            4 => Ok(Self::SecureItem),
            _ => Err(super::CoreError::TamperDetected),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Environment {
    Development,
    Staging,
    Production,
}

impl Environment {
    pub fn as_u8(self) -> u8 {
        match self {
            Self::Development => 0,
            Self::Staging => 1,
            Self::Production => 2,
        }
    }
}

impl TryFrom<u8> for Environment {
    type Error = super::CoreError;

    fn try_from(value: u8) -> Result<Self, Self::Error> {
        match value {
            0 => Ok(Self::Development),
            1 => Ok(Self::Staging),
            2 => Ok(Self::Production),
            _ => Err(super::CoreError::TamperDetected),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Zeroize)]
pub struct SecretField {
    pub name: String,
    pub value: String,
    pub hidden: bool,
}

#[derive(Debug, Clone)]
pub struct SecretDraft {
    pub id: Option<String>,
    pub title: String,
    pub project: String,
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
    pub project: String,
    pub environment: Environment,
    pub secret_type: SecretType,
    pub expires_at: Option<String>,
    pub created_at: String,
    pub updated_at: String,
    pub deleted_at: Option<String>,
    pub archived_at: Option<String>,
    /// Field names only, never values, so the list can describe a secret.
    pub field_names: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct Secret {
    pub id: String,
    pub title: String,
    pub project: String,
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
    pub project: String,
    pub environment: Environment,
    pub secret_type: SecretType,
    pub fields: Vec<SecretField>,
    pub notes: String,
    pub url: String,
    pub saved_at: String,
}
