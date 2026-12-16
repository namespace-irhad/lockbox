uniffi::setup_scaffolding!("lockbox");

use lockbox_core::{
    CoreError, Environment, Secret, SecretDraft, SecretField, SecretSummary, SecretType,
    SecretVersion, VaultService, VaultStatus,
};
use parking_lot::Mutex;
use std::fmt;
use std::path::Path;
use std::sync::Arc;
use zeroize::Zeroizing;

#[uniffi::remote(Enum)]
pub enum SecretType {
    ApiKey,
    Token,
    SshKey,
    EnvFile,
    SecureItem,
}

#[uniffi::remote(Enum)]
pub enum Environment {
    Development,
    Staging,
    Production,
    None,
}

#[uniffi::remote(Record)]
pub struct SecretField {
    pub name: String,
    pub value: String,
    pub hidden: bool,
}

#[uniffi::remote(Record)]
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

#[uniffi::remote(Record)]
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

#[uniffi::remote(Record)]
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

#[uniffi::remote(Record)]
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

#[uniffi::remote(Record)]
pub struct VaultStatus {
    pub initialized: bool,
    pub unlocked: bool,
    pub has_recovery: bool,
    pub has_device_key: bool,
}

#[derive(uniffi::Record)]
pub struct VaultLimits {
    pub min_master_password_length: u32,
    pub version_cap: u32,
    pub trash_retention_days: u32,
    pub recovery_code_length: u32,
    pub generated_password_min_length: u32,
    pub generated_password_max_length: u32,
    pub default_folder: String,
    pub default_space: String,
    pub default_spaces: Vec<String>,
}

#[derive(Debug, uniffi::Error)]
pub enum VaultError {
    AlreadyInitialized,
    NotInitialized,
    Locked,
    InvalidPassword,
    InvalidRecoveryCode,
    InvalidDeviceKey,
    RecoveryNotConfigured,
    DeviceKeyNotConfigured,
    SecretNotFound,
    Conflict,
    WeakPassword,
    InvalidInput { reason: String },
    InvalidState { reason: String },
    TamperDetected,
    VaultInUse,
    UnsupportedVersion,
    Internal { reason: String },
}

impl fmt::Display for VaultError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Debug::fmt(self, f)
    }
}

impl std::error::Error for VaultError {}

impl From<CoreError> for VaultError {
    fn from(err: CoreError) -> Self {
        match err {
            CoreError::AlreadyInitialized => Self::AlreadyInitialized,
            CoreError::NotInitialized => Self::NotInitialized,
            CoreError::Locked => Self::Locked,
            CoreError::InvalidPassword => Self::InvalidPassword,
            CoreError::InvalidRecoveryCode => Self::InvalidRecoveryCode,
            CoreError::InvalidDeviceKey => Self::InvalidDeviceKey,
            CoreError::RecoveryNotConfigured => Self::RecoveryNotConfigured,
            CoreError::DeviceKeyNotConfigured => Self::DeviceKeyNotConfigured,
            CoreError::SecretNotFound => Self::SecretNotFound,
            CoreError::Conflict => Self::Conflict,
            CoreError::WeakPassword => Self::WeakPassword,
            CoreError::InvalidInput(reason) => Self::InvalidInput {
                reason: reason.to_string(),
            },
            CoreError::InvalidState(reason) => Self::InvalidState {
                reason: reason.to_string(),
            },
            CoreError::TamperDetected => Self::TamperDetected,
            CoreError::VaultInUse => Self::VaultInUse,
            CoreError::UnsupportedVersion => Self::UnsupportedVersion,
            CoreError::Crypto(_) | CoreError::Store(_) => Self::Internal {
                reason: err.to_string(),
            },
        }
    }
}

#[uniffi::export]
pub fn vault_limits() -> VaultLimits {
    VaultLimits {
        min_master_password_length: lockbox_core::MIN_MASTER_PASSWORD_LEN,
        version_cap: lockbox_core::VERSION_CAP,
        trash_retention_days: lockbox_core::TRASH_RETENTION_DAYS,
        recovery_code_length: lockbox_crypto::RECOVERY_CODE_CHARS as u32,
        generated_password_min_length: lockbox_crypto::GENERATED_PASSWORD_MIN_LEN,
        generated_password_max_length: lockbox_crypto::GENERATED_PASSWORD_MAX_LEN,
        default_folder: lockbox_core::DEFAULT_FOLDER.to_string(),
        default_space: lockbox_core::DEFAULT_SPACE.to_string(),
        default_spaces: lockbox_core::DEFAULT_SPACES.map(String::from).to_vec(),
    }
}

#[uniffi::export]
pub fn generate_password(length: u32, upper: bool, digits: bool, symbols: bool) -> String {
    lockbox_crypto::generate_password(length, upper, digits, symbols)
}

#[uniffi::export]
pub fn generated_password_entropy_bits(
    length: u32,
    upper: bool,
    digits: bool,
    symbols: bool,
) -> u32 {
    lockbox_crypto::generated_password_entropy_bits(length, upper, digits, symbols)
}

#[uniffi::export]
pub fn validate_backup(path: String) -> Result<(), VaultError> {
    Ok(VaultService::validate_backup(path)?)
}

#[derive(uniffi::Object)]
pub struct Vault {
    service: Mutex<VaultService>,
}

#[uniffi::export]
impl Vault {
    #[uniffi::constructor]
    pub fn open(path: String) -> Result<Arc<Self>, VaultError> {
        Ok(Arc::new(Self {
            service: Mutex::new(VaultService::open(path)?),
        }))
    }

    #[uniffi::constructor]
    pub fn restore(
        path: String,
        backup: String,
        set_aside: String,
    ) -> Result<Arc<Self>, VaultError> {
        Ok(Arc::new(Self {
            service: Mutex::new(VaultService::restore(
                Path::new(&path),
                Path::new(&backup),
                Path::new(&set_aside),
            )?),
        }))
    }

    pub fn status(&self) -> Result<VaultStatus, VaultError> {
        Ok(self.service.lock().status()?)
    }

    pub fn create(&self, password: String) -> Result<(), VaultError> {
        let password = Zeroizing::new(password);
        Ok(self.service.lock().create(&password)?)
    }

    pub fn unlock(&self, password: String) -> Result<(), VaultError> {
        let password = Zeroizing::new(password);
        Ok(self.service.lock().unlock(&password)?)
    }

    pub fn unlock_with_recovery(&self, code: String) -> Result<(), VaultError> {
        let code = Zeroizing::new(code);
        Ok(self.service.lock().unlock_with_recovery(&code)?)
    }

    pub fn unlock_with_device_key(&self, device_key: Vec<u8>) -> Result<(), VaultError> {
        let device_key = Zeroizing::new(device_key);
        Ok(self.service.lock().unlock_with_device_key(&device_key)?)
    }

    pub fn lock(&self) {
        self.service.lock().lock();
    }

    pub fn generate_recovery_code(&self) -> Result<String, VaultError> {
        Ok(self.service.lock().generate_recovery_code()?)
    }

    pub fn replace_recovery_code(&self, password: String) -> Result<String, VaultError> {
        let password = Zeroizing::new(password);
        Ok(self.service.lock().replace_recovery_code(&password)?)
    }

    pub fn enroll_device_key(&self, device_key: Vec<u8>) -> Result<(), VaultError> {
        let device_key = Zeroizing::new(device_key);
        Ok(self.service.lock().enroll_device_key(&device_key)?)
    }

    pub fn disable_device_key(&self) -> Result<(), VaultError> {
        Ok(self.service.lock().disable_device_key()?)
    }

    pub fn change_password(&self, current: String, new: String) -> Result<(), VaultError> {
        let current = Zeroizing::new(current);
        let new = Zeroizing::new(new);
        Ok(self.service.lock().change_password(&current, &new)?)
    }

    pub fn reset_password(&self, new: String) -> Result<(), VaultError> {
        let new = Zeroizing::new(new);
        Ok(self.service.lock().reset_password(&new)?)
    }

    pub fn export_backup(&self, destination: String) -> Result<(), VaultError> {
        Ok(self.service.lock().export_backup(destination)?)
    }

    pub fn list_secrets(&self) -> Result<Vec<SecretSummary>, VaultError> {
        Ok(self.service.lock().list_secrets()?)
    }

    pub fn list_trashed(&self) -> Result<Vec<SecretSummary>, VaultError> {
        Ok(self.service.lock().list_trashed()?)
    }

    pub fn list_archived(&self) -> Result<Vec<SecretSummary>, VaultError> {
        Ok(self.service.lock().list_archived()?)
    }

    pub fn search_secrets(&self, query: String) -> Result<Vec<String>, VaultError> {
        Ok(self.service.lock().search_secrets(&query)?)
    }

    pub fn get_secret(&self, id: String) -> Result<Secret, VaultError> {
        Ok(self.service.lock().get_secret(&id)?)
    }

    pub fn save_secret(&self, draft: SecretDraft) -> Result<Secret, VaultError> {
        Ok(self.service.lock().save_secret(draft)?)
    }

    pub fn save_secret_if_unchanged(
        &self,
        draft: SecretDraft,
        expected_updated_at: String,
    ) -> Result<Secret, VaultError> {
        Ok(self
            .service
            .lock()
            .save_secret_if_unchanged(draft, &expected_updated_at)?)
    }

    pub fn ui_state(&self) -> Result<String, VaultError> {
        Ok(self.service.lock().ui_state()?)
    }

    pub fn set_ui_state(&self, state: String) -> Result<(), VaultError> {
        Ok(self.service.lock().set_ui_state(&state)?)
    }

    pub fn trash_secret(&self, id: String) -> Result<(), VaultError> {
        Ok(self.service.lock().trash_secret(&id)?)
    }

    pub fn trash_secret_if_unchanged(
        &self,
        id: String,
        expected_updated_at: String,
    ) -> Result<(), VaultError> {
        Ok(self
            .service
            .lock()
            .trash_secret_if_unchanged(&id, &expected_updated_at)?)
    }

    pub fn restore_secret(&self, id: String) -> Result<(), VaultError> {
        Ok(self.service.lock().restore_secret(&id)?)
    }

    pub fn purge_secret(&self, id: String) -> Result<(), VaultError> {
        Ok(self.service.lock().purge_secret(&id)?)
    }

    pub fn purge_trashed(&self, ids: Vec<String>) -> Result<(), VaultError> {
        Ok(self.service.lock().purge_trashed(&ids)?)
    }

    pub fn empty_trash(&self) -> Result<(), VaultError> {
        Ok(self.service.lock().empty_trash()?)
    }

    pub fn move_secrets(
        &self,
        ids: Vec<String>,
        space: Option<String>,
        folder: Option<String>,
    ) -> Result<(), VaultError> {
        Ok(self
            .service
            .lock()
            .move_secrets(&ids, space.as_deref(), folder.as_deref())?)
    }

    pub fn rename_space(&self, old: String, new: String) -> Result<(), VaultError> {
        Ok(self.service.lock().rename_space(&old, &new)?)
    }

    pub fn rename_folder(
        &self,
        space: Option<String>,
        old: String,
        new: String,
    ) -> Result<(), VaultError> {
        Ok(self
            .service
            .lock()
            .rename_folder(space.as_deref(), &old, &new)?)
    }

    pub fn archive_secret(&self, id: String) -> Result<(), VaultError> {
        Ok(self.service.lock().archive_secret(&id)?)
    }

    pub fn unarchive_secret(&self, id: String) -> Result<(), VaultError> {
        Ok(self.service.lock().unarchive_secret(&id)?)
    }

    pub fn list_versions(&self, id: String) -> Result<Vec<SecretVersion>, VaultError> {
        Ok(self.service.lock().list_versions(&id)?)
    }

    pub fn restore_version(&self, id: String, version: u32) -> Result<Secret, VaultError> {
        Ok(self.service.lock().restore_version(&id, version)?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use lockbox_core::CoreError;

    #[test]
    fn core_errors_keep_their_meaning_across_the_ffi() {
        let cases = [
            (CoreError::AlreadyInitialized, "AlreadyInitialized"),
            (CoreError::NotInitialized, "NotInitialized"),
            (CoreError::Locked, "Locked"),
            (CoreError::InvalidPassword, "InvalidPassword"),
            (CoreError::InvalidRecoveryCode, "InvalidRecoveryCode"),
            (CoreError::InvalidDeviceKey, "InvalidDeviceKey"),
            (CoreError::RecoveryNotConfigured, "RecoveryNotConfigured"),
            (CoreError::DeviceKeyNotConfigured, "DeviceKeyNotConfigured"),
            (CoreError::SecretNotFound, "SecretNotFound"),
            (CoreError::Conflict, "Conflict"),
            (CoreError::WeakPassword, "WeakPassword"),
            (
                CoreError::InvalidInput("why"),
                "InvalidInput { reason: \"why\" }",
            ),
            (
                CoreError::InvalidState("why"),
                "InvalidState { reason: \"why\" }",
            ),
            (CoreError::TamperDetected, "TamperDetected"),
            (CoreError::VaultInUse, "VaultInUse"),
            (CoreError::UnsupportedVersion, "UnsupportedVersion"),
            (
                CoreError::Crypto(lockbox_crypto::CryptoError::EncryptionFailed),
                "Internal { reason: \"encryption failed\" }",
            ),
        ];
        for (core, expected) in cases {
            assert_eq!(VaultError::from(core).to_string(), expected);
        }
    }

    #[test]
    fn limits_come_from_the_core() {
        let limits = vault_limits();
        assert_eq!(
            limits.min_master_password_length,
            lockbox_core::MIN_MASTER_PASSWORD_LEN
        );
        assert_eq!(limits.version_cap, lockbox_core::VERSION_CAP);
        assert_eq!(
            limits.trash_retention_days,
            lockbox_core::TRASH_RETENTION_DAYS
        );
        assert_eq!(
            limits.recovery_code_length as usize,
            lockbox_crypto::RECOVERY_CODE_CHARS
        );
        assert_eq!(
            limits.generated_password_min_length,
            lockbox_crypto::GENERATED_PASSWORD_MIN_LEN
        );
        assert_eq!(
            limits.generated_password_max_length,
            lockbox_crypto::GENERATED_PASSWORD_MAX_LEN
        );
        assert_eq!(limits.default_folder, lockbox_core::DEFAULT_FOLDER);
        assert_eq!(limits.default_space, lockbox_core::DEFAULT_SPACE);
        assert_eq!(limits.default_spaces, ["Personal", "Work"]);
    }
}
