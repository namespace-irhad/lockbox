use crate::sealing::{map_decrypt_failure, reseal_secret, reseal_version};
use crate::session_key::SessionKey;
use crate::{CoreError, CoreResult};
use chrono::Utc;
use lockbox_crypto::{
    decode_recovery, decrypt, derive_password_key, encode_recovery, encrypt,
    generate_recovery_secret, generate_salt, generate_vault_key, recovery_kek, unwrap_key,
    wrap_key, Argon2Config, DEVICE_AAD, KEY_LEN, PASSWORD_AAD, RECOVERY_AAD, RECOVERY_SECRET_LEN,
    SALT_LEN,
};
use lockbox_store::{Store, VaultMetaRecord};
use std::path::Path;
use zeroize::Zeroizing;

pub const MIN_MASTER_PASSWORD_LEN: u32 = 15;
pub const TRASH_RETENTION_DAYS: u32 = 30;
const UI_STATE_AAD: &[u8] = b"lockbox-ui-state-v1";

#[derive(Debug, Clone)]
pub struct VaultStatus {
    pub initialized: bool,
    pub unlocked: bool,
    pub has_recovery: bool,
    pub has_device_key: bool,
}

pub struct VaultService {
    pub(crate) store: Store,
    session: Option<SessionKey>,
    kdf_for_new_passwords: Argon2Config,
}

impl VaultService {
    pub fn open(path: impl AsRef<Path>) -> CoreResult<Self> {
        Self::open_with_kdf(path, Argon2Config::default())
    }

    pub(crate) fn open_with_kdf(
        path: impl AsRef<Path>,
        kdf_for_new_passwords: Argon2Config,
    ) -> CoreResult<Self> {
        Ok(Self {
            store: Store::open(path)?,
            session: None,
            kdf_for_new_passwords,
        })
    }

    pub fn validate_backup(path: impl AsRef<Path>) -> CoreResult<()> {
        let meta = Store::probe(path)?.ok_or(CoreError::NotInitialized)?;
        validated_kdf(&meta).map(drop)
    }

    pub fn restore(path: &Path, backup: &Path, set_aside: &Path) -> CoreResult<Self> {
        Self::validate_backup(backup)?;
        Ok(Self {
            store: Store::restore(path, backup, set_aside)?,
            session: None,
            kdf_for_new_passwords: Argon2Config::default(),
        })
    }

    pub fn status(&self) -> CoreResult<VaultStatus> {
        let flags = self.store.vault_flags()?;
        Ok(VaultStatus {
            initialized: flags.initialized,
            unlocked: self.session.is_some(),
            has_recovery: flags.has_recovery,
            has_device_key: flags.has_device_key,
        })
    }

    pub fn create(&mut self, master_password: &str) -> CoreResult<()> {
        require_strong(master_password)?;
        if self.store.vault_flags()?.initialized {
            return Err(CoreError::AlreadyInitialized);
        }
        let vault_key = generate_vault_key();
        self.store
            .insert_vault_meta(&self.password_meta(master_password, &vault_key)?)?;
        self.start_session(&vault_key);
        Ok(())
    }

    pub fn unlock(&mut self, master_password: &str) -> CoreResult<()> {
        if master_password.is_empty() {
            return Err(CoreError::InvalidInput("master password cannot be empty"));
        }
        let vault_key = self.unwrap_with_password(master_password)?;
        self.start_session_after_unlock(&vault_key);
        Ok(())
    }

    pub fn unlock_with_recovery(&mut self, code: &str) -> CoreResult<()> {
        let secret = decode_recovery(code).map_err(|_| CoreError::InvalidRecoveryCode)?;
        let wrap = self
            .require_meta()?
            .wrapped_vault_key_recovery
            .ok_or(CoreError::RecoveryNotConfigured)?;
        let vault_key = unwrap_key(&recovery_kek(&secret), &wrap, RECOVERY_AAD)
            .map_err(|_| CoreError::InvalidRecoveryCode)?;
        self.start_session_after_unlock(&vault_key);
        Ok(())
    }

    pub fn unlock_with_device_key(&mut self, device_key: &[u8]) -> CoreResult<()> {
        let kek = device_kek(device_key)?;
        let wrap = self
            .require_meta()?
            .wrapped_vault_key_device
            .ok_or(CoreError::DeviceKeyNotConfigured)?;
        let vault_key =
            unwrap_key(&kek, &wrap, DEVICE_AAD).map_err(|_| CoreError::InvalidDeviceKey)?;
        self.start_session_after_unlock(&vault_key);
        Ok(())
    }

    pub fn generate_recovery_code(&self) -> CoreResult<String> {
        let vault_key = self.require_key()?;
        if self.store.vault_flags()?.has_recovery {
            return Err(CoreError::InvalidState(
                "a recovery key is already set up, so replacing it needs the master password",
            ));
        }
        let secret = generate_recovery_secret();
        let wrap = wrap_key(&recovery_kek(&secret), vault_key, RECOVERY_AAD)?;
        self.store.set_recovery_wrap(Some(&wrap), &now_iso())?;
        Ok(encode_recovery(&secret))
    }

    pub fn replace_recovery_code(&mut self, master_password: &str) -> CoreResult<String> {
        self.require_key()?;
        self.verify_password(master_password)?;
        let secret = generate_recovery_secret();
        self.rotate_vault_key(master_password, Some(&secret))?;
        Ok(encode_recovery(&secret))
    }

    pub fn enroll_device_key(&self, device_key: &[u8]) -> CoreResult<()> {
        let vault_key = self.require_key()?;
        let kek = device_kek(device_key)?;
        let wrap = wrap_key(&kek, vault_key, DEVICE_AAD)?;
        self.store.set_device_wrap(Some(&wrap), &now_iso())?;
        Ok(())
    }

    pub fn disable_device_key(&self) -> CoreResult<()> {
        self.store.set_device_wrap(None, &now_iso())?;
        Ok(())
    }

    pub fn change_password(&mut self, current: &str, new: &str) -> CoreResult<()> {
        self.verify_password(current)?;
        self.reset_password(new)
    }

    pub fn reset_password(&mut self, new_password: &str) -> CoreResult<()> {
        self.require_key()?;
        require_strong(new_password)?;
        self.rotate_vault_key(new_password, None)
    }

    fn rotate_vault_key(
        &mut self,
        password: &str,
        recovery_secret: Option<&[u8; RECOVERY_SECRET_LEN]>,
    ) -> CoreResult<()> {
        let old_key = self.require_key()?;
        let new_key = generate_vault_key();
        let secrets = self
            .store
            .list_all_secrets()?
            .into_iter()
            .map(|record| reseal_secret(old_key, &new_key, record))
            .collect::<CoreResult<Vec<_>>>()?;
        let versions = self
            .store
            .list_all_versions()?
            .into_iter()
            .map(|record| reseal_version(old_key, &new_key, record))
            .collect::<CoreResult<Vec<_>>>()?;
        let readable_ui_state = self
            .store
            .ui_state()?
            .and_then(|sealed| open_ui_state(old_key, &sealed).ok());
        let ui_state = match readable_ui_state {
            Some(state) => seal_ui_state(&new_key, &state)?,
            None => None,
        };
        let mut meta = self.password_meta(password, &new_key)?;
        meta.wrapped_vault_key_recovery = recovery_secret
            .map(|secret| wrap_key(&recovery_kek(secret), &new_key, RECOVERY_AAD))
            .transpose()?;
        self.store
            .rotate_vault(&meta, ui_state.as_deref(), &secrets, &versions)?;
        self.start_session(&new_key);
        Ok(())
    }

    pub fn ui_state(&self) -> CoreResult<String> {
        let key = self.require_key()?;
        match self.store.ui_state()? {
            Some(sealed) => open_ui_state(key, &sealed),
            None => Ok(String::new()),
        }
    }

    pub fn set_ui_state(&self, state: &str) -> CoreResult<()> {
        let key = self.require_key()?;
        self.store
            .set_ui_state(seal_ui_state(key, state)?.as_deref())?;
        Ok(())
    }

    pub fn export_backup(&self, destination: impl AsRef<Path>) -> CoreResult<()> {
        self.require_key()?;
        self.store.backup_to(destination.as_ref())?;
        Ok(())
    }

    pub fn lock(&mut self) {
        self.session = None;
    }

    pub(crate) fn require_key(&self) -> CoreResult<&[u8; KEY_LEN]> {
        self.session.as_deref().ok_or(CoreError::Locked)
    }

    fn require_meta(&self) -> CoreResult<VaultMetaRecord> {
        self.store
            .get_vault_meta()?
            .ok_or(CoreError::NotInitialized)
    }

    fn password_meta(
        &self,
        password: &str,
        vault_key: &[u8; KEY_LEN],
    ) -> CoreResult<VaultMetaRecord> {
        let kdf = self.kdf_for_new_passwords;
        let salt = generate_salt();
        let password_key = derive_password_key(password, &salt, kdf)?;
        let now = now_iso();
        Ok(VaultMetaRecord {
            salt: salt.to_vec(),
            argon2_memory_kib: kdf.memory_kib,
            argon2_iterations: kdf.iterations,
            argon2_parallelism: kdf.parallelism,
            wrapped_vault_key_pw: wrap_key(&password_key, vault_key, PASSWORD_AAD)?,
            wrapped_vault_key_recovery: None,
            wrapped_vault_key_device: None,
            created_at: now.clone(),
            updated_at: now,
        })
    }

    fn verify_password(&self, password: &str) -> CoreResult<()> {
        self.unwrap_with_password(password).map(drop)
    }

    fn unwrap_with_password(&self, password: &str) -> CoreResult<Zeroizing<[u8; KEY_LEN]>> {
        let meta = self.require_meta()?;
        let kdf = validated_kdf(&meta)?;
        let password_key = derive_password_key(password, &meta.salt, kdf)?;
        unwrap_key(&password_key, &meta.wrapped_vault_key_pw, PASSWORD_AAD)
            .map_err(|err| map_decrypt_failure(err, CoreError::InvalidPassword))
    }

    fn start_session(&mut self, vault_key: &[u8; KEY_LEN]) {
        self.lock();
        self.session = Some(SessionKey::new(vault_key));
    }

    fn start_session_after_unlock(&mut self, vault_key: &[u8; KEY_LEN]) {
        self.start_session(vault_key);
        self.purge_expired_trash_if_possible();
    }

    fn purge_expired_trash_if_possible(&self) {
        let retention = chrono::Duration::days(i64::from(TRASH_RETENTION_DAYS));
        let cutoff = (Utc::now() - retention).to_rfc3339();
        self.store.purge_trashed_before(&cutoff).ok();
    }
}

pub(crate) fn now_iso() -> String {
    Utc::now().to_rfc3339()
}

fn require_strong(password: &str) -> CoreResult<()> {
    if password.chars().count() < MIN_MASTER_PASSWORD_LEN as usize {
        return Err(CoreError::WeakPassword);
    }
    Ok(())
}

fn validated_kdf(meta: &VaultMetaRecord) -> CoreResult<Argon2Config> {
    let kdf = Argon2Config {
        memory_kib: meta.argon2_memory_kib,
        iterations: meta.argon2_iterations,
        parallelism: meta.argon2_parallelism,
    };
    if meta.salt.len() != SALT_LEN || !kdf.is_within_bounds() {
        return Err(CoreError::TamperDetected);
    }
    Ok(kdf)
}

fn seal_ui_state(key: &[u8; KEY_LEN], state: &str) -> CoreResult<Option<Vec<u8>>> {
    if state.is_empty() {
        return Ok(None);
    }
    Ok(Some(encrypt(key, state.as_bytes(), UI_STATE_AAD)?))
}

fn open_ui_state(key: &[u8; KEY_LEN], sealed: &[u8]) -> CoreResult<String> {
    let bytes = decrypt(key, sealed, UI_STATE_AAD)
        .map_err(|err| map_decrypt_failure(err, CoreError::TamperDetected))?;
    String::from_utf8(bytes).map_err(|_| CoreError::TamperDetected)
}

fn device_kek(device_key: &[u8]) -> CoreResult<Zeroizing<[u8; KEY_LEN]>> {
    if device_key.len() != KEY_LEN {
        return Err(CoreError::InvalidInput("device key must be 32 bytes"));
    }
    let mut kek = Zeroizing::new([0_u8; KEY_LEN]);
    kek.copy_from_slice(device_key);
    Ok(kek)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_support::{
        open_temp, rename, sample_draft, test_kdf, unlocked_vault, NEXT_PASSWORD, TEST_KEY,
        TEST_PASSWORD,
    };
    use crate::{Environment, SecretDraft, SecretType};
    use tempfile::tempdir;

    const V4_FIXTURE_PASSWORD: &str = "fixture-master-password";
    const V4_FIXTURE_RECOVERY_CODE: &str = "36HZ-CTL7-LBZH-OJOF-GPJG-IHKF-UV5M-6VAV";
    const V4_FIXTURE_DEVICE_KEY: [u8; KEY_LEN] = [7; KEY_LEN];
    const V4_FIXTURE_TRASHED_ID: &str = "a8441bbd-228a-44e2-9375-c2701a9205e2";

    #[test]
    fn v4_fixture_vault_opens_and_stays_usable_after_edits_and_rotation() {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let fixture = Path::new(env!("CARGO_MANIFEST_DIR")).join("fixtures/vault-v4.lockboxbackup");
        std::fs::copy(fixture, &path).unwrap();
        VaultService::validate_backup(&path).unwrap();

        let mut vault = VaultService::open(&path).unwrap();
        let aad_versions = |vault: &VaultService| {
            let secrets = vault.store.list_all_secrets().unwrap();
            let versions = vault.store.list_all_versions().unwrap();
            secrets
                .iter()
                .map(|record| record.aad_version)
                .chain(versions.iter().map(|record| record.aad_version))
                .collect::<Vec<_>>()
        };
        assert!(aad_versions(&vault).iter().all(|version| *version == 2));
        vault.store.restore_secret(V4_FIXTURE_TRASHED_ID).unwrap();
        vault
            .store
            .trash_secret(V4_FIXTURE_TRASHED_ID, &now_iso())
            .unwrap();
        let status = vault.status().unwrap();
        assert!(status.initialized && status.has_recovery && status.has_device_key);
        assert!(matches!(
            vault.unlock("not-the-fixture-password").unwrap_err(),
            CoreError::InvalidPassword
        ));
        vault.unlock(V4_FIXTURE_PASSWORD).unwrap();

        let listed = vault.list_secrets().unwrap();
        assert_eq!(listed.len(), 1);
        let live = vault.get_secret(&listed[0].id).unwrap();
        assert_eq!(live.title, "Stripe Live");
        assert_eq!(live.space, crate::DEFAULT_SPACE);
        assert_eq!(live.folder, "Work");
        assert_eq!(live.environment, Environment::Production);
        assert_eq!(live.secret_type, SecretType::ApiKey);
        assert_eq!(live.fields[0].name, "key");
        assert_eq!(live.fields[0].value, "sk_live_123");
        assert_eq!(live.notes, "rotate quarterly");
        assert_eq!(live.url, "https://dashboard.stripe.com");
        assert_eq!(
            live.expires_at.as_deref(),
            Some("2027-01-01T00:00:00+00:00")
        );

        let versions = vault.list_versions(&live.id).unwrap();
        assert_eq!(versions.len(), 1);
        assert_eq!(versions[0].title, "Stripe");
        assert_eq!(versions[0].space, crate::DEFAULT_SPACE);
        assert_eq!(versions[0].fields[0].value, "sk_live_123");

        let trashed = vault.list_trashed().unwrap();
        assert_eq!(trashed.len(), 1);
        assert_eq!(trashed[0].title, "Trashed");
        assert_eq!(trashed[0].secret_type, SecretType::EnvFile);
        let archived = vault.list_archived().unwrap();
        assert_eq!(archived.len(), 1);
        assert_eq!(archived[0].title, "Archived");
        assert_eq!(archived[0].environment, Environment::Staging);

        vault.lock();
        vault
            .unlock_with_recovery(V4_FIXTURE_RECOVERY_CODE)
            .unwrap();
        vault.lock();
        vault
            .unlock_with_device_key(&V4_FIXTURE_DEVICE_KEY)
            .unwrap();

        rename(&vault, &live.id, "Stripe Rotated");
        vault
            .change_password(V4_FIXTURE_PASSWORD, NEXT_PASSWORD)
            .unwrap();
        let upgraded = aad_versions(&vault);
        assert_eq!(upgraded.len(), 5);
        assert!(upgraded
            .iter()
            .all(|version| *version == crate::sealing::AAD_VERSION));
        drop(vault);

        let mut reopened = VaultService::open(&path).unwrap();
        reopened.unlock(NEXT_PASSWORD).unwrap();
        let rotated = reopened.get_secret(&live.id).unwrap();
        assert_eq!(rotated.title, "Stripe Rotated");
        assert_eq!(rotated.space, "Acme");
        let versions = reopened.list_versions(&live.id).unwrap();
        assert_eq!(versions.len(), 2);
        assert_eq!(versions[0].space, crate::DEFAULT_SPACE);
    }

    #[test]
    fn fresh_vault_round_trips_across_reopen() {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let mut vault = VaultService::open_with_kdf(&path, test_kdf()).unwrap();
        vault.create(TEST_PASSWORD).unwrap();
        let saved = vault
            .save_secret(SecretDraft {
                notes: "rotate quarterly".into(),
                url: "https://dashboard.stripe.com".into(),
                expires_at: Some("2027-01-01T00:00:00+00:00".into()),
                ..sample_draft()
            })
            .unwrap();
        drop(vault);

        VaultService::validate_backup(&path).unwrap();
        let mut reopened = VaultService::open(&path).unwrap();
        reopened.unlock(TEST_PASSWORD).unwrap();
        let loaded = reopened.get_secret(&saved.id).unwrap();
        assert_eq!(loaded.title, "Stripe");
        assert_eq!(loaded.space, "Acme");
        assert_eq!(loaded.folder, "Work");
        assert_eq!(loaded.fields, saved.fields);
        assert_eq!(loaded.notes, "rotate quarterly");
        assert_eq!(loaded.url, "https://dashboard.stripe.com");
        assert_eq!(loaded.expires_at, saved.expires_at);
    }

    #[test]
    fn create_unlock_and_crud() {
        let (_dir, mut vault) = open_temp();
        assert!(!vault.status().unwrap().initialized);
        assert!(matches!(
            vault.unlock(TEST_PASSWORD).unwrap_err(),
            CoreError::NotInitialized
        ));

        vault.create(TEST_PASSWORD).unwrap();
        assert!(vault.status().unwrap().initialized);
        assert!(vault.status().unwrap().unlocked);
        assert!(matches!(
            vault.create(TEST_PASSWORD).unwrap_err(),
            CoreError::AlreadyInitialized
        ));

        vault.lock();
        assert!(matches!(
            vault.unlock("wrong-password-xx").unwrap_err(),
            CoreError::InvalidPassword
        ));
        assert!(matches!(
            vault.unlock("").unwrap_err(),
            CoreError::InvalidInput(_)
        ));
        vault.unlock(TEST_PASSWORD).unwrap();
        assert!(vault.status().unwrap().unlocked);

        let saved = vault.save_secret(sample_draft()).unwrap();

        let listed = vault.list_secrets().unwrap();
        assert_eq!(listed.len(), 1);
        assert_eq!(listed[0].title, "Stripe");

        let loaded = vault.get_secret(&saved.id).unwrap();
        assert_eq!(loaded.fields[0].value, "sk_live_123");

        rename(&vault, &saved.id, "Stripe Live");
        assert_eq!(vault.get_secret(&saved.id).unwrap().title, "Stripe Live");

        vault.trash_secret(&saved.id).unwrap();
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
        vault.create(TEST_PASSWORD).unwrap();
        assert!(matches!(
            vault.reset_password("short").unwrap_err(),
            CoreError::WeakPassword
        ));
    }

    #[test]
    fn recovery_code_unlocks_vault() {
        let (_dir, mut vault) = unlocked_vault();
        assert!(!vault.status().unwrap().has_recovery);

        let code = vault.generate_recovery_code().unwrap();
        assert!(vault.status().unwrap().has_recovery);

        vault.lock();
        assert!(matches!(
            vault.generate_recovery_code().unwrap_err(),
            CoreError::Locked
        ));
        assert!(matches!(
            vault.unlock_with_recovery("AAAA-BBBB").unwrap_err(),
            CoreError::InvalidRecoveryCode
        ));
        vault.unlock_with_recovery(&code).unwrap();
        assert!(vault.status().unwrap().unlocked);
        assert!(matches!(
            vault.generate_recovery_code().unwrap_err(),
            CoreError::InvalidState(_)
        ));
    }

    #[test]
    fn replacing_the_recovery_key_rotates_the_vault_key() {
        let (_dir, mut vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let code = vault.generate_recovery_code().unwrap();
        vault.enroll_device_key(&TEST_KEY).unwrap();
        let old_key = *vault.require_key().unwrap();

        assert!(matches!(
            vault
                .replace_recovery_code("wrong-password-xx")
                .unwrap_err(),
            CoreError::InvalidPassword
        ));
        let newer = vault.replace_recovery_code(TEST_PASSWORD).unwrap();
        assert_ne!(newer, code);
        assert_ne!(*vault.require_key().unwrap(), old_key);
        assert!(matches!(
            crate::sealing::decrypt_secret(
                &old_key,
                vault.store.get_secret(&saved.id).unwrap().unwrap()
            )
            .unwrap_err(),
            CoreError::TamperDetected
        ));
        let status = vault.status().unwrap();
        assert!(status.unlocked && status.has_recovery && !status.has_device_key);

        vault.lock();
        assert!(matches!(
            vault.unlock_with_recovery(&code).unwrap_err(),
            CoreError::InvalidRecoveryCode
        ));
        vault.unlock_with_recovery(&newer).unwrap();
        assert_eq!(
            vault.get_secret(&saved.id).unwrap().fields[0].value,
            "sk_live_123"
        );
        vault.lock();
        vault.unlock(TEST_PASSWORD).unwrap();

        vault.lock();
        assert!(matches!(
            vault.replace_recovery_code(TEST_PASSWORD).unwrap_err(),
            CoreError::Locked
        ));
    }

    #[test]
    fn recovery_unlock_needs_a_configured_recovery_key() {
        let (_dir, mut vault) = unlocked_vault();
        vault.lock();
        assert!(matches!(
            vault
                .unlock_with_recovery("AAAA-AAAA-AAAA-AAAA-AAAA-AAAA-AAAA-AAAA")
                .unwrap_err(),
            CoreError::RecoveryNotConfigured
        ));
    }

    #[test]
    fn device_key_unlocks_vault() {
        let (_dir, mut vault) = unlocked_vault();
        let device_key = TEST_KEY;

        vault.enroll_device_key(&device_key).unwrap();
        assert!(vault.status().unwrap().has_device_key);

        vault.lock();
        assert!(matches!(
            vault.unlock_with_device_key(&[8_u8; KEY_LEN]).unwrap_err(),
            CoreError::InvalidDeviceKey
        ));
        vault.unlock_with_device_key(&device_key).unwrap();

        vault.lock();
        vault.disable_device_key().unwrap();
        assert!(!vault.status().unwrap().has_device_key);
        assert!(matches!(
            vault.unlock_with_device_key(&device_key).unwrap_err(),
            CoreError::DeviceKeyNotConfigured
        ));
    }

    #[test]
    fn device_key_must_be_key_sized_and_enrolled_while_unlocked() {
        let (_dir, mut vault) = unlocked_vault();
        assert!(matches!(
            vault.enroll_device_key(&[7_u8; 16]).unwrap_err(),
            CoreError::InvalidInput(_)
        ));
        assert!(matches!(
            vault.unlock_with_device_key(&[7_u8; 33]).unwrap_err(),
            CoreError::InvalidInput(_)
        ));
        vault.lock();
        assert!(matches!(
            vault.enroll_device_key(&TEST_KEY).unwrap_err(),
            CoreError::Locked
        ));
    }

    #[test]
    fn password_rotation_reencrypts_and_invalidates_other_wraps() {
        let (_dir, mut vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let recovery = vault.generate_recovery_code().unwrap();
        vault.enroll_device_key(&TEST_KEY).unwrap();
        let before = vault.get_secret(&saved.id).unwrap();
        let ciphertext_before = vault.store.get_secret(&saved.id).unwrap().unwrap();

        assert!(matches!(
            vault
                .change_password("wrong-password!", NEXT_PASSWORD)
                .unwrap_err(),
            CoreError::InvalidPassword
        ));
        vault.change_password(TEST_PASSWORD, NEXT_PASSWORD).unwrap();

        let status = vault.status().unwrap();
        assert!(status.unlocked && !status.has_recovery && !status.has_device_key);

        let after = vault.get_secret(&saved.id).unwrap();
        assert_eq!(after.fields, before.fields);
        assert_eq!(after.updated_at, before.updated_at);
        let ciphertext_after = vault.store.get_secret(&saved.id).unwrap().unwrap();
        assert_ne!(
            ciphertext_after.encrypted.content,
            ciphertext_before.encrypted.content
        );

        vault.lock();
        assert!(matches!(
            vault.unlock(TEST_PASSWORD).unwrap_err(),
            CoreError::InvalidPassword
        ));
        assert!(matches!(
            vault.unlock_with_recovery(&recovery).unwrap_err(),
            CoreError::RecoveryNotConfigured
        ));
        assert!(matches!(
            vault.unlock_with_device_key(&TEST_KEY).unwrap_err(),
            CoreError::DeviceKeyNotConfigured
        ));
        vault.unlock(NEXT_PASSWORD).unwrap();
        assert_eq!(
            vault.get_secret(&saved.id).unwrap().fields[0].value,
            "sk_live_123"
        );
    }

    #[test]
    fn rotation_preserves_trash_and_versions() {
        let (_dir, mut vault) = unlocked_vault();
        let kept = vault.save_secret(sample_draft()).unwrap();
        rename(&vault, &kept.id, "Renamed");
        let trashed = vault
            .save_secret(SecretDraft {
                title: "Trashed".into(),
                ..sample_draft()
            })
            .unwrap();
        vault.trash_secret(&trashed.id).unwrap();

        vault.change_password(TEST_PASSWORD, NEXT_PASSWORD).unwrap();
        vault.lock();
        vault.unlock(NEXT_PASSWORD).unwrap();

        let versions = vault.list_versions(&kept.id).unwrap();
        assert_eq!(versions.len(), 1);
        assert_eq!(versions[0].title, "Stripe");
        let trash = vault.list_trashed().unwrap();
        assert_eq!(trash.len(), 1);
        assert_eq!(trash[0].title, "Trashed");
        assert_eq!(
            vault.get_secret(&trashed.id).unwrap().fields[0].value,
            "sk_live_123"
        );
    }

    #[test]
    fn reset_password_requires_unlock() {
        let (_dir, mut vault) = unlocked_vault();
        vault.lock();
        assert!(matches!(
            vault.reset_password(NEXT_PASSWORD).unwrap_err(),
            CoreError::Locked
        ));
    }

    #[test]
    fn backup_exports_portable_vault() {
        let (dir, mut vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let recovery = vault.generate_recovery_code().unwrap();
        vault.enroll_device_key(&TEST_KEY).unwrap();

        let backup_path = dir.path().join("backup.lockboxbackup");
        vault.export_backup(&backup_path).unwrap();

        let mut restored = VaultService::open(&backup_path).unwrap();
        let status = restored.status().unwrap();
        assert!(status.initialized && status.has_recovery && !status.has_device_key);

        restored.unlock(TEST_PASSWORD).unwrap();
        assert_eq!(
            restored.get_secret(&saved.id).unwrap().fields[0].value,
            "sk_live_123"
        );
        restored.lock();
        restored.unlock_with_recovery(&recovery).unwrap();

        vault.lock();
        assert!(matches!(
            vault.export_backup(dir.path().join("x.db")).unwrap_err(),
            CoreError::Locked
        ));
    }

    #[test]
    fn ui_state_is_sealed_and_follows_key_rotation_and_backups() {
        let (dir, mut vault) = unlocked_vault();
        assert_eq!(vault.ui_state().unwrap(), "");
        vault
            .set_ui_state(r#"{"folders":["Secret Project"]}"#)
            .unwrap();
        let sealed = vault.store.ui_state().unwrap().unwrap();
        assert!(!sealed.windows(6).any(|window| window == b"Secret"));

        vault.change_password(TEST_PASSWORD, NEXT_PASSWORD).unwrap();
        assert_ne!(vault.store.ui_state().unwrap().unwrap(), sealed);
        assert_eq!(
            vault.ui_state().unwrap(),
            r#"{"folders":["Secret Project"]}"#
        );

        let backup = dir.path().join("backup.lockboxbackup");
        vault.export_backup(&backup).unwrap();
        let mut restored = VaultService::open(&backup).unwrap();
        restored.unlock(NEXT_PASSWORD).unwrap();
        assert_eq!(
            restored.ui_state().unwrap(),
            r#"{"folders":["Secret Project"]}"#
        );

        vault.set_ui_state("").unwrap();
        assert_eq!(vault.store.ui_state().unwrap(), None);
        vault.lock();
        assert!(matches!(vault.ui_state().unwrap_err(), CoreError::Locked));
        assert!(matches!(
            vault.set_ui_state("x").unwrap_err(),
            CoreError::Locked
        ));
    }

    #[test]
    fn tampered_ui_state_is_detected_and_dropped_by_key_rotation() {
        let (_dir, mut vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        vault.set_ui_state("{}").unwrap();
        let mut sealed = vault.store.ui_state().unwrap().unwrap();
        *sealed.last_mut().unwrap() ^= 1;
        vault.store.set_ui_state(Some(&sealed)).unwrap();
        assert!(matches!(
            vault.ui_state().unwrap_err(),
            CoreError::TamperDetected
        ));

        vault.change_password(TEST_PASSWORD, NEXT_PASSWORD).unwrap();
        assert_eq!(vault.store.ui_state().unwrap(), None);
        assert_eq!(vault.ui_state().unwrap(), "");
        vault.store.set_ui_state(Some(&sealed)).unwrap();
        vault.reset_password(TEST_PASSWORD).unwrap();
        vault.store.set_ui_state(Some(&sealed)).unwrap();
        vault.replace_recovery_code(TEST_PASSWORD).unwrap();
        assert_eq!(vault.store.ui_state().unwrap(), None);
        vault.lock();
        vault.store.set_ui_state(Some(&sealed)).unwrap();
        vault.unlock(TEST_PASSWORD).unwrap();
        assert_eq!(vault.get_secret(&saved.id).unwrap().title, "Stripe");
    }

    #[test]
    fn a_tampered_secret_still_stops_key_rotation() {
        let (_dir, mut vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let mut record = vault.store.get_secret(&saved.id).unwrap().unwrap();
        *record.encrypted.title.last_mut().unwrap() ^= 1;
        crate::test_support::overwrite_raw(&vault, &record);
        assert!(matches!(
            vault
                .change_password(TEST_PASSWORD, NEXT_PASSWORD)
                .unwrap_err(),
            CoreError::TamperDetected
        ));
        vault.lock();
        vault.unlock(TEST_PASSWORD).unwrap();
    }

    #[test]
    fn restore_validates_the_backup_and_opens_it_locked() {
        let (dir, vault) = unlocked_vault();
        let backup = dir.path().join("backup.lockboxbackup");
        vault.export_backup(&backup).unwrap();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let path = dir.path().join("vault.db");
        let aside = dir.path().join("vault.db.pre-restore");

        assert!(matches!(
            VaultService::restore(&path, &backup, &aside).err().unwrap(),
            CoreError::VaultInUse
        ));
        drop(vault);
        let junk = dir.path().join("junk.lockboxbackup");
        std::fs::write(&junk, vec![7_u8; 4096]).unwrap();
        assert!(VaultService::restore(&path, &junk, &aside).is_err());
        assert!(!aside.exists());

        let mut restored = VaultService::restore(&path, &backup, &aside).unwrap();
        assert!(!restored.status().unwrap().unlocked);
        restored.unlock(TEST_PASSWORD).unwrap();
        assert!(restored.list_secrets().unwrap().is_empty());
        drop(restored);
        let mut set_aside = VaultService::open(&aside).unwrap();
        set_aside.unlock(TEST_PASSWORD).unwrap();
        set_aside.get_secret(&saved.id).unwrap();
    }

    #[test]
    fn validate_backup_is_read_only_and_checks_contents() {
        let (dir, mut vault) = open_temp();
        let uninitialized = dir.path().join("uninitialized.db");
        drop(VaultService::open(&uninitialized).unwrap());
        assert!(matches!(
            VaultService::validate_backup(&uninitialized).unwrap_err(),
            CoreError::NotInitialized
        ));

        vault.create(TEST_PASSWORD).unwrap();
        let backup = dir.path().join("backup.lockboxbackup");
        vault.export_backup(&backup).unwrap();
        vault.save_secret(sample_draft()).unwrap();
        vault.export_backup(&backup).unwrap();
        let files_before = std::fs::read_dir(dir.path()).unwrap().count();

        VaultService::validate_backup(&backup).unwrap();
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), files_before);

        let mut restored = VaultService::open(&backup).unwrap();
        restored.unlock(TEST_PASSWORD).unwrap();
        assert_eq!(restored.list_secrets().unwrap().len(), 1);
    }

    #[test]
    fn out_of_range_kdf_parameters_and_salt_are_rejected() {
        let tamperings: [fn(&mut VaultMetaRecord); 5] = [
            |m| m.argon2_memory_kib = u32::MAX,
            |m| m.argon2_iterations = 1_000,
            |m| m.argon2_parallelism = 0,
            |m| m.argon2_memory_kib = Argon2Config::MIN_MEMORY_KIB - 1,
            |m| m.salt.truncate(SALT_LEN - 1),
        ];
        for tamper in tamperings {
            let (dir, mut vault) = unlocked_vault();
            let mut meta = vault.store.get_vault_meta().unwrap().unwrap();
            tamper(&mut meta);
            vault.store.rotate_vault(&meta, None, &[], &[]).unwrap();
            vault.lock();
            assert!(matches!(
                vault.unlock(TEST_PASSWORD).unwrap_err(),
                CoreError::TamperDetected
            ));

            let backup = dir.path().join("backup.lockboxbackup");
            vault.store.backup_to(&backup).unwrap();
            assert!(matches!(
                VaultService::validate_backup(&backup).unwrap_err(),
                CoreError::TamperDetected
            ));
        }
    }

    #[test]
    fn unlock_purges_expired_trash() {
        let (_dir, mut vault) = unlocked_vault();
        let old = vault.save_secret(sample_draft()).unwrap();
        let recent = vault.save_secret(sample_draft()).unwrap();
        let expired = chrono::Duration::days(i64::from(TRASH_RETENTION_DAYS) + 1);
        vault
            .store
            .trash_secret(&old.id, &(Utc::now() - expired).to_rfc3339())
            .unwrap();
        vault.trash_secret(&recent.id).unwrap();

        vault.lock();
        vault.unlock(TEST_PASSWORD).unwrap();
        let trash = vault.list_trashed().unwrap();
        assert_eq!(trash.len(), 1);
        assert_eq!(trash[0].id, recent.id);
        assert!(matches!(
            vault.get_secret(&old.id).unwrap_err(),
            CoreError::SecretNotFound
        ));
    }
}
