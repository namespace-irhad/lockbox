use super::payload::{decode_fields, encode_fields};
use super::secret::{Environment, Secret, SecretDraft, SecretSummary, SecretType, DEFAULT_PROJECT};
use super::{CoreError, CoreResult};
use chrono::Utc;
use lockbox_crypto::{
    aad_for, decrypt, derive_password_key, encrypt, generate_salt, generate_vault_key,
    unwrap_vault_key, wrap_vault_key, Argon2Config, CryptoError, KEY_LEN,
};
use lockbox_store::{EncryptedSecretRecord, Store, VaultMetaRecord};
use std::path::{Path, PathBuf};
use uuid::Uuid;
use zeroize::Zeroize;

const MIN_MASTER_PASSWORD_LEN: usize = 8;

#[derive(Debug, Clone)]
pub struct VaultStatus {
    pub initialized: bool,
    pub unlocked: bool,
}

pub struct VaultService {
    vault_path: PathBuf,
    store: Store,
    session: Option<[u8; KEY_LEN]>,
}

impl VaultService {
    pub fn open(path: impl AsRef<Path>) -> CoreResult<Self> {
        let vault_path = path.as_ref().to_path_buf();
        let store = Store::open(&vault_path)?;
        Ok(Self {
            vault_path,
            store,
            session: None,
        })
    }

    pub fn vault_path(&self) -> &Path {
        &self.vault_path
    }

    pub fn status(&self) -> CoreResult<VaultStatus> {
        Ok(VaultStatus {
            initialized: self.store.has_vault_meta()?,
            unlocked: self.session.is_some(),
        })
    }

    pub fn create(&mut self, master_password: &str) -> CoreResult<()> {
        if master_password.chars().count() < MIN_MASTER_PASSWORD_LEN {
            return Err(CoreError::WeakPassword);
        }
        if self.store.has_vault_meta()? {
            return Err(CoreError::AlreadyInitialized);
        }

        let config = kdf_config();
        let salt = generate_salt();
        let mut password_key = derive_password_key(master_password, &salt, config)?;
        let mut vault_key = generate_vault_key();
        let wrapped = wrap_vault_key(&password_key, &vault_key);
        password_key.zeroize();
        let wrapped_vault_key_pw = match wrapped {
            Ok(wrapped) => wrapped,
            Err(err) => {
                vault_key.zeroize();
                return Err(err.into());
            }
        };
        let now = now_iso();
        if let Err(err) = self.store.insert_vault_meta(&VaultMetaRecord {
            salt: salt.to_vec(),
            argon2_memory_kib: config.memory_kib,
            argon2_iterations: config.iterations,
            argon2_parallelism: config.parallelism,
            wrapped_vault_key_pw,
            created_at: now.clone(),
            updated_at: now,
        }) {
            vault_key.zeroize();
            return Err(err.into());
        }
        self.session = Some(vault_key);
        Ok(())
    }

    pub fn unlock(&mut self, master_password: &str) -> CoreResult<()> {
        if master_password.is_empty() {
            return Err(CoreError::InvalidInput("master password cannot be empty"));
        }
        let meta = self
            .store
            .load_vault_meta()?
            .ok_or(CoreError::NotInitialized)?;
        let config = Argon2Config {
            memory_kib: meta.argon2_memory_kib,
            iterations: meta.argon2_iterations,
            parallelism: meta.argon2_parallelism,
        };
        let mut password_key = derive_password_key(master_password, &meta.salt, config)?;
        let vault_key_result =
            unwrap_vault_key(&password_key, &meta.wrapped_vault_key_pw).map_err(|err| {
                if matches!(
                    err,
                    CryptoError::DecryptionFailed | CryptoError::InvalidCiphertextFormat
                ) {
                    CoreError::InvalidPassword
                } else {
                    CoreError::Crypto(err)
                }
            });
        password_key.zeroize();
        self.session = Some(vault_key_result?);
        Ok(())
    }

    pub fn lock(&mut self) {
        if let Some(key) = self.session.as_mut() {
            key.zeroize();
        }
        self.session = None;
    }

    pub fn list_secrets(&self) -> CoreResult<Vec<SecretSummary>> {
        let key = self.require_key()?;
        let mut output = Vec::new();
        for record in self.store.list_secrets()? {
            let title = decrypt_utf8(key, &record.encrypted_title, &record.id, "title")?;
            let project = decrypt_utf8(key, &record.encrypted_project, &record.id, "project")?;
            output.push(SecretSummary {
                id: record.id,
                title,
                project,
                environment: Environment::try_from(record.environment)?,
                secret_type: SecretType::try_from(record.secret_type)?,
                created_at: record.created_at,
                updated_at: record.updated_at,
            });
        }
        Ok(output)
    }

    pub fn get_secret(&self, id: &str) -> CoreResult<Secret> {
        let key = self.require_key()?;
        let record = self
            .store
            .get_secret(id)?
            .ok_or(CoreError::SecretNotFound)?;
        decrypt_secret(key, record)
    }

    pub fn save_secret(&self, draft: SecretDraft) -> CoreResult<Secret> {
        let title = draft.title.trim().to_string();
        if title.is_empty() {
            return Err(CoreError::InvalidInput("secret title cannot be empty"));
        }
        let project = if draft.project.trim().is_empty() {
            DEFAULT_PROJECT.to_string()
        } else {
            draft.project.trim().to_string()
        };

        if let Some(id) = draft.id.clone() {
            self.update_secret(&id, &title, &project, draft)
        } else {
            self.create_secret(&title, &project, draft)
        }
    }

    pub fn delete_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.delete_secret(id)?;
        Ok(())
    }

    fn create_secret(&self, title: &str, project: &str, draft: SecretDraft) -> CoreResult<Secret> {
        let id = Uuid::new_v4().to_string();
        let now = now_iso();
        let content = encode_fields(&draft.fields)?;
        let (encrypted_title, encrypted_project, encrypted_content) =
            self.encrypt_fields(&id, title, project, &content)?;
        let record = EncryptedSecretRecord {
            id: id.clone(),
            encrypted_title,
            encrypted_project,
            environment: draft.environment.as_u8(),
            secret_type: draft.secret_type.as_u8(),
            encrypted_content,
            created_at: now.clone(),
            updated_at: now.clone(),
        };
        self.store.insert_secret(&record)?;
        Ok(Secret {
            id,
            title: title.to_string(),
            project: project.to_string(),
            environment: draft.environment,
            secret_type: draft.secret_type,
            fields: decode_fields(&content)?,
            created_at: now.clone(),
            updated_at: now,
        })
    }

    fn update_secret(
        &self,
        id: &str,
        title: &str,
        project: &str,
        draft: SecretDraft,
    ) -> CoreResult<Secret> {
        let existing = self
            .store
            .get_secret(id)?
            .ok_or(CoreError::SecretNotFound)?;
        let content = encode_fields(&draft.fields)?;
        let (encrypted_title, encrypted_project, encrypted_content) =
            self.encrypt_fields(id, title, project, &content)?;
        let updated_at = now_iso();
        let record = EncryptedSecretRecord {
            id: id.to_string(),
            encrypted_title,
            encrypted_project,
            environment: draft.environment.as_u8(),
            secret_type: draft.secret_type.as_u8(),
            encrypted_content,
            created_at: existing.created_at.clone(),
            updated_at,
        };
        self.store.update_secret(&record)?;
        decrypt_secret(self.require_key()?, record)
    }

    fn encrypt_fields(
        &self,
        id: &str,
        title: &str,
        project: &str,
        content: &str,
    ) -> CoreResult<(Vec<u8>, Vec<u8>, Vec<u8>)> {
        let key = self.require_key()?;
        Ok((
            encrypt(key, title.as_bytes(), aad_for(id, "title").as_bytes())?,
            encrypt(key, project.as_bytes(), aad_for(id, "project").as_bytes())?,
            encrypt(key, content.as_bytes(), aad_for(id, "content").as_bytes())?,
        ))
    }

    fn require_key(&self) -> CoreResult<&[u8; KEY_LEN]> {
        self.session.as_ref().ok_or(CoreError::Locked)
    }
}

impl Drop for VaultService {
    fn drop(&mut self) {
        self.lock();
    }
}

fn decrypt_secret(key: &[u8; KEY_LEN], record: EncryptedSecretRecord) -> CoreResult<Secret> {
    let title = decrypt_utf8(key, &record.encrypted_title, &record.id, "title")?;
    let project = decrypt_utf8(key, &record.encrypted_project, &record.id, "project")?;
    let content = decrypt_utf8(key, &record.encrypted_content, &record.id, "content")?;
    Ok(Secret {
        id: record.id,
        title,
        project,
        environment: Environment::try_from(record.environment)?,
        secret_type: SecretType::try_from(record.secret_type)?,
        fields: decode_fields(&content)?,
        created_at: record.created_at,
        updated_at: record.updated_at,
    })
}

fn decrypt_utf8(
    key: &[u8; KEY_LEN],
    ciphertext: &[u8],
    id: &str,
    field: &str,
) -> CoreResult<String> {
    let bytes = decrypt(key, ciphertext, aad_for(id, field).as_bytes()).map_err(|err| {
        if matches!(
            err,
            CryptoError::DecryptionFailed | CryptoError::InvalidCiphertextFormat
        ) {
            CoreError::TamperDetected
        } else {
            CoreError::Crypto(err)
        }
    })?;
    String::from_utf8(bytes).map_err(|_| CoreError::TamperDetected)
}

fn now_iso() -> String {
    Utc::now().to_rfc3339()
}

fn kdf_config() -> Argon2Config {
    if cfg!(test) {
        Argon2Config {
            memory_kib: 8,
            iterations: 1,
            parallelism: 1,
        }
    } else {
        Argon2Config::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::SecretField;
    use tempfile::tempdir;

    fn open_temp() -> (tempfile::TempDir, VaultService) {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let service = VaultService::open(path).unwrap();
        (dir, service)
    }

    #[test]
    fn create_unlock_and_crud() {
        let (_dir, mut vault) = open_temp();
        assert!(!vault.status().unwrap().initialized);

        vault.create("super-secret-password").unwrap();
        assert!(vault.status().unwrap().initialized);
        assert!(vault.status().unwrap().unlocked);

        vault.lock();
        vault.unlock("wrong-password-xx").unwrap_err();
        vault.unlock("super-secret-password").unwrap();
        assert!(vault.status().unwrap().unlocked);

        let saved = vault
            .save_secret(SecretDraft {
                id: None,
                title: "Stripe".into(),
                project: "Work".into(),
                environment: Environment::Production,
                secret_type: SecretType::ApiKey,
                fields: vec![SecretField {
                    name: "key".into(),
                    value: "sk_live_123".into(),
                    hidden: true,
                }],
            })
            .unwrap();

        let listed = vault.list_secrets().unwrap();
        assert_eq!(listed.len(), 1);
        assert_eq!(listed[0].title, "Stripe");

        let loaded = vault.get_secret(&saved.id).unwrap();
        assert_eq!(loaded.fields[0].value, "sk_live_123");

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                title: "Stripe Live".into(),
                project: "Work".into(),
                environment: Environment::Production,
                secret_type: SecretType::ApiKey,
                fields: loaded.fields.clone(),
            })
            .unwrap();
        assert_eq!(vault.get_secret(&saved.id).unwrap().title, "Stripe Live");

        vault.delete_secret(&saved.id).unwrap();
        assert!(vault.list_secrets().unwrap().is_empty());

        vault.lock();
        assert!(!vault.status().unwrap().unlocked);
        assert!(matches!(
            vault.list_secrets().unwrap_err(),
            CoreError::Locked
        ));
    }

    #[test]
    fn rejects_weak_password() {
        let (_dir, mut vault) = open_temp();
        assert!(matches!(
            vault.create("short").unwrap_err(),
            CoreError::WeakPassword
        ));
    }
}
