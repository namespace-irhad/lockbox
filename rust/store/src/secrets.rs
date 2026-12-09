use crate::records::{read_secret_row, SECRET_COLUMNS};
use crate::versions::insert_version;
use crate::{
    require_changed, EncryptedSecretRecord, EncryptedVersionRecord, Store, StoreError, StoreResult,
};
use rusqlite::{params, OptionalExtension};

impl Store {
    pub fn insert_secret(&self, record: &EncryptedSecretRecord) -> StoreResult<()> {
        self.conn.execute(
            &format!(
                "INSERT INTO secrets ({SECRET_COLUMNS}) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)"
            ),
            params![
                record.id,
                record.encrypted.title,
                record.encrypted.folder,
                record.encrypted.content,
                record.encrypted.notes,
                record.encrypted.url,
                record.environment,
                record.secret_type,
                record.expires_at,
                record.created_at,
                record.updated_at,
                record.deleted_at,
                record.archived_at,
                record.aad_version,
            ],
        )?;
        Ok(())
    }

    pub fn update_secret(
        &self,
        record: &EncryptedSecretRecord,
        version_to_archive: Option<&EncryptedVersionRecord>,
        version_cap: u32,
    ) -> StoreResult<()> {
        let tx = self.conn.unchecked_transaction()?;
        if let Some(version) = version_to_archive {
            insert_version(&tx, version, version_cap)?;
        }
        let changed = tx.execute(
            "UPDATE secrets
             SET encrypted_title = ?1,
                 encrypted_project = ?2,
                 encrypted_content = ?3,
                 encrypted_notes = ?4,
                 encrypted_url = ?5,
                 environment = ?6,
                 secret_type = ?7,
                 expires_at = ?8,
                 updated_at = ?9,
                 aad_version = ?10
             WHERE id = ?11",
            params![
                record.encrypted.title,
                record.encrypted.folder,
                record.encrypted.content,
                record.encrypted.notes,
                record.encrypted.url,
                record.environment,
                record.secret_type,
                record.expires_at,
                record.updated_at,
                record.aad_version,
                record.id,
            ],
        )?;
        require_changed(changed, StoreError::SecretNotFound)?;
        tx.commit()?;
        Ok(())
    }

    pub fn get_secret(&self, id: &str) -> StoreResult<Option<EncryptedSecretRecord>> {
        Ok(self
            .conn
            .query_row(
                &format!("SELECT {SECRET_COLUMNS} FROM secrets WHERE id = ?1"),
                params![id],
                read_secret_row,
            )
            .optional()?)
    }

    pub fn list_secrets(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        self.query_secrets(
            "WHERE deleted_at IS NULL AND archived_at IS NULL ORDER BY updated_at DESC",
        )
    }

    pub fn list_archived(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        self.query_secrets(
            "WHERE deleted_at IS NULL AND archived_at IS NOT NULL ORDER BY archived_at DESC",
        )
    }

    pub fn list_trashed(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        self.query_secrets("WHERE deleted_at IS NOT NULL ORDER BY deleted_at DESC")
    }

    pub fn list_all_secrets(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        self.query_secrets("ORDER BY updated_at DESC")
    }

    fn query_secrets(&self, clause: &str) -> StoreResult<Vec<EncryptedSecretRecord>> {
        let mut stmt = self
            .conn
            .prepare(&format!("SELECT {SECRET_COLUMNS} FROM secrets {clause}"))?;
        let records = stmt
            .query_map([], read_secret_row)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(records)
    }

    pub fn archive_secret(&self, id: &str, archived_at: &str) -> StoreResult<()> {
        self.transition(
            "UPDATE secrets SET archived_at = ?1 \
             WHERE id = ?2 AND deleted_at IS NULL AND archived_at IS NULL",
            params![archived_at, id],
            id,
            "secret is already archived or in the trash",
        )
    }

    pub fn unarchive_secret(&self, id: &str) -> StoreResult<()> {
        self.transition(
            "UPDATE secrets SET archived_at = NULL WHERE id = ?1 AND archived_at IS NOT NULL",
            params![id],
            id,
            "secret is not archived",
        )
    }

    pub fn trash_secret(&self, id: &str, deleted_at: &str) -> StoreResult<()> {
        self.transition(
            "UPDATE secrets SET deleted_at = ?1 WHERE id = ?2 AND deleted_at IS NULL",
            params![deleted_at, id],
            id,
            "secret is already in the trash",
        )
    }

    pub fn restore_secret(&self, id: &str) -> StoreResult<()> {
        self.transition(
            "UPDATE secrets SET deleted_at = NULL WHERE id = ?1 AND deleted_at IS NOT NULL",
            params![id],
            id,
            "secret is not in the trash",
        )
    }

    fn transition(
        &self,
        sql: &str,
        params: impl rusqlite::Params,
        id: &str,
        wrong_state_reason: &'static str,
    ) -> StoreResult<()> {
        if self.conn.execute(sql, params)? > 0 {
            return Ok(());
        }
        let exists = self
            .conn
            .prepare("SELECT 1 FROM secrets WHERE id = ?1")?
            .exists(params![id])?;
        Err(if exists {
            StoreError::InvalidState(wrong_state_reason)
        } else {
            StoreError::SecretNotFound
        })
    }

    pub fn purge_secret(&self, id: &str) -> StoreResult<()> {
        self.execute_expecting_change(
            "DELETE FROM secrets WHERE id = ?1",
            params![id],
            StoreError::SecretNotFound,
        )
    }

    pub fn purge_trashed_before(&self, cutoff: &str) -> StoreResult<()> {
        self.conn.execute(
            "DELETE FROM secrets WHERE deleted_at IS NOT NULL AND deleted_at < ?1",
            params![cutoff],
        )?;
        Ok(())
    }

    pub fn empty_trash(&self) -> StoreResult<()> {
        self.conn
            .execute("DELETE FROM secrets WHERE deleted_at IS NOT NULL", [])?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use crate::test_support::{open_temp_store, test_secret, test_version};
    use crate::{EncryptedColumns, EncryptedSecretRecord, StoreError};

    #[test]
    fn inserts_reads_and_purges_secret() {
        let (_dir, store) = open_temp_store();
        let record = EncryptedSecretRecord {
            encrypted: EncryptedColumns {
                title: vec![4, 5],
                folder: vec![6, 7],
                content: vec![8, 9],
                notes: Some(vec![10]),
                url: None,
            },
            ..test_secret("s1")
        };
        store.insert_secret(&record).unwrap();

        let loaded = store.get_secret("s1").unwrap().unwrap();
        assert_eq!(loaded.encrypted.title, vec![4, 5]);
        assert_eq!(loaded.encrypted.folder, vec![6, 7]);
        assert_eq!(loaded.encrypted.content, vec![8, 9]);
        assert_eq!(loaded.encrypted.notes, Some(vec![10]));
        assert_eq!(loaded.encrypted.url, None);
        assert_eq!(store.list_secrets().unwrap().len(), 1);

        store.purge_secret("s1").unwrap();
        assert!(store.get_secret("s1").unwrap().is_none());
    }

    #[test]
    fn trash_restore_and_purge() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        store.insert_secret(&test_secret("s2")).unwrap();

        store
            .trash_secret("s1", "2026-01-01T00:00:00+00:00")
            .unwrap();
        assert_eq!(store.list_secrets().unwrap().len(), 1);
        assert_eq!(store.list_trashed().unwrap().len(), 1);
        assert_eq!(store.list_all_secrets().unwrap().len(), 2);
        assert!(matches!(
            store.trash_secret("s1", "t").unwrap_err(),
            StoreError::InvalidState(_)
        ));
        assert!(matches!(
            store.archive_secret("s1", "t").unwrap_err(),
            StoreError::InvalidState(_)
        ));
        assert!(matches!(
            store.trash_secret("missing", "t").unwrap_err(),
            StoreError::SecretNotFound
        ));

        store.restore_secret("s1").unwrap();
        assert_eq!(store.list_secrets().unwrap().len(), 2);
        assert!(matches!(
            store.restore_secret("s1").unwrap_err(),
            StoreError::InvalidState(_)
        ));
        assert!(matches!(
            store.unarchive_secret("s1").unwrap_err(),
            StoreError::InvalidState(_)
        ));

        store
            .trash_secret("s1", "2026-01-01T00:00:00+00:00")
            .unwrap();
        store
            .trash_secret("s2", "2026-03-01T00:00:00+00:00")
            .unwrap();
        store
            .purge_trashed_before("2026-02-01T00:00:00+00:00")
            .unwrap();
        assert!(store.get_secret("s1").unwrap().is_none());
        assert!(store.get_secret("s2").unwrap().is_some());
        store.empty_trash().unwrap();
        assert!(store.get_secret("s2").unwrap().is_none());
    }

    #[test]
    fn archive_and_unarchive() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();

        store.archive_secret("s1", "t1").unwrap();
        assert!(store.list_secrets().unwrap().is_empty());
        assert_eq!(store.list_archived().unwrap().len(), 1);
        assert!(matches!(
            store.archive_secret("s1", "t2").unwrap_err(),
            StoreError::InvalidState(_)
        ));

        store.unarchive_secret("s1").unwrap();
        assert_eq!(store.list_secrets().unwrap().len(), 1);
        assert!(store.list_archived().unwrap().is_empty());
    }

    #[test]
    fn update_secret_archives_prior_version_atomically() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();

        let err = store
            .update_secret(&test_secret("missing"), Some(&test_version("s1", 1)), 10)
            .unwrap_err();
        assert!(matches!(err, StoreError::SecretNotFound));
        assert!(store.list_versions("s1").unwrap().is_empty());

        let mut updated = test_secret("s1");
        updated.encrypted.title = vec![42];
        store
            .update_secret(&updated, Some(&test_version("s1", 1)), 10)
            .unwrap();
        assert_eq!(store.list_versions("s1").unwrap().len(), 1);
        assert_eq!(
            store.get_secret("s1").unwrap().unwrap().encrypted.title,
            vec![42]
        );
    }
}
