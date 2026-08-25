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
    #[error("secret not found")]
    SecretNotFound,
    #[error("password is too weak")]
    WeakPassword,
    #[error("{0}")]
    InvalidInput(&'static str),
    #[error("data was tampered with")]
    TamperDetected,
    #[error(transparent)]
    Crypto(#[from] CryptoError),
    #[error(transparent)]
    Store(#[from] StoreError),
}

pub type CoreResult<T> = Result<T, CoreError>;
