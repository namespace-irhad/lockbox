use crate::{Environment, Secret, SecretDraft, SecretField, SecretType, VaultService, VERSION_CAP};
use lockbox_crypto::{Argon2Config, KEY_LEN};
use lockbox_store::EncryptedSecretRecord;
use tempfile::{tempdir, TempDir};

pub(crate) const TEST_PASSWORD: &str = "super-secret-password";
pub(crate) const NEXT_PASSWORD: &str = "next-password-long";
pub(crate) const TEST_KEY: [u8; KEY_LEN] = [7; KEY_LEN];

pub(crate) fn test_kdf() -> Argon2Config {
    Argon2Config {
        memory_kib: Argon2Config::MIN_MEMORY_KIB,
        iterations: 1,
        parallelism: 1,
    }
}

pub(crate) fn open_temp() -> (TempDir, VaultService) {
    let dir = tempdir().unwrap();
    let vault = VaultService::open_with_kdf(dir.path().join("vault.db"), test_kdf()).unwrap();
    (dir, vault)
}

pub(crate) fn unlocked_vault() -> (TempDir, VaultService) {
    let (dir, mut vault) = open_temp();
    vault.create(TEST_PASSWORD).unwrap();
    (dir, vault)
}

pub(crate) fn sample_draft() -> SecretDraft {
    SecretDraft {
        id: None,
        title: "Stripe".into(),
        space: "Acme".into(),
        folder: "Work".into(),
        environment: Environment::Production,
        secret_type: SecretType::ApiKey,
        fields: vec![SecretField {
            name: "key".into(),
            value: "sk_live_123".into(),
            hidden: true,
        }],
        notes: String::new(),
        url: String::new(),
        expires_at: None,
    }
}

pub(crate) fn rename(vault: &VaultService, id: &str, title: &str) -> Secret {
    vault
        .save_secret(SecretDraft {
            id: Some(id.into()),
            title: title.into(),
            ..sample_draft()
        })
        .unwrap()
}

pub(crate) fn raw_secret(vault: &VaultService, id: &str) -> EncryptedSecretRecord {
    vault.store.get_secret(id).unwrap().unwrap()
}

pub(crate) fn overwrite_raw(vault: &VaultService, record: &EncryptedSecretRecord) {
    let stored_at = raw_secret(vault, &record.id).updated_at;
    vault
        .store
        .update_secret(record, None, VERSION_CAP, &stored_at)
        .unwrap();
}
