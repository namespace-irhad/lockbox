use lockbox_crypto::CryptoError;
use lockbox_store::StoreError;
use thiserror::Error;

#[derive(Debug, Error)]
pub enum CoreError {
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
    #[error("invalid device key")]
    InvalidDeviceKey,
    #[error("recovery key is not configured")]
    RecoveryNotConfigured,
    #[error("device key is not configured")]
    DeviceKeyNotConfigured,
    #[error("secret not found")]
    SecretNotFound,
    #[error("the secret changed since it was read")]
    Conflict,
    #[error("password is too weak")]
    WeakPassword,
    #[error("{0}")]
    InvalidInput(&'static str),
    #[error("data was tampered with")]
    TamperDetected,
    #[error("{0}")]
    InvalidState(&'static str),
    #[error("the vault is already open in another Lockbox instance")]
    VaultInUse,
    #[error("this vault's format is not supported by this version of Lockbox")]
    UnsupportedVersion,
    #[error(transparent)]
    Crypto(#[from] CryptoError),
    #[error(transparent)]
    Store(StoreError),
}

impl From<StoreError> for CoreError {
    fn from(err: StoreError) -> Self {
        match err {
            StoreError::AlreadyOpen => Self::VaultInUse,
            StoreError::SecretNotFound => Self::SecretNotFound,
            StoreError::Conflict => Self::Conflict,
            StoreError::InvalidState(reason) => Self::InvalidState(reason),
            StoreError::UnsupportedVersion(_) => Self::UnsupportedVersion,
            StoreError::Corrupt => Self::TamperDetected,
            other => Self::Store(other),
        }
    }
}

pub type CoreResult<T> = Result<T, CoreError>;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn store_errors_map_to_their_core_meaning() {
        assert!(matches!(
            CoreError::from(StoreError::AlreadyOpen),
            CoreError::VaultInUse
        ));
        assert!(matches!(
            CoreError::from(StoreError::SecretNotFound),
            CoreError::SecretNotFound
        ));
        assert!(matches!(
            CoreError::from(StoreError::Conflict),
            CoreError::Conflict
        ));
        assert!(matches!(
            CoreError::from(StoreError::InvalidState("reason")),
            CoreError::InvalidState("reason")
        ));
        assert!(matches!(
            CoreError::from(StoreError::UnsupportedVersion(3)),
            CoreError::UnsupportedVersion
        ));
        assert!(matches!(
            CoreError::from(StoreError::Corrupt),
            CoreError::TamperDetected
        ));
        assert!(matches!(
            CoreError::from(StoreError::VaultMetaMissing),
            CoreError::Store(StoreError::VaultMetaMissing)
        ));
    }
}
