use crate::{
    require_changed, EncryptedSecretRecord, EncryptedVersionRecord, Store, StoreError, StoreResult,
    VaultMetaRecord,
};
use rusqlite::{params, Connection};

impl Store {
    pub fn rotate_vault(
        &self,
        meta: &VaultMetaRecord,
        secrets: &[EncryptedSecretRecord],
        versions: &[EncryptedVersionRecord],
    ) -> StoreResult<()> {
        let tx = self.conn.unchecked_transaction()?;
        let changed = tx.execute(
            "UPDATE vault_meta
             SET salt = ?1,
                 argon2_memory_kib = ?2,
                 argon2_iterations = ?3,
                 argon2_parallelism = ?4,
                 wrapped_vault_key_pw = ?5,
                 wrapped_vault_key_recovery = NULL,
                 wrapped_vault_key_device = NULL,
                 updated_at = ?6
             WHERE id = 1",
            params![
                meta.salt,
                meta.argon2_memory_kib,
                meta.argon2_iterations,
                meta.argon2_parallelism,
                meta.wrapped_vault_key_pw,
                meta.updated_at,
            ],
        )?;
        require_changed(changed, StoreError::VaultMetaMissing)?;
        rewrite_ciphertexts(&tx, secrets, versions)?;
        tx.commit()?;
        self.discard_superseded_wal_frames_if_possible();
        Ok(())
    }

    fn discard_superseded_wal_frames_if_possible(&self) {
        self.conn
            .pragma_update(None, "wal_checkpoint", "TRUNCATE")
            .ok();
    }
}

fn rewrite_ciphertexts(
    conn: &Connection,
    secrets: &[EncryptedSecretRecord],
    versions: &[EncryptedVersionRecord],
) -> StoreResult<()> {
    let mut update_secret = conn.prepare(
        "UPDATE secrets
         SET encrypted_title = ?1,
             encrypted_project = ?2,
             encrypted_content = ?3,
             encrypted_notes = ?4,
             encrypted_url = ?5,
             aad_version = ?6
         WHERE id = ?7",
    )?;
    for record in secrets {
        let changed = update_secret.execute(params![
            record.encrypted.title,
            record.encrypted.folder,
            record.encrypted.content,
            record.encrypted.notes,
            record.encrypted.url,
            record.aad_version,
            record.id,
        ])?;
        require_changed(changed, StoreError::SecretNotFound)?;
    }
    let mut update_version = conn.prepare(
        "UPDATE secret_versions
         SET encrypted_title = ?1,
             encrypted_project = ?2,
             encrypted_content = ?3,
             encrypted_notes = ?4,
             encrypted_url = ?5,
             aad_version = ?6
         WHERE secret_id = ?7 AND version = ?8",
    )?;
    for record in versions {
        let changed = update_version.execute(params![
            record.encrypted.title,
            record.encrypted.folder,
            record.encrypted.content,
            record.encrypted.notes,
            record.encrypted.url,
            record.aad_version,
            record.secret_id,
            record.version,
        ])?;
        require_changed(changed, StoreError::SecretNotFound)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use crate::test_support::{open_temp_store, test_meta, test_secret, test_version};
    use crate::StoreError;

    #[test]
    fn rotate_vault_covers_versions_and_trashed() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        store
            .trash_secret("s1", "2026-01-01T00:00:00+00:00")
            .unwrap();
        store.insert_version(&test_version("s1", 1), 10).unwrap();

        let mut rotated_secret = test_secret("s1");
        rotated_secret.encrypted.title = vec![21];
        let mut rotated_version = test_version("s1", 1);
        rotated_version.encrypted.title = vec![31];
        store
            .rotate_vault(&test_meta(), &[rotated_secret], &[rotated_version])
            .unwrap();

        let secret = store.get_secret("s1").unwrap().unwrap();
        assert_eq!(secret.encrypted.title, vec![21]);
        assert!(secret.deleted_at.is_some());
        assert_eq!(
            store.get_version("s1", 1).unwrap().unwrap().encrypted.title,
            vec![31]
        );
    }

    #[test]
    fn rotate_vault_replaces_meta_and_secrets() {
        let (_dir, store) = open_temp_store();
        store.set_recovery_wrap(Some(&[9; 48]), "t1").unwrap();
        store.set_device_wrap(Some(&[8; 48]), "t1").unwrap();
        store.insert_secret(&test_secret("s1")).unwrap();

        let mut meta = test_meta();
        meta.salt = vec![7; 16];
        meta.wrapped_vault_key_pw = vec![9; 48];
        meta.updated_at = "t2".into();
        let mut rotated = test_secret("s1");
        rotated.encrypted.title = vec![11];
        rotated.updated_at = "ignored".into();
        store.rotate_vault(&meta, &[rotated], &[]).unwrap();

        let loaded = store.get_vault_meta().unwrap().unwrap();
        assert_eq!(loaded.salt, vec![7; 16]);
        assert_eq!(loaded.wrapped_vault_key_recovery, None);
        assert_eq!(loaded.wrapped_vault_key_device, None);
        let secret = store.get_secret("s1").unwrap().unwrap();
        assert_eq!(secret.encrypted.title, vec![11]);
        assert_eq!(secret.updated_at, "t0");
    }

    #[test]
    fn rotate_vault_leaves_no_old_ciphertext_in_the_wal() {
        let (dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        let wal = dir.path().join("vault.db-wal");
        assert!(std::fs::metadata(&wal).unwrap().len() > 0);

        store.rotate_vault(&test_meta(), &[], &[]).unwrap();
        assert_eq!(std::fs::metadata(&wal).unwrap().len(), 0);
    }

    #[test]
    fn rotate_vault_rolls_back_when_a_row_is_missing() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();

        let mut meta = test_meta();
        meta.salt = vec![7; 16];
        let mut rotated = test_secret("s1");
        rotated.encrypted.title = vec![11];
        let err = store
            .rotate_vault(&meta, &[rotated, test_secret("missing")], &[])
            .unwrap_err();

        assert!(matches!(err, StoreError::SecretNotFound));
        assert_eq!(store.get_vault_meta().unwrap().unwrap().salt, vec![1; 16]);
        assert_eq!(
            store.get_secret("s1").unwrap().unwrap().encrypted.title,
            vec![4]
        );
    }
}
