use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{Key, XChaCha20Poly1305, XNonce};
use rand::rngs::OsRng;
use rand::RngCore;
use thiserror::Error;

pub const KEY_LEN: usize = 32;
pub const NONCE_LEN: usize = 24;
pub const SALT_LEN: usize = 16;
pub const WRAP_AAD: &[u8] = b"lockbox-wrap-v1";

#[derive(Debug, Clone, Copy)]
pub struct Argon2Config {
    pub memory_kib: u32,
    pub iterations: u32,
    pub parallelism: u32,
}

impl Default for Argon2Config {
    fn default() -> Self {
        Self {
            memory_kib: 131_072,
            iterations: 3,
            parallelism: 1,
        }
    }
}

#[derive(Debug, Error)]
pub enum CryptoError {
    #[error("invalid argon2 parameters")]
    InvalidArgon2Parameters,
    #[error("invalid salt length")]
    InvalidSaltLength,
    #[error("key derivation failed")]
    KeyDerivationFailed,
    #[error("encryption failed")]
    EncryptionFailed,
    #[error("decryption failed")]
    DecryptionFailed,
    #[error("invalid ciphertext format")]
    InvalidCiphertextFormat,
}

pub fn generate_salt() -> [u8; SALT_LEN] {
    random_array()
}

pub fn generate_vault_key() -> [u8; KEY_LEN] {
    random_array()
}

pub fn derive_password_key(
    master_password: &str,
    salt: &[u8],
    config: Argon2Config,
) -> Result<[u8; KEY_LEN], CryptoError> {
    if salt.len() != SALT_LEN {
        return Err(CryptoError::InvalidSaltLength);
    }

    let params = Params::new(
        config.memory_kib,
        config.iterations,
        config.parallelism,
        Some(KEY_LEN),
    )
    .map_err(|_| CryptoError::InvalidArgon2Parameters)?;

    let argon2 = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    let mut output = [0_u8; KEY_LEN];
    argon2
        .hash_password_into(master_password.as_bytes(), salt, &mut output)
        .map_err(|_| CryptoError::KeyDerivationFailed)?;
    Ok(output)
}

pub fn wrap_vault_key(
    password_key: &[u8; KEY_LEN],
    vault_key: &[u8; KEY_LEN],
) -> Result<Vec<u8>, CryptoError> {
    encrypt(password_key, vault_key, WRAP_AAD)
}

pub fn unwrap_vault_key(
    password_key: &[u8; KEY_LEN],
    wrapped_key: &[u8],
) -> Result<[u8; KEY_LEN], CryptoError> {
    let decrypted = decrypt(password_key, wrapped_key, WRAP_AAD)?;
    if decrypted.len() != KEY_LEN {
        return Err(CryptoError::InvalidCiphertextFormat);
    }
    let mut key = [0_u8; KEY_LEN];
    key.copy_from_slice(&decrypted);
    Ok(key)
}

pub fn encrypt(key: &[u8; KEY_LEN], plaintext: &[u8], aad: &[u8]) -> Result<Vec<u8>, CryptoError> {
    let cipher = XChaCha20Poly1305::new(Key::from_slice(key));
    let mut nonce_bytes = [0_u8; NONCE_LEN];
    OsRng.fill_bytes(&mut nonce_bytes);
    let nonce = XNonce::from_slice(&nonce_bytes);
    let ciphertext = cipher
        .encrypt(
            nonce,
            Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| CryptoError::EncryptionFailed)?;
    let mut output = Vec::with_capacity(NONCE_LEN + ciphertext.len());
    output.extend_from_slice(&nonce_bytes);
    output.extend_from_slice(&ciphertext);
    Ok(output)
}

pub fn decrypt(key: &[u8; KEY_LEN], ciphertext: &[u8], aad: &[u8]) -> Result<Vec<u8>, CryptoError> {
    if ciphertext.len() <= NONCE_LEN {
        return Err(CryptoError::InvalidCiphertextFormat);
    }
    let (nonce_bytes, payload) = ciphertext.split_at(NONCE_LEN);
    let cipher = XChaCha20Poly1305::new(Key::from_slice(key));
    cipher
        .decrypt(
            XNonce::from_slice(nonce_bytes),
            Payload { msg: payload, aad },
        )
        .map_err(|_| CryptoError::DecryptionFailed)
}

pub fn aad_for(id: &str, field: &str) -> String {
    format!("secret:{id}:{field}:v1")
}

fn random_array<const N: usize>() -> [u8; N] {
    let mut output = [0_u8; N];
    OsRng.fill_bytes(&mut output);
    output
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_kdf() -> Argon2Config {
        Argon2Config {
            memory_kib: 8,
            iterations: 1,
            parallelism: 1,
        }
    }

    #[test]
    fn encrypt_decrypt_round_trip() {
        let salt = generate_salt();
        let key = derive_password_key("correct horse battery staple", &salt, test_kdf()).unwrap();
        let ciphertext = encrypt(&key, b"hello", b"aad").unwrap();
        let plaintext = decrypt(&key, &ciphertext, b"aad").unwrap();
        assert_eq!(plaintext, b"hello");
    }

    #[test]
    fn decrypt_rejects_wrong_aad() {
        let salt = generate_salt();
        let key = derive_password_key("master", &salt, test_kdf()).unwrap();
        let ciphertext = encrypt(&key, b"hello", b"aad-a").unwrap();
        assert!(decrypt(&key, &ciphertext, b"aad-b").is_err());
    }

    #[test]
    fn wrap_unwrap_vault_key() {
        let salt = generate_salt();
        let password_key = derive_password_key("master", &salt, test_kdf()).unwrap();
        let vault_key = generate_vault_key();
        let wrapped = wrap_vault_key(&password_key, &vault_key).unwrap();
        let unwrapped = unwrap_vault_key(&password_key, &wrapped).unwrap();
        assert_eq!(vault_key, unwrapped);
    }
}
