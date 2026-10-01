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
    #[error("recovery key is not configured")]
    RecoveryNotConfigured,
    #[error("device key is not configured")]
    DeviceKeyNotConfigured,
    #[error("secret not found")]
    SecretNotFound,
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
    #[error("this vault was created by a newer version of Lockbox")]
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
            StoreError::InvalidState(reason) => Self::InvalidState(reason),
            StoreError::UnsupportedVersion(_) => Self::UnsupportedVersion,
            StoreError::Corrupt => Self::TamperDetected,
            other => Self::Store(other),
        }
    }
}

pub type CoreResult<T> = Result<T, CoreError>;
