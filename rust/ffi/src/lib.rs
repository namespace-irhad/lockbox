uniffi::setup_scaffolding!("lockbox");

#[uniffi::export]
pub fn generate_password(length: u32, upper: bool, digits: bool, symbols: bool) -> String {
    lockbox_crypto::generate_password(length, upper, digits, symbols)
}

use lockbox_core::{
    CoreError, Environment as CoreEnvironment, Secret as CoreSecret, SecretDraft as CoreDraft,
    SecretField as CoreField, SecretSummary as CoreSummary, SecretType as CoreType,
    SecretVersion as CoreVersion, VaultService, VaultStatus as CoreStatus,
};
use parking_lot::Mutex;
use std::sync::Arc;
use thiserror::Error;
use zeroize::Zeroizing;

#[derive(Debug, Clone, uniffi::Enum)]
pub enum SecretType {
    ApiKey,
    Token,
    SshKey,
    EnvFile,
    SecureItem,
}

impl From<CoreType> for SecretType {
    fn from(value: CoreType) -> Self {
        match value {
            CoreType::ApiKey => Self::ApiKey,
            CoreType::Token => Self::Token,
            CoreType::SshKey => Self::SshKey,
            CoreType::EnvFile => Self::EnvFile,
            CoreType::SecureItem => Self::SecureItem,
        }
    }
}

impl From<SecretType> for CoreType {
    fn from(value: SecretType) -> Self {
        match value {
            SecretType::ApiKey => Self::ApiKey,
            SecretType::Token => Self::Token,
            SecretType::SshKey => Self::SshKey,
            SecretType::EnvFile => Self::EnvFile,
            SecretType::SecureItem => Self::SecureItem,
        }
    }
}

#[derive(Debug, Clone, uniffi::Enum)]
pub enum Environment {
    Development,
    Staging,
    Production,
}

impl From<CoreEnvironment> for Environment {
    fn from(value: CoreEnvironment) -> Self {
        match value {
            CoreEnvironment::Development => Self::Development,
            CoreEnvironment::Staging => Self::Staging,
            CoreEnvironment::Production => Self::Production,
        }
    }
}

impl From<Environment> for CoreEnvironment {
    fn from(value: Environment) -> Self {
        match value {
            Environment::Development => Self::Development,
            Environment::Staging => Self::Staging,
            Environment::Production => Self::Production,
        }
    }
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct SecretField {
    pub name: String,
    pub value: String,
    pub hidden: bool,
}

impl From<CoreField> for SecretField {
    fn from(value: CoreField) -> Self {
        Self {
            name: value.name,
            value: value.value,
            hidden: value.hidden,
        }
    }
}

impl From<SecretField> for CoreField {
    fn from(value: SecretField) -> Self {
        Self {
            name: value.name,
            value: value.value,
            hidden: value.hidden,
        }
    }
}

#[derive(Debug, Clone, uniffi::Record)]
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

#[derive(Debug, Clone, uniffi::Record)]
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
}

impl From<CoreSummary> for SecretSummary {
    fn from(value: CoreSummary) -> Self {
        Self {
            id: value.id,
            title: value.title,
            project: value.project,
            environment: value.environment.into(),
            secret_type: value.secret_type.into(),
            expires_at: value.expires_at,
            created_at: value.created_at,
            updated_at: value.updated_at,
            deleted_at: value.deleted_at,
            archived_at: value.archived_at,
        }
    }
}

#[derive(Debug, Clone, uniffi::Record)]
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

impl From<CoreSecret> for Secret {
    fn from(value: CoreSecret) -> Self {
        Self {
            id: value.id,
            title: value.title,
            project: value.project,
            environment: value.environment.into(),
            secret_type: value.secret_type.into(),
            fields: value.fields.into_iter().map(Into::into).collect(),
            notes: value.notes,
            url: value.url,
            expires_at: value.expires_at,
            created_at: value.created_at,
            updated_at: value.updated_at,
            deleted_at: value.deleted_at,
            archived_at: value.archived_at,
        }
    }
}

#[derive(Debug, Clone, uniffi::Record)]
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

impl From<CoreVersion> for SecretVersion {
    fn from(value: CoreVersion) -> Self {
        Self {
            version: value.version,
            title: value.title,
            project: value.project,
            environment: value.environment.into(),
            secret_type: value.secret_type.into(),
            fields: value.fields.into_iter().map(Into::into).collect(),
            notes: value.notes,
            url: value.url,
            saved_at: value.saved_at,
        }
    }
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct VaultStatus {
    pub initialized: bool,
    pub unlocked: bool,
    pub has_recovery: bool,
    pub has_device_key: bool,
}

impl From<CoreStatus> for VaultStatus {
    fn from(value: CoreStatus) -> Self {
        Self {
            initialized: value.initialized,
            unlocked: value.unlocked,
            has_recovery: value.has_recovery,
            has_device_key: value.has_device_key,
        }
    }
}

#[derive(Debug, Error, uniffi::Error)]
pub enum VaultError {
    #[error("vault already initialized")]
    AlreadyInitialized,
    #[error("vault is not initialized")]
    NotInitialized,
    #[error("vault is locked")]
    Locked,
    #[error("invalid master password")]
    InvalidPassword,
    #[error("invalid recovery code")]
    InvalidRecoveryCode,
    #[error("recovery key is not configured")]
    RecoveryNotConfigured,
    #[error("device key is not configured")]
    DeviceKeyNotConfigured,
    #[error("secret not found")]
    SecretNotFound,
    #[error("password is too weak")]
    WeakPassword,
    #[error("{reason}")]
    InvalidInput { reason: String },
    #[error("data was tampered with")]
    TamperDetected,
    #[error("{reason}")]
    Internal { reason: String },
}

impl From<CoreError> for VaultError {
    fn from(value: CoreError) -> Self {
        match value {
            CoreError::AlreadyInitialized => Self::AlreadyInitialized,
            CoreError::NotInitialized => Self::NotInitialized,
            CoreError::Locked => Self::Locked,
            CoreError::InvalidPassword => Self::InvalidPassword,
            CoreError::InvalidRecoveryCode => Self::InvalidRecoveryCode,
            CoreError::RecoveryNotConfigured => Self::RecoveryNotConfigured,
            CoreError::DeviceKeyNotConfigured => Self::DeviceKeyNotConfigured,
            CoreError::SecretNotFound => Self::SecretNotFound,
            CoreError::WeakPassword => Self::WeakPassword,
            CoreError::InvalidInput(reason) => Self::InvalidInput {
                reason: reason.to_string(),
            },
            CoreError::TamperDetected => Self::TamperDetected,
            CoreError::VaultInUse => Self::Internal {
                reason: "The vault is already open in another Lockbox instance.".to_string(),
            },
            CoreError::Crypto(_) => Self::Internal {
                reason: "An internal cryptography error occurred.".to_string(),
            },
            CoreError::Store(_) => Self::Internal {
                reason: "The vault storage could not be accessed.".to_string(),
            },
        }
    }
}

#[derive(uniffi::Object)]
pub struct Vault {
    inner: Mutex<VaultService>,
}

#[uniffi::export]
impl Vault {
    #[uniffi::constructor]
    pub fn open(path: String) -> Result<Arc<Self>, VaultError> {
        let service = VaultService::open(path).map_err(VaultError::from)?;
        Ok(Arc::new(Self {
            inner: Mutex::new(service),
        }))
    }

    pub fn status(&self) -> Result<VaultStatus, VaultError> {
        Ok(self.inner.lock().status().map_err(VaultError::from)?.into())
    }

    pub fn create(&self, password: String) -> Result<(), VaultError> {
        let password = Zeroizing::new(password);
        self.inner
            .lock()
            .create(&password)
            .map_err(VaultError::from)
    }

    pub fn unlock(&self, password: String) -> Result<(), VaultError> {
        let password = Zeroizing::new(password);
        self.inner
            .lock()
            .unlock(&password)
            .map_err(VaultError::from)
    }

    pub fn lock(&self) {
        self.inner.lock().lock();
    }

    pub fn unlock_with_recovery(&self, code: String) -> Result<(), VaultError> {
        let code = Zeroizing::new(code);
        self.inner
            .lock()
            .unlock_with_recovery(&code)
            .map_err(VaultError::from)
    }

    pub fn unlock_with_device_key(&self, device_key: Vec<u8>) -> Result<(), VaultError> {
        let device_key = Zeroizing::new(device_key);
        self.inner
            .lock()
            .unlock_with_device_key(&device_key)
            .map_err(VaultError::from)
    }

    pub fn export_backup(&self, destination: String) -> Result<(), VaultError> {
        self.inner
            .lock()
            .export_backup(&destination)
            .map_err(VaultError::from)
    }

    pub fn generate_recovery_code(&self) -> Result<String, VaultError> {
        self.inner
            .lock()
            .generate_recovery_code()
            .map_err(VaultError::from)
    }

    pub fn enroll_device_key(&self, device_key: Vec<u8>) -> Result<(), VaultError> {
        let device_key = Zeroizing::new(device_key);
        self.inner
            .lock()
            .enroll_device_key(&device_key)
            .map_err(VaultError::from)
    }

    pub fn disable_device_key(&self) -> Result<(), VaultError> {
        self.inner
            .lock()
            .disable_device_key()
            .map_err(VaultError::from)
    }

    pub fn change_password(&self, current: String, new: String) -> Result<(), VaultError> {
        let current = Zeroizing::new(current);
        let new = Zeroizing::new(new);
        self.inner
            .lock()
            .change_password(&current, &new)
            .map_err(VaultError::from)
    }

    pub fn reset_password(&self, new: String) -> Result<(), VaultError> {
        let new = Zeroizing::new(new);
        self.inner
            .lock()
            .reset_password(&new)
            .map_err(VaultError::from)
    }

    pub fn list_secrets(&self) -> Result<Vec<SecretSummary>, VaultError> {
        Ok(self
            .inner
            .lock()
            .list_secrets()
            .map_err(VaultError::from)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn get_secret(&self, id: String) -> Result<Secret, VaultError> {
        Ok(self
            .inner
            .lock()
            .get_secret(&id)
            .map_err(VaultError::from)?
            .into())
    }

    pub fn save_secret(&self, draft: SecretDraft) -> Result<Secret, VaultError> {
        let core_draft = CoreDraft {
            id: draft.id,
            title: draft.title,
            project: draft.project,
            environment: draft.environment.into(),
            secret_type: draft.secret_type.into(),
            fields: draft.fields.into_iter().map(Into::into).collect(),
            notes: draft.notes,
            url: draft.url,
            expires_at: draft.expires_at,
        };
        Ok(self
            .inner
            .lock()
            .save_secret(core_draft)
            .map_err(VaultError::from)?
            .into())
    }

    pub fn delete_secret(&self, id: String) -> Result<(), VaultError> {
        self.inner
            .lock()
            .delete_secret(&id)
            .map_err(VaultError::from)
    }

    pub fn list_trash(&self) -> Result<Vec<SecretSummary>, VaultError> {
        Ok(self
            .inner
            .lock()
            .list_trash()
            .map_err(VaultError::from)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn restore_secret(&self, id: String) -> Result<(), VaultError> {
        self.inner
            .lock()
            .restore_secret(&id)
            .map_err(VaultError::from)
    }

    pub fn list_archive(&self) -> Result<Vec<SecretSummary>, VaultError> {
        Ok(self
            .inner
            .lock()
            .list_archive()
            .map_err(VaultError::from)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn archive_secret(&self, id: String) -> Result<(), VaultError> {
        self.inner
            .lock()
            .archive_secret(&id)
            .map_err(VaultError::from)
    }

    pub fn unarchive_secret(&self, id: String) -> Result<(), VaultError> {
        self.inner
            .lock()
            .unarchive_secret(&id)
            .map_err(VaultError::from)
    }

    pub fn delete_forever(&self, id: String) -> Result<(), VaultError> {
        self.inner
            .lock()
            .delete_forever(&id)
            .map_err(VaultError::from)
    }

    pub fn empty_trash(&self) -> Result<u32, VaultError> {
        self.inner.lock().empty_trash().map_err(VaultError::from)
    }

    pub fn list_versions(&self, id: String) -> Result<Vec<SecretVersion>, VaultError> {
        Ok(self
            .inner
            .lock()
            .list_versions(&id)
            .map_err(VaultError::from)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn restore_version(&self, id: String, version: u32) -> Result<Secret, VaultError> {
        Ok(self
            .inner
            .lock()
            .restore_version(&id, version)
            .map_err(VaultError::from)?
            .into())
    }
}
