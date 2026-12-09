use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{Key, XChaCha20Poly1305, XNonce};
use hkdf::Hkdf;
use rand::rngs::OsRng;
use rand::{Rng, RngCore};
use sha2::Sha256;
use thiserror::Error;
use zeroize::Zeroizing;

pub const KEY_LEN: usize = 32;
pub const NONCE_LEN: usize = 24;
pub const SALT_LEN: usize = 16;
pub const RECOVERY_SECRET_LEN: usize = 20;
pub const RECOVERY_CODE_CHARS: usize = 32;
pub const PASSWORD_AAD: &[u8] = b"lockbox-wrap-v1";
pub const RECOVERY_AAD: &[u8] = b"lockbox-recovery-v1";
pub const DEVICE_AAD: &[u8] = b"lockbox-device-v1";

const RECOVERY_KEK_DOMAIN: &[u8] = b"lockbox-recovery-key-v1";
const BASE32_ALPHABET: &[u8; 32] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";

pub const GENERATED_PASSWORD_MIN_LEN: u32 = 8;
pub const GENERATED_PASSWORD_MAX_LEN: u32 = 64;

const LOWERCASE: &[u8] = b"abcdefghijklmnopqrstuvwxyz";
const UPPERCASE: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ";
const DIGITS: &[u8] = b"0123456789";
const SYMBOLS: &[u8] = b"!@#$%^&*()_+-=[]{}|;:,.<>?";

#[derive(Debug, Clone, Copy)]
pub struct Argon2Config {
    pub memory_kib: u32,
    pub iterations: u32,
    pub parallelism: u32,
}

impl Argon2Config {
    pub const MIN_MEMORY_KIB: u32 = 8 * 1024;
    const MAX_MEMORY_KIB: u32 = 2 * 1024 * 1024;
    const MAX_ITERATIONS: u32 = 10;
    const MAX_PARALLELISM: u32 = 8;

    pub fn is_within_bounds(&self) -> bool {
        (Self::MIN_MEMORY_KIB..=Self::MAX_MEMORY_KIB).contains(&self.memory_kib)
            && (1..=Self::MAX_ITERATIONS).contains(&self.iterations)
            && (1..=Self::MAX_PARALLELISM).contains(&self.parallelism)
    }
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
    #[error("invalid recovery code")]
    InvalidRecoveryCode,
}

pub fn generate_salt() -> [u8; SALT_LEN] {
    let mut salt = [0_u8; SALT_LEN];
    OsRng.fill_bytes(&mut salt);
    salt
}

pub fn generate_vault_key() -> Zeroizing<[u8; KEY_LEN]> {
    random_secret()
}

pub fn generate_recovery_secret() -> Zeroizing<[u8; RECOVERY_SECRET_LEN]> {
    random_secret()
}

pub fn derive_password_key(
    master_password: &str,
    salt: &[u8],
    config: Argon2Config,
) -> Result<Zeroizing<[u8; KEY_LEN]>, CryptoError> {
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
    let mut output = Zeroizing::new([0_u8; KEY_LEN]);
    argon2
        .hash_password_into(master_password.as_bytes(), salt, output.as_mut())
        .map_err(|_| CryptoError::KeyDerivationFailed)?;
    Ok(output)
}

pub fn recovery_kek(secret: &[u8; RECOVERY_SECRET_LEN]) -> Zeroizing<[u8; KEY_LEN]> {
    let hkdf = Hkdf::<Sha256>::new(None, secret);
    let mut output = Zeroizing::new([0_u8; KEY_LEN]);
    hkdf.expand(RECOVERY_KEK_DOMAIN, output.as_mut())
        .expect("32-byte output is within HKDF-SHA256 bounds");
    output
}

pub fn encode_recovery(secret: &[u8; RECOVERY_SECRET_LEN]) -> String {
    let mut code = String::with_capacity(RECOVERY_CODE_CHARS + RECOVERY_CODE_CHARS / 4);
    for chunk in secret.chunks(5) {
        let mut buffer = 0_u64;
        for &byte in chunk {
            buffer = buffer << 8 | u64::from(byte);
        }
        for shift in (0..8).rev() {
            if shift % 4 == 3 && !code.is_empty() {
                code.push('-');
            }
            code.push(BASE32_ALPHABET[((buffer >> (shift * 5)) & 31) as usize] as char);
        }
    }
    code
}

pub fn decode_recovery(input: &str) -> Result<Zeroizing<[u8; RECOVERY_SECRET_LEN]>, CryptoError> {
    let mut cleaned = Zeroizing::new(Vec::with_capacity(RECOVERY_CODE_CHARS));
    for c in input.chars().filter(|c| !c.is_whitespace() && *c != '-') {
        if !c.is_ascii() {
            return Err(CryptoError::InvalidRecoveryCode);
        }
        cleaned.push(c.to_ascii_uppercase() as u8);
    }
    if cleaned.len() != RECOVERY_CODE_CHARS {
        return Err(CryptoError::InvalidRecoveryCode);
    }
    let mut values = Zeroizing::new(Vec::with_capacity(RECOVERY_CODE_CHARS));
    for &byte in cleaned.iter() {
        let index = BASE32_ALPHABET
            .iter()
            .position(|&a| a == byte)
            .ok_or(CryptoError::InvalidRecoveryCode)?;
        values.push(index as u64);
    }
    let mut output = Zeroizing::new([0_u8; RECOVERY_SECRET_LEN]);
    for (block, chunk) in values.chunks(8).enumerate() {
        let mut buffer = 0_u64;
        for &value in chunk {
            buffer = buffer << 5 | value;
        }
        for i in 0..5 {
            output[block * 5 + i] = ((buffer >> ((4 - i) * 8)) & 0xff) as u8;
        }
    }
    Ok(output)
}

pub fn generate_password(length: u32, upper: bool, digits: bool, symbols: bool) -> String {
    let required = enabled_charsets(upper, digits, symbols);
    let pool = required.concat();
    let mut rng = OsRng;
    loop {
        let candidate: Vec<u8> = (0..clamped_password_length(length))
            .map(|_| pool[rng.gen_range(0..pool.len())])
            .collect();
        if required
            .iter()
            .all(|set| candidate.iter().any(|c| set.contains(c)))
        {
            return String::from_utf8(candidate).expect("pool is ascii");
        }
    }
}

pub fn generated_password_entropy_bits(
    length: u32,
    upper: bool,
    digits: bool,
    symbols: bool,
) -> u32 {
    let pool_size: usize = enabled_charsets(upper, digits, symbols)
        .iter()
        .map(|set| set.len())
        .sum();
    (f64::from(clamped_password_length(length)) * (pool_size as f64).log2()) as u32
}

fn clamped_password_length(length: u32) -> u32 {
    length.clamp(GENERATED_PASSWORD_MIN_LEN, GENERATED_PASSWORD_MAX_LEN)
}

fn enabled_charsets(upper: bool, digits: bool, symbols: bool) -> Vec<&'static [u8]> {
    let mut charsets = vec![LOWERCASE];
    if upper {
        charsets.push(UPPERCASE);
    }
    if digits {
        charsets.push(DIGITS);
    }
    if symbols {
        charsets.push(SYMBOLS);
    }
    charsets
}

pub fn wrap_key(
    kek: &[u8; KEY_LEN],
    key: &[u8; KEY_LEN],
    aad: &[u8],
) -> Result<Vec<u8>, CryptoError> {
    encrypt(kek, key, aad)
}

pub fn unwrap_key(
    kek: &[u8; KEY_LEN],
    wrapped: &[u8],
    aad: &[u8],
) -> Result<Zeroizing<[u8; KEY_LEN]>, CryptoError> {
    let decrypted = Zeroizing::new(decrypt(kek, wrapped, aad)?);
    if decrypted.len() != KEY_LEN {
        return Err(CryptoError::InvalidCiphertextFormat);
    }
    let mut key = Zeroizing::new([0_u8; KEY_LEN]);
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

fn random_secret<const N: usize>() -> Zeroizing<[u8; N]> {
    let mut output = Zeroizing::new([0_u8; N]);
    OsRng.fill_bytes(output.as_mut());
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
    fn wrap_unwrap_round_trip() {
        let salt = generate_salt();
        let password_key = derive_password_key("master", &salt, test_kdf()).unwrap();
        let vault_key = generate_vault_key();
        let wrapped = wrap_key(&password_key, &vault_key, PASSWORD_AAD).unwrap();
        let unwrapped = unwrap_key(&password_key, &wrapped, PASSWORD_AAD).unwrap();
        assert_eq!(vault_key, unwrapped);
        assert!(unwrap_key(&password_key, &wrapped, RECOVERY_AAD).is_err());
    }

    #[test]
    fn recovery_code_round_trip() {
        let secret = generate_recovery_secret();
        let code = encode_recovery(&secret);
        assert_eq!(code.len(), 39);
        assert_eq!(code.split('-').count(), 8);
        assert_eq!(decode_recovery(&code).unwrap(), secret);
        assert_eq!(
            decode_recovery(&code.to_lowercase().replace('-', " ")).unwrap(),
            secret
        );
    }

    #[test]
    fn recovery_code_known_vector() {
        let secret = [0_u8; RECOVERY_SECRET_LEN];
        assert_eq!(
            encode_recovery(&secret),
            "AAAA-AAAA-AAAA-AAAA-AAAA-AAAA-AAAA-AAAA"
        );
    }

    #[test]
    fn decode_recovery_rejects_bad_input() {
        assert!(decode_recovery("short").is_err());
        assert!(decode_recovery(&"1".repeat(32)).is_err());
        assert!(decode_recovery(&"A".repeat(31)).is_err());
    }

    proptest::proptest! {
        #[test]
        fn recovery_encode_decode_round_trips(secret in proptest::array::uniform20(proptest::num::u8::ANY)) {
            let code = encode_recovery(&secret);
            proptest::prop_assert_eq!(*decode_recovery(&code).unwrap(), secret);
            let noisy = format!("  {} ", code.to_lowercase().replace('-', " "));
            proptest::prop_assert_eq!(*decode_recovery(&noisy).unwrap(), secret);
        }

        #[test]
        fn recovery_decode_rejects_wrong_length(input in "[A-Z2-7]{0,31}") {
            proptest::prop_assert!(decode_recovery(&input).is_err());
        }

        #[test]
        fn recovery_mutated_char_changes_secret(
            secret in proptest::array::uniform20(proptest::num::u8::ANY),
            position in 0_usize..32,
            replacement in 0_usize..32,
        ) {
            let code = encode_recovery(&secret).replace('-', "");
            let mut chars: Vec<u8> = code.into_bytes();
            let original = chars[position];
            chars[position] = BASE32_ALPHABET[replacement];
            let mutated = String::from_utf8(chars).unwrap();
            let decoded = *decode_recovery(&mutated).unwrap();
            if BASE32_ALPHABET[replacement] == original {
                proptest::prop_assert_eq!(decoded, secret);
            } else {
                proptest::prop_assert_ne!(decoded, secret);
            }
        }
    }

    #[test]
    fn generated_passwords_meet_requirements() {
        let password = generate_password(24, true, true, true);
        assert_eq!(password.len(), 24);
        assert!(password.chars().any(|c| c.is_ascii_lowercase()));
        assert!(password.chars().any(|c| c.is_ascii_uppercase()));
        assert!(password.chars().any(|c| c.is_ascii_digit()));
        assert!(password.chars().any(|c| !c.is_ascii_alphanumeric()));
        assert_ne!(password, generate_password(24, true, true, true));

        let lower_only = generate_password(16, false, false, false);
        assert!(lower_only.chars().all(|c| c.is_ascii_lowercase()));

        assert_eq!(
            generate_password(2, false, false, false).len(),
            GENERATED_PASSWORD_MIN_LEN as usize
        );
        assert_eq!(
            generate_password(500, false, false, false).len(),
            GENERATED_PASSWORD_MAX_LEN as usize
        );
    }

    #[test]
    fn entropy_follows_length_and_enabled_charsets() {
        assert_eq!(
            generated_password_entropy_bits(24, false, false, false),
            112
        );
        assert_eq!(generated_password_entropy_bits(24, true, true, true), 155);
        assert_eq!(
            generated_password_entropy_bits(500, true, true, true),
            generated_password_entropy_bits(GENERATED_PASSWORD_MAX_LEN, true, true, true)
        );
    }

    #[test]
    fn decrypt_rejects_truncated_ciphertext() {
        let key = generate_vault_key();
        let ciphertext = encrypt(&key, b"hello", b"aad").unwrap();
        for len in [0, 1, NONCE_LEN] {
            assert!(matches!(
                decrypt(&key, &ciphertext[..len], b"aad"),
                Err(CryptoError::InvalidCiphertextFormat)
            ));
        }
        assert!(matches!(
            decrypt(&key, &ciphertext[..=NONCE_LEN], b"aad"),
            Err(CryptoError::DecryptionFailed)
        ));
    }

    #[test]
    fn argon2_bounds() {
        let min = Argon2Config::MIN_MEMORY_KIB;
        assert!(Argon2Config::default().is_within_bounds());
        let reject = [
            (min - 1, 3, 1),
            (Argon2Config::MAX_MEMORY_KIB + 1, 3, 1),
            (min, 0, 1),
            (min, 11, 1),
            (min, 3, 0),
            (min, 3, 9),
        ];
        for (memory_kib, iterations, parallelism) in reject {
            let config = Argon2Config {
                memory_kib,
                iterations,
                parallelism,
            };
            assert!(!config.is_within_bounds(), "{config:?}");
        }
    }

    #[test]
    fn recovery_kek_is_deterministic() {
        let secret = generate_recovery_secret();
        assert_eq!(recovery_kek(&secret), recovery_kek(&secret));
        assert_ne!(
            recovery_kek(&secret),
            recovery_kek(&generate_recovery_secret())
        );
    }
}
