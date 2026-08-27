use super::payload::{decode_fields, encode_fields};
use super::secret::{
    Environment, Secret, SecretDraft, SecretSummary, SecretType, SecretVersion, DEFAULT_PROJECT,
};
use super::{CoreError, CoreResult};
use chrono::Utc;
use lockbox_crypto::{
    aad_for, aad_for_version, decode_recovery, decrypt, derive_password_key, encode_recovery,
    encrypt, generate_recovery_secret, generate_salt, generate_vault_key, recovery_kek, unwrap_key,
    wrap_key, Argon2Config, CryptoError, DEVICE_AAD, KEY_LEN, RECOVERY_AAD, WRAP_AAD,
};
use lockbox_store::{EncryptedSecretRecord, EncryptedVersionRecord, Store, VaultMetaRecord};
use std::path::Path;
use uuid::Uuid;
use zeroize::{Zeroize, Zeroizing};

const MIN_MASTER_PASSWORD_LEN: usize = 15;
const VERSION_CAP: u32 = 10;
const TRASH_RETENTION_DAYS: i64 = 30;

#[derive(Debug, Clone)]
pub struct VaultStatus {
    pub initialized: bool,
    pub unlocked: bool,
    pub has_recovery: bool,
    pub has_device_key: bool,
}

pub struct VaultService {
    store: Store,
    session: Option<[u8; KEY_LEN]>,
    kdf: Argon2Config,
}

impl VaultService {
    pub fn open(path: impl AsRef<Path>) -> CoreResult<Self> {
        Self::open_with_kdf(path, Argon2Config::default())
    }

    pub fn open_with_kdf(path: impl AsRef<Path>, kdf: Argon2Config) -> CoreResult<Self> {
        let store = Store::open(path.as_ref())?;
        Ok(Self {
            store,
            session: None,
            kdf,
        })
    }

    pub fn status(&self) -> CoreResult<VaultStatus> {
        let flags = self.store.wrap_flags()?;
        Ok(VaultStatus {
            initialized: flags.initialized,
            unlocked: self.session.is_some(),
            has_recovery: flags.has_recovery,
            has_device_key: flags.has_device,
        })
    }

    pub fn create(&mut self, master_password: &str) -> CoreResult<()> {
        if master_password.chars().count() < MIN_MASTER_PASSWORD_LEN {
            return Err(CoreError::WeakPassword);
        }
        if self.store.has_vault_meta()? {
            return Err(CoreError::AlreadyInitialized);
        }

        let config = self.kdf;
        let salt = generate_salt();
        let password_key = Zeroizing::new(derive_password_key(master_password, &salt, config)?);
        let vault_key = Zeroizing::new(generate_vault_key());
        let wrapped_vault_key_pw = wrap_key(&password_key, &vault_key, WRAP_AAD)?;
        let now = now_iso();
        self.store.insert_vault_meta(&VaultMetaRecord {
            salt: salt.to_vec(),
            argon2_memory_kib: config.memory_kib,
            argon2_iterations: config.iterations,
            argon2_parallelism: config.parallelism,
            wrapped_vault_key_pw,
            wrapped_vault_key_recovery: None,
            wrapped_vault_key_device: None,
            created_at: now.clone(),
            updated_at: now,
        })?;
        self.set_session(*vault_key);
        Ok(())
    }

    pub fn unlock(&mut self, master_password: &str) -> CoreResult<()> {
        if master_password.is_empty() {
            return Err(CoreError::InvalidInput("master password cannot be empty"));
        }
        let meta = self.require_meta()?;
        let vault_key = Zeroizing::new(self.unwrap_with_password(master_password, &meta)?);
        self.set_session(*vault_key);
        let _ = self.purge_expired_trash();
        Ok(())
    }

    pub fn unlock_with_recovery(&mut self, code: &str) -> CoreResult<()> {
        let secret =
            Zeroizing::new(decode_recovery(code).map_err(|_| CoreError::InvalidRecoveryCode)?);
        let meta = self.require_meta()?;
        let wrap = meta
            .wrapped_vault_key_recovery
            .as_deref()
            .ok_or(CoreError::RecoveryNotConfigured)?;
        let kek = Zeroizing::new(recovery_kek(&secret));
        let vault_key = Zeroizing::new(
            unwrap_key(&kek, wrap, RECOVERY_AAD).map_err(|_| CoreError::InvalidRecoveryCode)?,
        );
        self.set_session(*vault_key);
        let _ = self.purge_expired_trash();
        Ok(())
    }

    pub fn unlock_with_device_key(&mut self, device_key: &[u8]) -> CoreResult<()> {
        let kek = Zeroizing::new(key_from_slice(device_key)?);
        let meta = self.require_meta()?;
        let wrap = meta
            .wrapped_vault_key_device
            .as_deref()
            .ok_or(CoreError::DeviceKeyNotConfigured)?;
        let vault_key = Zeroizing::new(
            unwrap_key(&kek, wrap, DEVICE_AAD).map_err(|_| CoreError::InvalidPassword)?,
        );
        self.set_session(*vault_key);
        let _ = self.purge_expired_trash();
        Ok(())
    }

    pub fn generate_recovery_code(&self) -> CoreResult<String> {
        let key = self.require_key()?;
        let secret = Zeroizing::new(generate_recovery_secret());
        let kek = Zeroizing::new(recovery_kek(&secret));
        let wrap = wrap_key(&kek, key, RECOVERY_AAD)?;
        self.store.set_recovery_wrap(Some(&wrap), &now_iso())?;
        Ok(encode_recovery(&secret))
    }

    pub fn enroll_device_key(&self, device_key: &[u8]) -> CoreResult<()> {
        let key = self.require_key()?;
        let kek = Zeroizing::new(key_from_slice(device_key)?);
        let wrap = wrap_key(&kek, key, DEVICE_AAD)?;
        self.store.set_device_wrap(Some(&wrap), &now_iso())?;
        Ok(())
    }

    pub fn disable_device_key(&self) -> CoreResult<()> {
        self.store.set_device_wrap(None, &now_iso())?;
        Ok(())
    }

    pub fn change_password(&mut self, current: &str, new: &str) -> CoreResult<()> {
        let meta = self.require_meta()?;
        let mut current_key = self.unwrap_with_password(current, &meta)?;
        current_key.zeroize();
        self.reset_password(new)
    }

    pub fn reset_password(&mut self, new_password: &str) -> CoreResult<()> {
        if new_password.chars().count() < MIN_MASTER_PASSWORD_LEN {
            return Err(CoreError::WeakPassword);
        }
        let old_key = Zeroizing::new(*self.require_key()?);
        let meta = self.require_meta()?;
        let new_key = Zeroizing::new(generate_vault_key());

        let mut rotated = Vec::new();
        for record in self.store.list_all_secrets()? {
            rotated.push(EncryptedSecretRecord {
                encrypted_title: reencrypt(
                    &old_key,
                    &new_key,
                    &record.encrypted_title,
                    &aad_for(&record.id, "title"),
                )?,
                encrypted_project: reencrypt(
                    &old_key,
                    &new_key,
                    &record.encrypted_project,
                    &aad_for(&record.id, "project"),
                )?,
                encrypted_content: reencrypt(
                    &old_key,
                    &new_key,
                    &record.encrypted_content,
                    &aad_for(&record.id, "content"),
                )?,
                encrypted_notes: reencrypt_opt(
                    &old_key,
                    &new_key,
                    &record.encrypted_notes,
                    &aad_for(&record.id, "notes"),
                )?,
                encrypted_url: reencrypt_opt(
                    &old_key,
                    &new_key,
                    &record.encrypted_url,
                    &aad_for(&record.id, "url"),
                )?,
                ..record
            });
        }
        let mut rotated_versions = Vec::new();
        for record in self.store.list_all_versions()? {
            let id = record.secret_id.clone();
            let n = record.version;
            rotated_versions.push(EncryptedVersionRecord {
                encrypted_title: reencrypt(
                    &old_key,
                    &new_key,
                    &record.encrypted_title,
                    &aad_for_version(&id, n, "title"),
                )?,
                encrypted_project: reencrypt(
                    &old_key,
                    &new_key,
                    &record.encrypted_project,
                    &aad_for_version(&id, n, "project"),
                )?,
                encrypted_content: reencrypt(
                    &old_key,
                    &new_key,
                    &record.encrypted_content,
                    &aad_for_version(&id, n, "content"),
                )?,
                encrypted_notes: reencrypt_opt(
                    &old_key,
                    &new_key,
                    &record.encrypted_notes,
                    &aad_for_version(&id, n, "notes"),
                )?,
                encrypted_url: reencrypt_opt(
                    &old_key,
                    &new_key,
                    &record.encrypted_url,
                    &aad_for_version(&id, n, "url"),
                )?,
                ..record
            });
        }

        let config = self.kdf;
        let salt = generate_salt();
        let password_key = Zeroizing::new(derive_password_key(new_password, &salt, config)?);
        let wrapped_vault_key_pw = wrap_key(&password_key, &new_key, WRAP_AAD)?;
        self.store.rotate_vault(
            &VaultMetaRecord {
                salt: salt.to_vec(),
                argon2_memory_kib: config.memory_kib,
                argon2_iterations: config.iterations,
                argon2_parallelism: config.parallelism,
                wrapped_vault_key_pw,
                wrapped_vault_key_recovery: None,
                wrapped_vault_key_device: None,
                created_at: meta.created_at,
                updated_at: now_iso(),
            },
            &rotated,
            &rotated_versions,
        )?;
        self.set_session(*new_key);
        Ok(())
    }

    pub fn export_backup(&self, destination: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.backup_to(Path::new(destination))?;
        Ok(())
    }

    pub fn lock(&mut self) {
        if let Some(key) = self.session.as_mut() {
            key.zeroize();
            unlock_memory(key.as_ptr(), KEY_LEN);
        }
        self.session = None;
    }

    pub fn list_secrets(&self) -> CoreResult<Vec<SecretSummary>> {
        self.summaries(self.store.list_secrets()?)
    }

    pub fn list_trash(&self) -> CoreResult<Vec<SecretSummary>> {
        self.summaries(self.store.list_trashed()?)
    }

    pub fn list_archive(&self) -> CoreResult<Vec<SecretSummary>> {
        self.summaries(self.store.list_archived()?)
    }

    pub fn archive_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.archive_secret(id, &now_iso())?;
        Ok(())
    }

    pub fn unarchive_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.unarchive_secret(id)?;
        Ok(())
    }

    fn summaries(&self, records: Vec<EncryptedSecretRecord>) -> CoreResult<Vec<SecretSummary>> {
        let key = self.require_key()?;
        let mut output = Vec::new();
        for record in records {
            let title = decrypt_utf8(key, &record.encrypted_title, &record.id, "title")?;
            let project = decrypt_utf8(key, &record.encrypted_project, &record.id, "project")?;
            output.push(SecretSummary {
                id: record.id,
                title,
                project,
                environment: Environment::try_from(record.environment)?,
                secret_type: SecretType::try_from(record.secret_type)?,
                expires_at: record.expires_at,
                created_at: record.created_at,
                updated_at: record.updated_at,
                deleted_at: record.deleted_at,
                archived_at: record.archived_at,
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
        self.store.trash_secret(id, &now_iso())?;
        Ok(())
    }

    pub fn restore_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.restore_secret(id)?;
        Ok(())
    }

    pub fn delete_forever(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.delete_secret(id)?;
        Ok(())
    }

    pub fn empty_trash(&self) -> CoreResult<u32> {
        self.require_key()?;
        Ok(self.store.empty_trash()?)
    }

    fn purge_expired_trash(&self) -> CoreResult<u32> {
        let cutoff = (Utc::now() - chrono::Duration::days(TRASH_RETENTION_DAYS)).to_rfc3339();
        Ok(self.store.purge_trashed_before(&cutoff)?)
    }

    pub fn list_versions(&self, id: &str) -> CoreResult<Vec<SecretVersion>> {
        self.require_key()?;
        let mut output = Vec::new();
        for record in self.store.list_versions(id)? {
            output.push(self.decrypt_version(record)?);
        }
        Ok(output)
    }

    pub fn restore_version(&self, id: &str, version: u32) -> CoreResult<Secret> {
        let record = self
            .store
            .get_version(id, version)?
            .ok_or(CoreError::SecretNotFound)?;
        let snapshot = self.decrypt_version(record)?;
        let current_expiry = self
            .store
            .get_secret(id)?
            .ok_or(CoreError::SecretNotFound)?
            .expires_at;
        self.save_secret(SecretDraft {
            id: Some(id.to_string()),
            title: snapshot.title,
            project: snapshot.project,
            environment: snapshot.environment,
            secret_type: snapshot.secret_type,
            fields: snapshot.fields,
            notes: snapshot.notes,
            url: snapshot.url,
            expires_at: current_expiry,
        })
    }

    fn decrypt_version(&self, record: EncryptedVersionRecord) -> CoreResult<SecretVersion> {
        let key = self.require_key()?;
        let id = &record.secret_id;
        let n = record.version;
        let title = decrypt_utf8_aad(
            key,
            &record.encrypted_title,
            &aad_for_version(id, n, "title"),
        )?;
        let project = decrypt_utf8_aad(
            key,
            &record.encrypted_project,
            &aad_for_version(id, n, "project"),
        )?;
        let content = decrypt_utf8_aad(
            key,
            &record.encrypted_content,
            &aad_for_version(id, n, "content"),
        )?;
        let notes = decrypt_opt(
            key,
            &record.encrypted_notes,
            &aad_for_version(id, n, "notes"),
        )?;
        let url = decrypt_opt(key, &record.encrypted_url, &aad_for_version(id, n, "url"))?;
        Ok(SecretVersion {
            version: n,
            title,
            project,
            environment: Environment::try_from(record.environment)?,
            secret_type: SecretType::try_from(record.secret_type)?,
            fields: decode_fields(&content)?,
            notes,
            url,
            saved_at: record.saved_at,
        })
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
            encrypted_notes: self.encrypt_opt(&id, "notes", &draft.notes)?,
            encrypted_url: self.encrypt_opt(&id, "url", &draft.url)?,
            expires_at: draft.expires_at.clone(),
            created_at: now.clone(),
            updated_at: now.clone(),
            deleted_at: None,
            archived_at: None,
        };
        self.store.insert_secret(&record)?;
        Ok(Secret {
            id,
            title: title.to_string(),
            project: project.to_string(),
            environment: draft.environment,
            secret_type: draft.secret_type,
            fields: decode_fields(&content)?,
            notes: draft.notes,
            url: draft.url,
            expires_at: draft.expires_at,
            created_at: now.clone(),
            updated_at: now,
            deleted_at: None,
            archived_at: None,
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
        if existing.deleted_at.is_some() {
            return Err(CoreError::InvalidInput("secret is in the trash"));
        }
        let key = self.require_key()?;
        let old_title = Zeroizing::new(decrypt_utf8(key, &existing.encrypted_title, id, "title")?);
        let old_project = Zeroizing::new(decrypt_utf8(
            key,
            &existing.encrypted_project,
            id,
            "project",
        )?);
        let old_content = Zeroizing::new(decrypt_utf8(
            key,
            &existing.encrypted_content,
            id,
            "content",
        )?);
        let old_notes = Zeroizing::new(decrypt_opt(
            key,
            &existing.encrypted_notes,
            &aad_for(id, "notes"),
        )?);
        let old_url = Zeroizing::new(decrypt_opt(
            key,
            &existing.encrypted_url,
            &aad_for(id, "url"),
        )?);
        let content = encode_fields(&draft.fields)?;
        let changed = *old_title != title
            || *old_content != content
            || *old_notes != draft.notes
            || *old_url != draft.url
            || existing.environment != draft.environment.as_u8()
            || existing.secret_type != draft.secret_type.as_u8();
        if changed {
            self.archive_version(
                &existing,
                &old_title,
                &old_project,
                &old_content,
                &old_notes,
                &old_url,
            )?;
        }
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
            encrypted_notes: self.encrypt_opt(id, "notes", &draft.notes)?,
            encrypted_url: self.encrypt_opt(id, "url", &draft.url)?,
            expires_at: draft.expires_at.clone(),
            created_at: existing.created_at,
            updated_at,
            deleted_at: None,
            archived_at: existing.archived_at,
        };
        self.store.update_secret(&record)?;
        decrypt_secret(self.require_key()?, record)
    }

    fn archive_version(
        &self,
        existing: &EncryptedSecretRecord,
        title: &str,
        project: &str,
        content: &str,
        notes: &str,
        url: &str,
    ) -> CoreResult<()> {
        let key = self.require_key()?;
        let id = &existing.id;
        let n = self.store.next_version(id)?;
        let encrypt_version_opt = |field: &str, value: &str| -> CoreResult<Option<Vec<u8>>> {
            if value.is_empty() {
                return Ok(None);
            }
            Ok(Some(encrypt(
                key,
                value.as_bytes(),
                aad_for_version(id, n, field).as_bytes(),
            )?))
        };
        let record = EncryptedVersionRecord {
            secret_id: id.clone(),
            version: n,
            encrypted_title: encrypt(
                key,
                title.as_bytes(),
                aad_for_version(id, n, "title").as_bytes(),
            )?,
            encrypted_project: encrypt(
                key,
                project.as_bytes(),
                aad_for_version(id, n, "project").as_bytes(),
            )?,
            environment: existing.environment,
            secret_type: existing.secret_type,
            encrypted_content: encrypt(
                key,
                content.as_bytes(),
                aad_for_version(id, n, "content").as_bytes(),
            )?,
            encrypted_notes: encrypt_version_opt("notes", notes)?,
            encrypted_url: encrypt_version_opt("url", url)?,
            saved_at: existing.updated_at.clone(),
        };
        self.store.insert_version(&record, VERSION_CAP)?;
        Ok(())
    }

    fn encrypt_opt(&self, id: &str, field: &str, value: &str) -> CoreResult<Option<Vec<u8>>> {
        if value.is_empty() {
            return Ok(None);
        }
        let key = self.require_key()?;
        Ok(Some(encrypt(
            key,
            value.as_bytes(),
            aad_for(id, field).as_bytes(),
        )?))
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

    fn unwrap_with_password(
        &self,
        password: &str,
        meta: &VaultMetaRecord,
    ) -> CoreResult<[u8; KEY_LEN]> {
        let config = Argon2Config {
            memory_kib: meta.argon2_memory_kib,
            iterations: meta.argon2_iterations,
            parallelism: meta.argon2_parallelism,
        };
        let password_key = Zeroizing::new(derive_password_key(password, &meta.salt, config)?);
        unwrap_key(&password_key, &meta.wrapped_vault_key_pw, WRAP_AAD)
            .map_err(|err| map_decrypt_failure(err, CoreError::InvalidPassword))
    }

    fn require_meta(&self) -> CoreResult<VaultMetaRecord> {
        self.store
            .load_vault_meta()?
            .ok_or(CoreError::NotInitialized)
    }

    fn set_session(&mut self, key: [u8; KEY_LEN]) {
        self.lock();
        self.session = Some(key);
        if let Some(key) = self.session.as_ref() {
            lock_memory(key.as_ptr(), KEY_LEN);
        }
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

#[cfg(unix)]
fn lock_memory(ptr: *const u8, len: usize) {
    unsafe {
        libc::mlock(ptr.cast(), len);
    }
}

#[cfg(not(unix))]
fn lock_memory(_ptr: *const u8, _len: usize) {}

#[cfg(unix)]
fn unlock_memory(ptr: *const u8, len: usize) {
    unsafe {
        libc::munlock(ptr.cast(), len);
    }
}

#[cfg(not(unix))]
fn unlock_memory(_ptr: *const u8, _len: usize) {}

fn key_from_slice(key: &[u8]) -> CoreResult<[u8; KEY_LEN]> {
    if key.len() != KEY_LEN {
        return Err(CoreError::InvalidInput("device key must be 32 bytes"));
    }
    let mut output = [0_u8; KEY_LEN];
    output.copy_from_slice(key);
    Ok(output)
}

fn reencrypt(
    old_key: &[u8; KEY_LEN],
    new_key: &[u8; KEY_LEN],
    ciphertext: &[u8],
    aad: &str,
) -> CoreResult<Vec<u8>> {
    let plaintext = Zeroizing::new(
        decrypt(old_key, ciphertext, aad.as_bytes())
            .map_err(|err| map_decrypt_failure(err, CoreError::TamperDetected))?,
    );
    Ok(encrypt(new_key, &plaintext, aad.as_bytes())?)
}

fn decrypt_secret(key: &[u8; KEY_LEN], record: EncryptedSecretRecord) -> CoreResult<Secret> {
    let title = decrypt_utf8(key, &record.encrypted_title, &record.id, "title")?;
    let project = decrypt_utf8(key, &record.encrypted_project, &record.id, "project")?;
    let content = decrypt_utf8(key, &record.encrypted_content, &record.id, "content")?;
    let notes = decrypt_opt(key, &record.encrypted_notes, &aad_for(&record.id, "notes"))?;
    let url = decrypt_opt(key, &record.encrypted_url, &aad_for(&record.id, "url"))?;
    Ok(Secret {
        id: record.id,
        title,
        project,
        environment: Environment::try_from(record.environment)?,
        secret_type: SecretType::try_from(record.secret_type)?,
        fields: decode_fields(&content)?,
        notes,
        url,
        expires_at: record.expires_at,
        created_at: record.created_at,
        updated_at: record.updated_at,
        deleted_at: record.deleted_at,
        archived_at: record.archived_at,
    })
}

fn decrypt_opt(key: &[u8; KEY_LEN], ciphertext: &Option<Vec<u8>>, aad: &str) -> CoreResult<String> {
    match ciphertext {
        Some(bytes) => decrypt_utf8_aad(key, bytes, aad),
        None => Ok(String::new()),
    }
}

fn reencrypt_opt(
    old_key: &[u8; KEY_LEN],
    new_key: &[u8; KEY_LEN],
    ciphertext: &Option<Vec<u8>>,
    aad: &str,
) -> CoreResult<Option<Vec<u8>>> {
    match ciphertext {
        Some(bytes) => Ok(Some(reencrypt(old_key, new_key, bytes, aad)?)),
        None => Ok(None),
    }
}

fn decrypt_utf8(
    key: &[u8; KEY_LEN],
    ciphertext: &[u8],
    id: &str,
    field: &str,
) -> CoreResult<String> {
    decrypt_utf8_aad(key, ciphertext, &aad_for(id, field))
}

fn decrypt_utf8_aad(key: &[u8; KEY_LEN], ciphertext: &[u8], aad: &str) -> CoreResult<String> {
    let bytes = decrypt(key, ciphertext, aad.as_bytes())
        .map_err(|err| map_decrypt_failure(err, CoreError::TamperDetected))?;
    String::from_utf8(bytes).map_err(|_| CoreError::TamperDetected)
}

fn map_decrypt_failure(err: CryptoError, auth_failure: CoreError) -> CoreError {
    if matches!(
        err,
        CryptoError::DecryptionFailed | CryptoError::InvalidCiphertextFormat
    ) {
        auth_failure
    } else {
        CoreError::Crypto(err)
    }
}

fn now_iso() -> String {
    Utc::now().to_rfc3339()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::SecretField;
    use tempfile::tempdir;

    fn open_temp() -> (tempfile::TempDir, VaultService) {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let weak_kdf = Argon2Config {
            memory_kib: 8,
            iterations: 1,
            parallelism: 1,
        };
        let service = VaultService::open_with_kdf(path, weak_kdf).unwrap();
        (dir, service)
    }

    fn sample_draft() -> SecretDraft {
        SecretDraft {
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
            notes: String::new(),
            url: String::new(),
            expires_at: None,
        }
    }

    #[test]
    fn notes_url_expiry_round_trip_and_archive() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let saved = vault
            .save_secret(SecretDraft {
                notes: "rotate quarterly".into(),
                url: "https://dashboard.stripe.com".into(),
                expires_at: Some("2027-01-01T00:00:00+00:00".into()),
                ..sample_draft()
            })
            .unwrap();
        let loaded = vault.get_secret(&saved.id).unwrap();
        assert_eq!(loaded.notes, "rotate quarterly");
        assert_eq!(loaded.url, "https://dashboard.stripe.com");
        assert_eq!(
            loaded.expires_at.as_deref(),
            Some("2027-01-01T00:00:00+00:00")
        );

        vault.archive_secret(&saved.id).unwrap();
        assert!(vault.list_secrets().unwrap().is_empty());
        let archive = vault.list_archive().unwrap();
        assert_eq!(archive.len(), 1);
        assert!(archive[0].archived_at.is_some());
        assert!(vault.list_trash().unwrap().is_empty());

        vault.unarchive_secret(&saved.id).unwrap();
        assert_eq!(vault.list_secrets().unwrap().len(), 1);

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                notes: "rotated".into(),
                url: "https://dashboard.stripe.com".into(),
                expires_at: Some("2027-01-01T00:00:00+00:00".into()),
                ..sample_draft()
            })
            .unwrap();
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions.len(), 1);
        assert_eq!(versions[0].notes, "rotate quarterly");

        vault
            .change_password("super-secret-password", "next-password-long")
            .unwrap();
        assert_eq!(vault.get_secret(&saved.id).unwrap().notes, "rotated");
        assert_eq!(
            vault.list_versions(&saved.id).unwrap()[0].notes,
            "rotate quarterly"
        );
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

        let saved = vault.save_secret(sample_draft()).unwrap();

        let listed = vault.list_secrets().unwrap();
        assert_eq!(listed.len(), 1);
        assert_eq!(listed[0].title, "Stripe");

        let loaded = vault.get_secret(&saved.id).unwrap();
        assert_eq!(loaded.fields[0].value, "sk_live_123");

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                title: "Stripe Live".into(),
                ..sample_draft()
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
    fn trash_lifecycle_and_scope() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let saved = vault.save_secret(sample_draft()).unwrap();

        vault.delete_secret(&saved.id).unwrap();
        assert!(vault.list_secrets().unwrap().is_empty());
        let trash = vault.list_trash().unwrap();
        assert_eq!(trash.len(), 1);
        assert!(trash[0].deleted_at.is_some());

        assert!(vault.get_secret(&saved.id).unwrap().deleted_at.is_some());
        assert!(matches!(
            vault
                .save_secret(SecretDraft {
                    id: Some(saved.id.clone()),
                    ..sample_draft()
                })
                .unwrap_err(),
            CoreError::InvalidInput(_)
        ));

        vault.restore_secret(&saved.id).unwrap();
        assert_eq!(vault.list_secrets().unwrap().len(), 1);
        assert!(vault.list_trash().unwrap().is_empty());

        vault.delete_secret(&saved.id).unwrap();
        vault.delete_forever(&saved.id).unwrap();
        assert!(vault.list_trash().unwrap().is_empty());
        assert!(matches!(
            vault.get_secret(&saved.id).unwrap_err(),
            CoreError::SecretNotFound
        ));
    }

    #[test]
    fn empty_trash_removes_all_trashed() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let a = vault.save_secret(sample_draft()).unwrap();
        let b = vault
            .save_secret(SecretDraft {
                title: "Other".into(),
                ..sample_draft()
            })
            .unwrap();
        vault.delete_secret(&a.id).unwrap();
        assert_eq!(vault.empty_trash().unwrap(), 1);
        assert!(vault.list_trash().unwrap().is_empty());
        assert_eq!(vault.list_secrets().unwrap()[0].id, b.id);
    }

    #[test]
    fn versions_capture_restore_and_skip_folder_moves() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let saved = vault.save_secret(sample_draft()).unwrap();
        assert!(vault.list_versions(&saved.id).unwrap().is_empty());

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                project: "Elsewhere".into(),
                ..sample_draft()
            })
            .unwrap();
        assert!(vault.list_versions(&saved.id).unwrap().is_empty());

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                title: "Stripe Live".into(),
                project: "Elsewhere".into(),
                ..sample_draft()
            })
            .unwrap();
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions.len(), 1);
        assert_eq!(versions[0].title, "Stripe");
        assert_eq!(versions[0].fields[0].value, "sk_live_123");

        let restored = vault
            .restore_version(&saved.id, versions[0].version)
            .unwrap();
        assert_eq!(restored.title, "Stripe");
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions.len(), 2);
        assert_eq!(versions[0].title, "Stripe Live");
    }

    #[test]
    fn version_cap_is_enforced() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let saved = vault.save_secret(sample_draft()).unwrap();
        for index in 0..12 {
            vault
                .save_secret(SecretDraft {
                    id: Some(saved.id.clone()),
                    title: format!("Title {index}"),
                    ..sample_draft()
                })
                .unwrap();
        }
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions.len(), 10);
        assert_eq!(versions[0].title, "Title 10");
    }

    #[test]
    fn rotation_preserves_trash_and_versions() {
        let (_dir, mut vault) = open_temp();
        vault.create("original-password").unwrap();
        let kept = vault.save_secret(sample_draft()).unwrap();
        vault
            .save_secret(SecretDraft {
                id: Some(kept.id.clone()),
                title: "Renamed".into(),
                ..sample_draft()
            })
            .unwrap();
        let trashed = vault
            .save_secret(SecretDraft {
                title: "Trashed".into(),
                ..sample_draft()
            })
            .unwrap();
        vault.delete_secret(&trashed.id).unwrap();

        vault
            .change_password("original-password", "next-password-long")
            .unwrap();
        vault.lock();
        vault.unlock("next-password-long").unwrap();

        let versions = vault.list_versions(&kept.id).unwrap();
        assert_eq!(versions.len(), 1);
        assert_eq!(versions[0].title, "Stripe");
        let trash = vault.list_trash().unwrap();
        assert_eq!(trash.len(), 1);
        assert_eq!(trash[0].title, "Trashed");
        assert_eq!(
            vault.get_secret(&trashed.id).unwrap().fields[0].value,
            "sk_live_123"
        );
    }

    #[test]
    fn rejects_weak_password() {
        let (_dir, mut vault) = open_temp();
        assert!(matches!(
            vault.create("short").unwrap_err(),
            CoreError::WeakPassword
        ));
    }

    #[test]
    fn recovery_code_unlocks_vault() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        assert!(!vault.status().unwrap().has_recovery);

        let code = vault.generate_recovery_code().unwrap();
        assert!(vault.status().unwrap().has_recovery);

        vault.lock();
        assert!(matches!(
            vault.unlock_with_recovery("AAAA-BBBB").unwrap_err(),
            CoreError::InvalidRecoveryCode
        ));
        vault.unlock_with_recovery(&code).unwrap();
        assert!(vault.status().unwrap().unlocked);

        let newer = vault.generate_recovery_code().unwrap();
        vault.lock();
        assert!(matches!(
            vault.unlock_with_recovery(&code).unwrap_err(),
            CoreError::InvalidRecoveryCode
        ));
        vault.unlock_with_recovery(&newer).unwrap();
    }

    #[test]
    fn device_key_unlocks_vault() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let device_key = [7_u8; KEY_LEN];

        vault.enroll_device_key(&device_key).unwrap();
        assert!(vault.status().unwrap().has_device_key);

        vault.lock();
        vault.unlock_with_device_key(&[8_u8; KEY_LEN]).unwrap_err();
        vault.unlock_with_device_key(&device_key).unwrap();

        vault.disable_device_key().unwrap();
        assert!(!vault.status().unwrap().has_device_key);
        vault.lock();
        assert!(matches!(
            vault.unlock_with_device_key(&device_key).unwrap_err(),
            CoreError::DeviceKeyNotConfigured
        ));
    }

    #[test]
    fn password_rotation_reencrypts_and_invalidates_other_wraps() {
        let (_dir, mut vault) = open_temp();
        vault.create("original-password").unwrap();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let recovery = vault.generate_recovery_code().unwrap();
        vault.enroll_device_key(&[7_u8; KEY_LEN]).unwrap();
        let before = vault.get_secret(&saved.id).unwrap();

        vault
            .change_password("wrong-password!", "next-password-long")
            .unwrap_err();
        vault
            .change_password("original-password", "next-password-long")
            .unwrap();

        let status = vault.status().unwrap();
        assert!(status.unlocked && !status.has_recovery && !status.has_device_key);

        let after = vault.get_secret(&saved.id).unwrap();
        assert_eq!(after.fields, before.fields);
        assert_eq!(after.updated_at, before.updated_at);

        vault.lock();
        vault.unlock("original-password").unwrap_err();
        vault.unlock_with_recovery(&recovery).unwrap_err();
        vault.unlock_with_device_key(&[7_u8; KEY_LEN]).unwrap_err();
        vault.unlock("next-password-long").unwrap();
        assert_eq!(
            vault.get_secret(&saved.id).unwrap().fields[0].value,
            "sk_live_123"
        );
    }

    #[test]
    fn backup_exports_portable_vault() {
        let (dir, mut vault) = open_temp();
        vault.create("original-password").unwrap();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let recovery = vault.generate_recovery_code().unwrap();
        vault.enroll_device_key(&[7_u8; KEY_LEN]).unwrap();

        let backup_path = dir.path().join("backup.lockboxbackup");
        vault.export_backup(backup_path.to_str().unwrap()).unwrap();

        let weak_kdf = Argon2Config {
            memory_kib: 8,
            iterations: 1,
            parallelism: 1,
        };
        let mut restored = VaultService::open_with_kdf(&backup_path, weak_kdf).unwrap();
        let status = restored.status().unwrap();
        assert!(status.initialized && status.has_recovery && !status.has_device_key);

        restored.unlock("original-password").unwrap();
        assert_eq!(
            restored.get_secret(&saved.id).unwrap().fields[0].value,
            "sk_live_123"
        );
        restored.lock();
        restored.unlock_with_recovery(&recovery).unwrap();

        vault.lock();
        assert!(matches!(
            vault
                .export_backup(dir.path().join("x.db").to_str().unwrap())
                .unwrap_err(),
            CoreError::Locked
        ));
    }

    #[test]
    fn reset_password_requires_unlock() {
        let (_dir, mut vault) = open_temp();
        vault.create("original-password").unwrap();
        vault.lock();
        assert!(matches!(
            vault.reset_password("next-password-long").unwrap_err(),
            CoreError::Locked
        ));
    }
}
