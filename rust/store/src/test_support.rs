use crate::versions::insert_version;
use crate::{
    EncryptedColumns, EncryptedSecretRecord, EncryptedVersionRecord, Store, StoreResult,
    VaultMetaRecord,
};
use tempfile::{tempdir, TempDir};

impl Store {
    pub(crate) fn insert_version(
        &self,
        record: &EncryptedVersionRecord,
        version_cap: u32,
    ) -> StoreResult<()> {
        let tx = self.conn.unchecked_transaction()?;
        insert_version(&tx, record, version_cap)?;
        tx.commit()?;
        Ok(())
    }
}

pub(crate) fn open_temp_store() -> (TempDir, Store) {
    let dir = tempdir().unwrap();
    let store = Store::open(dir.path().join("vault.db")).unwrap();
    store.insert_vault_meta(&test_meta()).unwrap();
    (dir, store)
}

pub(crate) fn test_meta() -> VaultMetaRecord {
    VaultMetaRecord {
        salt: vec![1; 16],
        argon2_memory_kib: 8,
        argon2_iterations: 1,
        argon2_parallelism: 1,
        wrapped_vault_key_pw: vec![2; 48],
        wrapped_vault_key_recovery: None,
        wrapped_vault_key_device: None,
        created_at: "t0".into(),
        updated_at: "t0".into(),
    }
}

pub(crate) fn test_secret(id: &str) -> EncryptedSecretRecord {
    EncryptedSecretRecord {
        id: id.into(),
        encrypted: EncryptedColumns {
            title: vec![4],
            folder: vec![5],
            content: vec![6],
            notes: None,
            url: None,
            space: None,
        },
        environment: 0,
        secret_type: 0,
        expires_at: None,
        created_at: "t0".into(),
        updated_at: "t0".into(),
        deleted_at: None,
        archived_at: None,
        aad_version: 2,
    }
}

pub(crate) fn test_version(secret_id: &str, version: u32) -> EncryptedVersionRecord {
    EncryptedVersionRecord {
        secret_id: secret_id.into(),
        version,
        encrypted: EncryptedColumns {
            title: vec![1],
            folder: vec![2],
            content: vec![3],
            notes: None,
            url: None,
            space: None,
        },
        environment: 0,
        secret_type: 0,
        saved_at: "t0".into(),
        aad_version: 2,
    }
}
