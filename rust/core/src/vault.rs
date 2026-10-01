use super::payload::{decode_fields, encode_fields};
use super::secret::{
    Environment, Secret, SecretDraft, SecretSummary, SecretType, SecretVersion, DEFAULT_PROJECT,
};
use super::{CoreError, CoreResult};
use chrono::Utc;
use lockbox_crypto::{
    aad_for, aad_for_version, decode_recovery, decrypt, derive_password_key, encode_recovery,
    encrypt, generate_recovery_secret, generate_salt, generate_vault_key, recovery_kek, unwrap_key,
    wrap_key, Argon2Config, CryptoError, DEVICE_AAD, KEY_LEN, RECOVERY_AAD, SALT_LEN, WRAP_AAD,
};
use lockbox_store::{EncryptedSecretRecord, EncryptedVersionRecord, Store, VaultMetaRecord};
use std::path::Path;
use unicode_normalization::UnicodeNormalization;
use uuid::Uuid;
use zeroize::{Zeroize, Zeroizing};

const MIN_MASTER_PASSWORD_LEN: usize = 15;
const VERSION_CAP: u32 = 10;
const TRASH_RETENTION_DAYS: i64 = 30;
/// AAD layout written for new rows. Version 1 covered only the row id and field
/// name; version 2 also binds environment, secret type and expiry.
const AAD_VERSION: u8 = 2;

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
    memory_locked: bool,
    kdf: Argon2Config,
}

#[derive(Clone, Copy)]
enum Scope<'a> {
    Secret(&'a str),
    Version(&'a str, u32),
}

/// Everything a row's ciphertexts are bound to through their AAD.
#[derive(Clone, Copy)]
struct Binding<'a> {
    scope: Scope<'a>,
    aad_version: u8,
    environment: u8,
    secret_type: u8,
    expires_at: Option<&'a str>,
}

impl<'a> Binding<'a> {
    fn current(
        scope: Scope<'a>,
        environment: u8,
        secret_type: u8,
        expires_at: Option<&'a str>,
    ) -> Self {
        Self {
            scope,
            aad_version: AAD_VERSION,
            environment,
            secret_type,
            expires_at,
        }
    }

    fn of_secret(record: &'a EncryptedSecretRecord) -> Self {
        Self {
            aad_version: record.aad_version,
            ..Self::current(
                Scope::Secret(&record.id),
                record.environment,
                record.secret_type,
                record.expires_at.as_deref(),
            )
        }
    }

    fn of_version(record: &'a EncryptedVersionRecord) -> Self {
        Self {
            aad_version: record.aad_version,
            ..Self::current(
                Scope::Version(&record.secret_id, record.version),
                record.environment,
                record.secret_type,
                None,
            )
        }
    }

    fn upgraded(self) -> Self {
        Self {
            aad_version: AAD_VERSION,
            ..self
        }
    }

    fn aad(&self, field: &str) -> String {
        let base = match self.scope {
            Scope::Secret(id) => aad_for(id, field),
            Scope::Version(id, n) => aad_for_version(id, n, field),
        };
        if self.aad_version < 2 {
            return base;
        }
        let expires = match self.expires_at {
            Some(value) => format!("1{value}"),
            None => "0".to_string(),
        };
        format!(
            "{base}:meta:{}:{}:{expires}",
            self.environment, self.secret_type
        )
    }
}

/// The encrypted columns of a secret or version row.
struct Sealed {
    title: Vec<u8>,
    project: Vec<u8>,
    content: Vec<u8>,
    notes: Option<Vec<u8>>,
    url: Option<Vec<u8>>,
}

/// The plaintext of a row's encrypted columns; `content` is the encoded payload.
struct Plain {
    title: Zeroizing<String>,
    project: Zeroizing<String>,
    content: Zeroizing<String>,
    notes: Zeroizing<String>,
    url: Zeroizing<String>,
}

impl Plain {
    fn open(
        key: &[u8; KEY_LEN],
        binding: Binding<'_>,
        title: &[u8],
        project: &[u8],
        content: &[u8],
        notes: &Option<Vec<u8>>,
        url: &Option<Vec<u8>>,
    ) -> CoreResult<Self> {
        Ok(Self {
            title: decrypt_text(key, title, &binding.aad("title"))?,
            project: decrypt_text(key, project, &binding.aad("project"))?,
            content: decrypt_text(key, content, &binding.aad("content"))?,
            notes: decrypt_opt(key, notes, &binding.aad("notes"))?,
            url: decrypt_opt(key, url, &binding.aad("url"))?,
        })
    }

    fn of_secret(key: &[u8; KEY_LEN], record: &EncryptedSecretRecord) -> CoreResult<Self> {
        Self::open(
            key,
            Binding::of_secret(record),
            &record.encrypted_title,
            &record.encrypted_project,
            &record.encrypted_content,
            &record.encrypted_notes,
            &record.encrypted_url,
        )
    }

    fn of_version(key: &[u8; KEY_LEN], record: &EncryptedVersionRecord) -> CoreResult<Self> {
        Self::open(
            key,
            Binding::of_version(record),
            &record.encrypted_title,
            &record.encrypted_project,
            &record.encrypted_content,
            &record.encrypted_notes,
            &record.encrypted_url,
        )
    }

    fn seal(&self, key: &[u8; KEY_LEN], binding: Binding<'_>) -> CoreResult<Sealed> {
        Ok(Sealed {
            title: encrypt_text(key, &self.title, &binding.aad("title"))?,
            project: encrypt_text(key, &self.project, &binding.aad("project"))?,
            content: encrypt_text(key, &self.content, &binding.aad("content"))?,
            notes: encrypt_opt(key, &self.notes, &binding.aad("notes"))?,
            url: encrypt_opt(key, &self.url, &binding.aad("url"))?,
        })
    }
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
            memory_locked: false,
            kdf,
        })
    }

    /// Checks that a file is an initialized vault this version can open, without
    /// modifying it in any way.
    pub fn validate_backup(path: impl AsRef<Path>) -> CoreResult<()> {
        Self::validate_backup_with_kdf(path, Argon2Config::default())
    }

    pub fn validate_backup_with_kdf(path: impl AsRef<Path>, kdf: Argon2Config) -> CoreResult<()> {
        let probe = Store::probe(path)?.ok_or(CoreError::NotInitialized)?;
        let config = Argon2Config {
            memory_kib: probe.argon2_memory_kib,
            iterations: probe.argon2_iterations,
            parallelism: probe.argon2_parallelism,
        };
        if probe.salt.len() != SALT_LEN || !kdf_accepted(config, kdf) {
            return Err(CoreError::TamperDetected);
        }
        Ok(())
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
        self.start_session(*vault_key);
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
        self.start_session(*vault_key);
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
        self.start_session(*vault_key);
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
        let _ = Zeroizing::new(self.unwrap_with_password(current, &meta)?);
        self.reset_password(new)
    }

    pub fn reset_password(&mut self, new_password: &str) -> CoreResult<()> {
        if new_password.chars().count() < MIN_MASTER_PASSWORD_LEN {
            return Err(CoreError::WeakPassword);
        }
        let old_key = Zeroizing::new(*self.require_key()?);
        let meta = self.require_meta()?;
        let new_key = Zeroizing::new(generate_vault_key());
        let rotated = self
            .store
            .list_all_secrets()?
            .into_iter()
            .map(|record| reseal_secret(&old_key, &new_key, record))
            .collect::<CoreResult<Vec<_>>>()?;
        let rotated_versions = self
            .store
            .list_all_versions()?
            .into_iter()
            .map(|record| reseal_version(&old_key, &new_key, record))
            .collect::<CoreResult<Vec<_>>>()?;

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
            if self.memory_locked {
                unlock_memory(key.as_ptr(), KEY_LEN);
            }
        }
        self.session = None;
        self.memory_locked = false;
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

    pub fn search_secret_text(&self, query: &str) -> CoreResult<Vec<String>> {
        let key = self.require_key()?;
        let needle = fold_for_search(query.trim());
        if needle.is_empty() {
            return Ok(Vec::new());
        }
        let mut ids = Vec::new();
        for record in self.store.list_all_secrets()? {
            if matches_secret_text(key, &record, &needle)? {
                ids.push(record.id);
            }
        }
        Ok(ids)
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
            let binding = Binding::of_secret(&record);
            let title = decrypt_text(key, &record.encrypted_title, &binding.aad("title"))?;
            let project = decrypt_text(key, &record.encrypted_project, &binding.aad("project"))?;
            let content = decrypt_text(key, &record.encrypted_content, &binding.aad("content"))?;
            let fields = Zeroizing::new(decode_fields(&content)?);
            output.push(SecretSummary {
                field_names: fields.iter().map(|field| field.name.clone()).collect(),
                title: title.to_string(),
                project: project.to_string(),
                environment: Environment::try_from(record.environment)?,
                secret_type: SecretType::try_from(record.secret_type)?,
                id: record.id,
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
        let title = draft.title.trim();
        if title.is_empty() {
            return Err(CoreError::InvalidInput("secret title cannot be empty"));
        }
        let project = match draft.project.trim() {
            "" => DEFAULT_PROJECT,
            project => project,
        };
        let plain = Plain {
            title: Zeroizing::new(title.to_string()),
            project: Zeroizing::new(project.to_string()),
            content: encode_fields(&draft.fields)?,
            notes: Zeroizing::new(draft.notes.clone()),
            url: Zeroizing::new(draft.url.clone()),
        };

        match draft.id.as_deref() {
            Some(id) => self.update_secret(id, &plain, &draft),
            None => self.create_secret(&plain, &draft),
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
        self.store.purge_secret(id)?;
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
        let key = self.require_key()?;
        self.store
            .list_versions(id)?
            .into_iter()
            .map(|record| decrypt_version(key, record))
            .collect()
    }

    pub fn restore_version(&self, id: &str, version: u32) -> CoreResult<Secret> {
        let key = self.require_key()?;
        let current = self
            .store
            .get_secret(id)?
            .ok_or(CoreError::SecretNotFound)?;
        let record = self
            .store
            .get_version(id, version)?
            .ok_or(CoreError::SecretNotFound)?;
        let snapshot = decrypt_version(key, record)?;
        // Folder moves never create versions, so keep the current folder and expiry.
        let project = decrypt_text(
            key,
            &current.encrypted_project,
            &Binding::of_secret(&current).aad("project"),
        )?;
        self.save_secret(SecretDraft {
            id: Some(id.to_string()),
            title: snapshot.title,
            project: project.to_string(),
            environment: snapshot.environment,
            secret_type: snapshot.secret_type,
            fields: snapshot.fields,
            notes: snapshot.notes,
            url: snapshot.url,
            expires_at: current.expires_at,
        })
    }

    fn create_secret(&self, plain: &Plain, draft: &SecretDraft) -> CoreResult<Secret> {
        let key = self.require_key()?;
        let id = Uuid::new_v4().to_string();
        let now = now_iso();
        let record = seal_secret(
            key,
            plain,
            draft,
            EncryptedSecretRecord {
                id,
                encrypted_title: Vec::new(),
                encrypted_project: Vec::new(),
                environment: draft.environment.as_u8(),
                secret_type: draft.secret_type.as_u8(),
                encrypted_content: Vec::new(),
                encrypted_notes: None,
                encrypted_url: None,
                expires_at: None,
                created_at: now.clone(),
                updated_at: now,
                deleted_at: None,
                archived_at: None,
                aad_version: AAD_VERSION,
            },
        )?;
        self.store.insert_secret(&record)?;
        decrypt_secret(key, record)
    }

    fn update_secret(&self, id: &str, plain: &Plain, draft: &SecretDraft) -> CoreResult<Secret> {
        let existing = self
            .store
            .get_secret(id)?
            .ok_or(CoreError::SecretNotFound)?;
        if existing.deleted_at.is_some() {
            return Err(CoreError::InvalidInput("secret is in the trash"));
        }
        let key = self.require_key()?;
        let prior = Plain::of_secret(key, &existing)?;
        let changed = prior.title != plain.title
            || prior.content != plain.content
            || prior.notes != plain.notes
            || prior.url != plain.url
            || existing.environment != draft.environment.as_u8()
            || existing.secret_type != draft.secret_type.as_u8();
        let archived = if changed {
            Some(self.version_record(key, &existing, &prior)?)
        } else {
            None
        };
        let record = seal_secret(
            key,
            plain,
            draft,
            EncryptedSecretRecord {
                updated_at: now_iso(),
                ..existing
            },
        )?;
        self.store
            .update_secret(&record, archived.as_ref(), VERSION_CAP)?;
        decrypt_secret(key, record)
    }

    fn version_record(
        &self,
        key: &[u8; KEY_LEN],
        existing: &EncryptedSecretRecord,
        prior: &Plain,
    ) -> CoreResult<EncryptedVersionRecord> {
        let id = &existing.id;
        let version = self.store.next_version(id)?;
        let sealed = prior.seal(
            key,
            Binding::current(
                Scope::Version(id, version),
                existing.environment,
                existing.secret_type,
                None,
            ),
        )?;
        Ok(EncryptedVersionRecord {
            secret_id: id.clone(),
            version,
            encrypted_title: sealed.title,
            encrypted_project: sealed.project,
            environment: existing.environment,
            secret_type: existing.secret_type,
            encrypted_content: sealed.content,
            encrypted_notes: sealed.notes,
            encrypted_url: sealed.url,
            saved_at: existing.updated_at.clone(),
            aad_version: AAD_VERSION,
        })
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
        if !kdf_accepted(config, self.kdf) {
            return Err(CoreError::TamperDetected);
        }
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
            self.memory_locked = lock_memory(key.as_ptr(), KEY_LEN);
        }
    }

    fn start_session(&mut self, key: [u8; KEY_LEN]) {
        self.set_session(key);
        // Housekeeping must not block unlocking; rows that fail here surface
        // their own errors when read.
        let _ = self.upgrade_legacy_rows();
        let _ = self.purge_expired_trash();
    }

    /// Re-encrypts rows written with an older AAD layout so their metadata becomes
    /// authenticated. Rows that fail to decrypt are left as they are.
    fn upgrade_legacy_rows(&mut self) -> CoreResult<()> {
        let key = Zeroizing::new(*self.require_key()?);
        let secrets: Vec<_> = self
            .store
            .list_all_secrets()?
            .into_iter()
            .filter(|record| record.aad_version < AAD_VERSION)
            .filter_map(|record| reseal_secret(&key, &key, record).ok())
            .collect();
        let versions: Vec<_> = self
            .store
            .list_all_versions()?
            .into_iter()
            .filter(|record| record.aad_version < AAD_VERSION)
            .filter_map(|record| reseal_version(&key, &key, record).ok())
            .collect();
        if secrets.is_empty() && versions.is_empty() {
            return Ok(());
        }
        self.store.rewrite_ciphertexts(&secrets, &versions)?;
        Ok(())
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

/// Accepts stored KDF parameters within sane bounds. The floor is relaxed only as
/// far as the parameters this service itself writes.
fn kdf_accepted(stored: Argon2Config, own: Argon2Config) -> bool {
    stored.is_within_bounds(Argon2Config::MIN_MEMORY_KIB.min(own.memory_kib))
}

/// Locks the key page in RAM so it is not swapped out. Returns whether that
/// worked; failure (e.g. RLIMIT_MEMLOCK) is tolerated since the key is still
/// zeroized on lock.
#[cfg(unix)]
fn lock_memory(ptr: *const u8, len: usize) -> bool {
    unsafe { libc::mlock(ptr.cast(), len) == 0 }
}

#[cfg(not(unix))]
fn lock_memory(_ptr: *const u8, _len: usize) -> bool {
    false
}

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

/// Fills `record`'s encrypted columns and metadata from `plain` and `draft`,
/// binding the metadata into the AAD.
fn seal_secret(
    key: &[u8; KEY_LEN],
    plain: &Plain,
    draft: &SecretDraft,
    record: EncryptedSecretRecord,
) -> CoreResult<EncryptedSecretRecord> {
    let environment = draft.environment.as_u8();
    let secret_type = draft.secret_type.as_u8();
    let sealed = plain.seal(
        key,
        Binding::current(
            Scope::Secret(&record.id),
            environment,
            secret_type,
            draft.expires_at.as_deref(),
        ),
    )?;
    Ok(EncryptedSecretRecord {
        encrypted_title: sealed.title,
        encrypted_project: sealed.project,
        environment,
        secret_type,
        encrypted_content: sealed.content,
        encrypted_notes: sealed.notes,
        encrypted_url: sealed.url,
        expires_at: draft.expires_at.clone(),
        aad_version: AAD_VERSION,
        ..record
    })
}

/// Decrypts a secret row with `old_key` and re-encrypts it under `new_key` with
/// the current AAD layout.
fn reseal_secret(
    old_key: &[u8; KEY_LEN],
    new_key: &[u8; KEY_LEN],
    record: EncryptedSecretRecord,
) -> CoreResult<EncryptedSecretRecord> {
    let sealed = Plain::of_secret(old_key, &record)?
        .seal(new_key, Binding::of_secret(&record).upgraded())?;
    Ok(EncryptedSecretRecord {
        encrypted_title: sealed.title,
        encrypted_project: sealed.project,
        encrypted_content: sealed.content,
        encrypted_notes: sealed.notes,
        encrypted_url: sealed.url,
        aad_version: AAD_VERSION,
        ..record
    })
}

fn reseal_version(
    old_key: &[u8; KEY_LEN],
    new_key: &[u8; KEY_LEN],
    record: EncryptedVersionRecord,
) -> CoreResult<EncryptedVersionRecord> {
    let sealed = Plain::of_version(old_key, &record)?
        .seal(new_key, Binding::of_version(&record).upgraded())?;
    Ok(EncryptedVersionRecord {
        encrypted_title: sealed.title,
        encrypted_project: sealed.project,
        encrypted_content: sealed.content,
        encrypted_notes: sealed.notes,
        encrypted_url: sealed.url,
        aad_version: AAD_VERSION,
        ..record
    })
}

fn decrypt_secret(key: &[u8; KEY_LEN], record: EncryptedSecretRecord) -> CoreResult<Secret> {
    let plain = Plain::of_secret(key, &record)?;
    Ok(Secret {
        title: plain.title.to_string(),
        project: plain.project.to_string(),
        environment: Environment::try_from(record.environment)?,
        secret_type: SecretType::try_from(record.secret_type)?,
        fields: decode_fields(&plain.content)?,
        notes: plain.notes.to_string(),
        url: plain.url.to_string(),
        id: record.id,
        expires_at: record.expires_at,
        created_at: record.created_at,
        updated_at: record.updated_at,
        deleted_at: record.deleted_at,
        archived_at: record.archived_at,
    })
}

fn decrypt_version(
    key: &[u8; KEY_LEN],
    record: EncryptedVersionRecord,
) -> CoreResult<SecretVersion> {
    let plain = Plain::of_version(key, &record)?;
    Ok(SecretVersion {
        version: record.version,
        title: plain.title.to_string(),
        project: plain.project.to_string(),
        environment: Environment::try_from(record.environment)?,
        secret_type: SecretType::try_from(record.secret_type)?,
        fields: decode_fields(&plain.content)?,
        notes: plain.notes.to_string(),
        url: plain.url.to_string(),
        saved_at: record.saved_at,
    })
}

/// Search folding: NFKC so composed/decomposed and compatibility forms compare
/// equal, then lowercase.
fn fold_for_search(text: &str) -> Zeroizing<String> {
    let mut output = Zeroizing::new(String::with_capacity(text.len()));
    output.extend(text.nfkc().flat_map(char::to_lowercase));
    output
}

fn matches_secret_text(
    key: &[u8; KEY_LEN],
    record: &EncryptedSecretRecord,
    needle: &str,
) -> CoreResult<bool> {
    let binding = Binding::of_secret(record);
    let notes = decrypt_opt(key, &record.encrypted_notes, &binding.aad("notes"))?;
    if fold_for_search(&notes).contains(needle) {
        return Ok(true);
    }
    let content = decrypt_text(key, &record.encrypted_content, &binding.aad("content"))?;
    let fields = Zeroizing::new(decode_fields(&content)?);
    Ok(fields
        .iter()
        .any(|field| fold_for_search(&field.name).contains(needle)))
}

fn encrypt_text(key: &[u8; KEY_LEN], value: &str, aad: &str) -> CoreResult<Vec<u8>> {
    Ok(encrypt(key, value.as_bytes(), aad.as_bytes())?)
}

fn encrypt_opt(key: &[u8; KEY_LEN], value: &str, aad: &str) -> CoreResult<Option<Vec<u8>>> {
    if value.is_empty() {
        return Ok(None);
    }
    Ok(Some(encrypt_text(key, value, aad)?))
}

fn decrypt_opt(
    key: &[u8; KEY_LEN],
    ciphertext: &Option<Vec<u8>>,
    aad: &str,
) -> CoreResult<Zeroizing<String>> {
    match ciphertext {
        Some(bytes) => decrypt_text(key, bytes, aad),
        None => Ok(Zeroizing::new(String::new())),
    }
}

fn decrypt_text(
    key: &[u8; KEY_LEN],
    ciphertext: &[u8],
    aad: &str,
) -> CoreResult<Zeroizing<String>> {
    let bytes = Zeroizing::new(
        decrypt(key, ciphertext, aad.as_bytes())
            .map_err(|err| map_decrypt_failure(err, CoreError::TamperDetected))?,
    );
    let text = std::str::from_utf8(&bytes).map_err(|_| CoreError::TamperDetected)?;
    Ok(Zeroizing::new(text.to_string()))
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

    fn weak_kdf() -> Argon2Config {
        Argon2Config {
            memory_kib: 8,
            iterations: 1,
            parallelism: 1,
        }
    }

    fn open_temp() -> (tempfile::TempDir, VaultService) {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let service = VaultService::open_with_kdf(path, weak_kdf()).unwrap();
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
    fn summaries_carry_field_names_only() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        vault.save_secret(sample_draft()).unwrap();
        let summary = &vault.list_secrets().unwrap()[0];
        assert_eq!(summary.field_names, vec!["key".to_string()]);
        assert!(!format!("{summary:?}").contains("sk_live_123"));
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
    fn search_matches_notes_and_field_names_but_not_values() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let noted = vault
            .save_secret(SecretDraft {
                title: "Alpha".into(),
                notes: "Rotate before the Audit".into(),
                ..sample_draft()
            })
            .unwrap();
        let named = vault
            .save_secret(SecretDraft {
                title: "Beta".into(),
                fields: vec![SecretField {
                    name: "Webhook Signing Secret".into(),
                    value: "whsec_zzz".into(),
                    hidden: true,
                }],
                ..sample_draft()
            })
            .unwrap();

        assert_eq!(
            vault.search_secret_text("audit").unwrap(),
            vec![noted.id.clone()]
        );
        assert_eq!(
            vault.search_secret_text("AUDIT").unwrap(),
            vec![noted.id.clone()]
        );
        assert_eq!(
            vault.search_secret_text("webhook").unwrap(),
            vec![named.id.clone()]
        );
        assert_eq!(
            vault.search_secret_text("WeBhOoK").unwrap(),
            vec![named.id.clone()]
        );
        assert!(vault.search_secret_text("whsec_zzz").unwrap().is_empty());
        assert!(vault.search_secret_text("sk_live_123").unwrap().is_empty());
        assert!(vault.search_secret_text("   ").unwrap().is_empty());

        vault.archive_secret(&named.id).unwrap();
        vault.delete_secret(&noted.id).unwrap();
        assert_eq!(vault.search_secret_text("audit").unwrap(), vec![noted.id]);
        assert_eq!(vault.search_secret_text("webhook").unwrap(), vec![named.id]);

        vault.lock();
        assert!(vault.search_secret_text("audit").is_err());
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
        assert_eq!(restored.project, "Elsewhere");
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions.len(), 2);
        assert_eq!(versions[0].title, "Stripe Live");

        assert!(matches!(
            vault.restore_version(&saved.id, 99).unwrap_err(),
            CoreError::SecretNotFound
        ));
        assert!(matches!(
            vault.restore_version("missing", 1).unwrap_err(),
            CoreError::SecretNotFound
        ));
        vault.delete_secret(&saved.id).unwrap();
        assert!(matches!(
            vault.restore_version(&saved.id, 1).unwrap_err(),
            CoreError::InvalidInput(_)
        ));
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

        let mut restored = VaultService::open_with_kdf(&backup_path, weak_kdf()).unwrap();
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

    fn raw_secret(vault: &VaultService, id: &str) -> EncryptedSecretRecord {
        vault.store.get_secret(id).unwrap().unwrap()
    }

    fn overwrite_raw(vault: &VaultService, record: &EncryptedSecretRecord) {
        vault
            .store
            .update_secret(record, None, VERSION_CAP)
            .unwrap();
    }

    fn assert_tampered(vault: &VaultService, id: &str) {
        assert!(matches!(
            vault.get_secret(id).unwrap_err(),
            CoreError::TamperDetected
        ));
        assert!(matches!(
            vault.list_secrets().unwrap_err(),
            CoreError::TamperDetected
        ));
    }

    #[test]
    fn metadata_tampering_is_detected() {
        let tamperings: [fn(&mut EncryptedSecretRecord); 4] = [
            |r| r.environment = Environment::Development.as_u8(),
            |r| r.secret_type = SecretType::Token.as_u8(),
            |r| r.expires_at = Some("2099-01-01T00:00:00+00:00".into()),
            |r| r.expires_at = None,
        ];
        for tamper in tamperings {
            let (_dir, mut vault) = open_temp();
            vault.create("super-secret-password").unwrap();
            let saved = vault
                .save_secret(SecretDraft {
                    expires_at: Some("2027-01-01T00:00:00+00:00".into()),
                    ..sample_draft()
                })
                .unwrap();
            let mut record = raw_secret(&vault, &saved.id);
            tamper(&mut record);
            overwrite_raw(&vault, &record);
            assert_tampered(&vault, &saved.id);
        }
    }

    #[test]
    fn version_metadata_tampering_is_detected() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let saved = vault.save_secret(sample_draft()).unwrap();
        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                title: "Renamed".into(),
                ..sample_draft()
            })
            .unwrap();
        let secret = raw_secret(&vault, &saved.id);
        let mut version = vault.store.get_version(&saved.id, 1).unwrap().unwrap();
        version.environment = Environment::Development.as_u8();
        vault.store.purge_secret(&saved.id).unwrap();
        vault.store.insert_secret(&secret).unwrap();
        vault.store.insert_version(&version, VERSION_CAP).unwrap();
        assert!(matches!(
            vault.list_versions(&saved.id).unwrap_err(),
            CoreError::TamperDetected
        ));
    }

    #[test]
    fn ciphertext_corruption_is_detected() {
        let corruptions: [fn(&mut Vec<u8>); 4] = [
            |c| {
                let last = c.len() - 1;
                c[last] ^= 0x01;
            },
            |c| c[0] ^= 0x80,
            |c| c.truncate(lockbox_crypto::NONCE_LEN),
            |c| c.clear(),
        ];
        for corrupt in corruptions {
            let (_dir, mut vault) = open_temp();
            vault.create("super-secret-password").unwrap();
            let saved = vault.save_secret(sample_draft()).unwrap();
            let mut record = raw_secret(&vault, &saved.id);
            corrupt(&mut record.encrypted_content);
            overwrite_raw(&vault, &record);
            assert!(matches!(
                vault.get_secret(&saved.id).unwrap_err(),
                CoreError::TamperDetected
            ));

            let mut record = raw_secret(&vault, &saved.id);
            corrupt(&mut record.encrypted_title);
            overwrite_raw(&vault, &record);
            assert_tampered(&vault, &saved.id);
        }
    }

    /// Rewrites a row as an AAD-version-1 vault would have stored it.
    fn downgrade_to_v1(vault: &mut VaultService, id: &str) {
        let key = *vault.require_key().unwrap();
        let record = raw_secret(vault, id);
        let legacy = Binding {
            aad_version: 1,
            ..Binding::of_secret(&record)
        };
        let sealed = Plain::of_secret(&key, &record)
            .unwrap()
            .seal(&key, legacy)
            .unwrap();
        let secret = EncryptedSecretRecord {
            encrypted_title: sealed.title,
            encrypted_project: sealed.project,
            encrypted_content: sealed.content,
            encrypted_notes: sealed.notes,
            encrypted_url: sealed.url,
            aad_version: 1,
            ..record
        };
        let mut versions = Vec::new();
        for version in vault.store.list_versions(id).unwrap() {
            let legacy = Binding {
                aad_version: 1,
                ..Binding::of_version(&version)
            };
            let sealed = Plain::of_version(&key, &version)
                .unwrap()
                .seal(&key, legacy)
                .unwrap();
            versions.push(EncryptedVersionRecord {
                encrypted_title: sealed.title,
                encrypted_project: sealed.project,
                encrypted_content: sealed.content,
                encrypted_notes: sealed.notes,
                encrypted_url: sealed.url,
                aad_version: 1,
                ..version
            });
        }
        vault
            .store
            .rewrite_ciphertexts(&[secret], &versions)
            .unwrap();
    }

    #[test]
    fn legacy_rows_still_open_and_upgrade_on_unlock() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let saved = vault
            .save_secret(SecretDraft {
                notes: "legacy note".into(),
                url: "https://example.com".into(),
                expires_at: Some("2027-01-01T00:00:00+00:00".into()),
                ..sample_draft()
            })
            .unwrap();
        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                title: "Renamed".into(),
                ..sample_draft()
            })
            .unwrap();
        downgrade_to_v1(&mut vault, &saved.id);
        assert_eq!(raw_secret(&vault, &saved.id).aad_version, 1);

        let before = vault.get_secret(&saved.id).unwrap();
        assert_eq!(before.title, "Renamed");
        assert_eq!(
            vault.list_versions(&saved.id).unwrap()[0].notes,
            "legacy note"
        );
        assert_eq!(
            vault.search_secret_text("key").unwrap(),
            vec![saved.id.clone()]
        );

        vault.lock();
        vault.unlock("super-secret-password").unwrap();
        assert_eq!(raw_secret(&vault, &saved.id).aad_version, AAD_VERSION);
        assert!(vault
            .store
            .list_all_versions()
            .unwrap()
            .iter()
            .all(|v| v.aad_version == AAD_VERSION));
        let after = vault.get_secret(&saved.id).unwrap();
        assert_eq!(after.fields, before.fields);
        assert_eq!(after.updated_at, before.updated_at);
        assert_eq!(
            vault.list_versions(&saved.id).unwrap()[0].notes,
            "legacy note"
        );

        let mut record = raw_secret(&vault, &saved.id);
        record.aad_version = 1;
        overwrite_raw(&vault, &record);
        assert_tampered(&vault, &saved.id);
    }

    #[test]
    fn password_rotation_upgrades_legacy_rows() {
        let (_dir, mut vault) = open_temp();
        vault.create("original-password").unwrap();
        let saved = vault.save_secret(sample_draft()).unwrap();
        downgrade_to_v1(&mut vault, &saved.id);
        vault
            .change_password("original-password", "next-password-long")
            .unwrap();
        assert_eq!(raw_secret(&vault, &saved.id).aad_version, AAD_VERSION);
        assert_eq!(
            vault.get_secret(&saved.id).unwrap().fields[0].value,
            "sk_live_123"
        );
    }

    #[test]
    fn out_of_range_kdf_parameters_are_rejected() {
        let tamperings: [fn(&mut VaultMetaRecord); 4] = [
            |m| m.argon2_memory_kib = u32::MAX,
            |m| m.argon2_iterations = 1_000,
            |m| m.argon2_parallelism = 0,
            |m| m.argon2_memory_kib = 4,
        ];
        for tamper in tamperings {
            let (_dir, mut vault) = open_temp();
            vault.create("super-secret-password").unwrap();
            let mut meta = vault.store.load_vault_meta().unwrap().unwrap();
            tamper(&mut meta);
            vault.store.rotate_vault(&meta, &[], &[]).unwrap();
            vault.lock();
            assert!(matches!(
                vault.unlock("super-secret-password").unwrap_err(),
                CoreError::TamperDetected
            ));
        }
    }

    #[test]
    fn unlock_purges_expired_trash() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let old = vault.save_secret(sample_draft()).unwrap();
        let recent = vault.save_secret(sample_draft()).unwrap();
        let long_ago = (Utc::now() - chrono::Duration::days(TRASH_RETENTION_DAYS + 1)).to_rfc3339();
        vault.store.trash_secret(&old.id, &long_ago).unwrap();
        vault.delete_secret(&recent.id).unwrap();

        vault.lock();
        vault.unlock("super-secret-password").unwrap();
        let trash = vault.list_trash().unwrap();
        assert_eq!(trash.len(), 1);
        assert_eq!(trash[0].id, recent.id);
        assert!(matches!(
            vault.get_secret(&old.id).unwrap_err(),
            CoreError::SecretNotFound
        ));
    }

    #[test]
    fn state_transitions_report_invalid_state() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let saved = vault.save_secret(sample_draft()).unwrap();
        vault.delete_secret(&saved.id).unwrap();
        assert!(matches!(
            vault.delete_secret(&saved.id).unwrap_err(),
            CoreError::InvalidState(_)
        ));
        assert!(matches!(
            vault.archive_secret(&saved.id).unwrap_err(),
            CoreError::InvalidState(_)
        ));
        assert!(matches!(
            vault.archive_secret("missing").unwrap_err(),
            CoreError::SecretNotFound
        ));
    }

    #[test]
    fn search_normalizes_unicode() {
        let (_dir, mut vault) = open_temp();
        vault.create("super-secret-password").unwrap();
        let noted = vault
            .save_secret(SecretDraft {
                notes: "Rotate the cafe\u{301} Wi-Fi".into(),
                ..sample_draft()
            })
            .unwrap();
        let named = vault
            .save_secret(SecretDraft {
                fields: vec![SecretField {
                    name: "\u{FF37}\u{FF45}\u{FF42}hook".into(),
                    value: "x".into(),
                    hidden: true,
                }],
                ..sample_draft()
            })
            .unwrap();

        assert_eq!(
            vault.search_secret_text("CAF\u{C9}").unwrap(),
            vec![noted.id]
        );
        assert_eq!(vault.search_secret_text("webhook").unwrap(), vec![named.id]);
    }

    #[test]
    fn validate_backup_is_read_only_and_checks_contents() {
        let (dir, mut vault) = open_temp();
        let empty = dir.path().join("empty.db");
        drop(VaultService::open_with_kdf(&empty, weak_kdf()).unwrap());
        assert!(matches!(
            VaultService::validate_backup_with_kdf(&empty, weak_kdf()).unwrap_err(),
            CoreError::NotInitialized
        ));

        assert!(matches!(
            vault
                .export_backup(dir.path().join("x.db").to_str().unwrap())
                .unwrap_err(),
            CoreError::Locked
        ));

        vault.create("super-secret-password").unwrap();
        let backup = dir.path().join("backup.lockboxbackup");
        vault.export_backup(backup.to_str().unwrap()).unwrap();
        vault.save_secret(sample_draft()).unwrap();
        vault.export_backup(backup.to_str().unwrap()).unwrap();

        VaultService::validate_backup_with_kdf(&backup, weak_kdf()).unwrap();
        assert!(!dir.path().join("backup.db.lock").exists());
        assert!(matches!(
            VaultService::validate_backup(&backup).unwrap_err(),
            CoreError::TamperDetected
        ));

        let mut restored = VaultService::open_with_kdf(&backup, weak_kdf()).unwrap();
        restored.unlock("super-secret-password").unwrap();
        assert_eq!(restored.list_secrets().unwrap().len(), 1);
    }
}
