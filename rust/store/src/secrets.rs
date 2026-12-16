use crate::records::{read_secret_row, PLACEMENT_COLUMNS, SECRET_COLUMNS};
use crate::versions::insert_version;
use crate::{
    require_changed, EncryptedSecretRecord, EncryptedVersionRecord, Store, StoreError, StoreResult,
};
use rusqlite::{params, Connection, OptionalExtension};

const PURGE_TRASHED: &str = "DELETE FROM secrets WHERE id = ?1 AND deleted_at IS NOT NULL";

impl Store {
    pub fn insert_secret(&self, record: &EncryptedSecretRecord) -> StoreResult<()> {
        self.conn.execute(
            &format!(
                "INSERT INTO secrets ({SECRET_COLUMNS}) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15)"
            ),
            params![
                record.id,
                record.encrypted.title,
                record.encrypted.folder,
                record.encrypted.content,
                record.encrypted.notes,
                record.encrypted.url,
                record.encrypted.space,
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
        expected_updated_at: &str,
    ) -> StoreResult<()> {
        let tx = self.conn.unchecked_transaction()?;
        if let Some(version) = version_to_archive {
            insert_version(&tx, version, version_cap)?;
        }
        if write_secret(&tx, record, Some(expected_updated_at))? == 0 {
            let exists = tx
                .prepare("SELECT 1 FROM secrets WHERE id = ?1")?
                .exists(params![record.id])?;
            return Err(if exists {
                StoreError::Conflict
            } else {
                StoreError::SecretNotFound
            });
        }
        tx.commit()?;
        Ok(())
    }

    pub fn update_secrets(&self, records: &[EncryptedSecretRecord]) -> StoreResult<()> {
        let tx = self.conn.unchecked_transaction()?;
        for record in records {
            require_changed(write_secret(&tx, record, None)?, StoreError::SecretNotFound)?;
        }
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

    pub fn list_placement_records(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        let mut stmt = self
            .conn
            .prepare(&format!("SELECT {PLACEMENT_COLUMNS} FROM secrets"))?;
        let records = stmt
            .query_map([], read_secret_row)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(records)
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
            "UPDATE secrets SET archived_at = ?1, updated_at = ?1 \
             WHERE id = ?2 AND deleted_at IS NULL AND archived_at IS NULL",
            params![archived_at, id],
            id,
            "secret is already archived or in the trash",
        )
    }

    pub fn unarchive_secret(&self, id: &str, updated_at: &str) -> StoreResult<()> {
        self.transition(
            "UPDATE secrets SET archived_at = NULL, updated_at = ?1 \
             WHERE id = ?2 AND archived_at IS NOT NULL",
            params![updated_at, id],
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

    pub fn trash_secret_if_unchanged(
        &self,
        id: &str,
        deleted_at: &str,
        expected_updated_at: &str,
    ) -> StoreResult<()> {
        let changed = self.conn.execute(
            "UPDATE secrets SET deleted_at = ?1 \
             WHERE id = ?2 AND deleted_at IS NULL AND archived_at IS NULL AND updated_at = ?3",
            params![deleted_at, id, expected_updated_at],
        )?;
        if changed > 0 {
            return Ok(());
        }
        let trashed: Option<bool> = self
            .conn
            .query_row(
                "SELECT deleted_at IS NOT NULL FROM secrets WHERE id = ?1",
                params![id],
                |row| row.get(0),
            )
            .optional()?;
        Err(match trashed {
            None => StoreError::SecretNotFound,
            Some(true) => StoreError::InvalidState("secret is already in the trash"),
            Some(false) => StoreError::Conflict,
        })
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
        self.transition(PURGE_TRASHED, params![id], id, "secret is not in the trash")
    }

    pub fn purge_trashed(&self, ids: &[String]) -> StoreResult<()> {
        let tx = self.conn.unchecked_transaction()?;
        let mut purge = tx.prepare(PURGE_TRASHED)?;
        for id in ids {
            purge.execute(params![id])?;
        }
        drop(purge);
        tx.commit()?;
        Ok(())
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

fn write_secret(
    conn: &Connection,
    record: &EncryptedSecretRecord,
    expected_updated_at: Option<&str>,
) -> StoreResult<usize> {
    Ok(conn.execute(
        "UPDATE secrets
         SET encrypted_title = ?1,
             encrypted_project = ?2,
             encrypted_content = ?3,
             encrypted_notes = ?4,
             encrypted_url = ?5,
             encrypted_space = ?6,
             environment = ?7,
             secret_type = ?8,
             expires_at = ?9,
             updated_at = ?10,
             aad_version = ?11
         WHERE id = ?12 AND (?13 IS NULL OR updated_at = ?13)",
        params![
            record.encrypted.title,
            record.encrypted.folder,
            record.encrypted.content,
            record.encrypted.notes,
            record.encrypted.url,
            record.encrypted.space,
            record.environment,
            record.secret_type,
            record.expires_at,
            record.updated_at,
            record.aad_version,
            record.id,
            expected_updated_at,
        ],
    )?)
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
                space: Some(vec![11]),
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
        assert_eq!(loaded.encrypted.space, Some(vec![11]));
        assert_eq!(store.list_secrets().unwrap().len(), 1);

        store.trash_secret("s1", "t1").unwrap();
        store.purge_secret("s1").unwrap();
        assert!(store.get_secret("s1").unwrap().is_none());
    }

    #[test]
    fn placement_records_carry_only_placement_and_presence() {
        let (_dir, store) = open_temp_store();
        let mut noted = test_secret("noted");
        noted.encrypted.notes = Some(vec![10]);
        noted.encrypted.space = Some(vec![11]);
        store.insert_secret(&noted).unwrap();
        store.insert_secret(&test_secret("plain")).unwrap();
        store.trash_secret("plain", "t1").unwrap();

        let placements = store.list_placement_records().unwrap();
        assert_eq!(placements.len(), 2);
        let noted = placements.iter().find(|r| r.id == "noted").unwrap();
        assert!(noted.encrypted.title.is_empty() && noted.encrypted.content.is_empty());
        assert_eq!(noted.encrypted.folder, vec![5]);
        assert_eq!(noted.encrypted.notes, Some(vec![]));
        assert_eq!(noted.encrypted.url, None);
        assert_eq!(noted.encrypted.space, Some(vec![11]));
        let plain = placements.iter().find(|r| r.id == "plain").unwrap();
        assert_eq!(plain.encrypted.notes, None);
        assert!(plain.deleted_at.is_some());
    }

    #[test]
    fn trashing_against_a_stale_read_is_a_conflict() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        assert!(matches!(
            store
                .trash_secret_if_unchanged("s1", "t2", "older")
                .unwrap_err(),
            StoreError::Conflict
        ));
        assert!(store
            .get_secret("s1")
            .unwrap()
            .unwrap()
            .deleted_at
            .is_none());
        assert!(matches!(
            store
                .trash_secret_if_unchanged("missing", "t2", "t0")
                .unwrap_err(),
            StoreError::SecretNotFound
        ));
        store.insert_secret(&test_secret("archived")).unwrap();
        store.archive_secret("archived", "t1").unwrap();
        assert_eq!(
            store.get_secret("archived").unwrap().unwrap().updated_at,
            "t1"
        );
        for expected in ["t0", "t1"] {
            assert!(matches!(
                store
                    .trash_secret_if_unchanged("archived", "t2", expected)
                    .unwrap_err(),
                StoreError::Conflict
            ));
        }
        let mut stale = test_secret("archived");
        stale.encrypted.title = vec![42];
        assert!(matches!(
            store.update_secret(&stale, None, 10, "t0").unwrap_err(),
            StoreError::Conflict
        ));

        store.trash_secret_if_unchanged("s1", "t2", "t0").unwrap();
        assert!(matches!(
            store
                .trash_secret_if_unchanged("s1", "t3", "t0")
                .unwrap_err(),
            StoreError::InvalidState(_)
        ));
    }

    #[test]
    fn purging_needs_a_trashed_secret() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        assert!(matches!(
            store.purge_secret("s1").unwrap_err(),
            StoreError::InvalidState(_)
        ));
        assert!(matches!(
            store.purge_secret("missing").unwrap_err(),
            StoreError::SecretNotFound
        ));
        assert!(store.get_secret("s1").unwrap().is_some());
    }

    #[test]
    fn purge_trashed_deletes_only_the_listed_trashed_secrets() {
        let (_dir, store) = open_temp_store();
        for id in ["listed", "active", "unlisted"] {
            store.insert_secret(&test_secret(id)).unwrap();
        }
        store.trash_secret("listed", "t1").unwrap();
        store.trash_secret("unlisted", "t1").unwrap();

        store
            .purge_trashed(&["listed".into(), "active".into(), "missing".into()])
            .unwrap();
        assert!(store.get_secret("listed").unwrap().is_none());
        assert!(store.get_secret("active").unwrap().is_some());
        assert!(store.get_secret("unlisted").unwrap().is_some());
    }

    #[test]
    fn update_secrets_writes_every_row_or_none() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        store.insert_secret(&test_secret("s2")).unwrap();
        let mut first = test_secret("s1");
        first.encrypted.folder = vec![41];
        let mut second = test_secret("s2");
        second.encrypted.folder = vec![42];

        assert!(matches!(
            store
                .update_secrets(&[first.clone(), test_secret("missing")])
                .unwrap_err(),
            StoreError::SecretNotFound
        ));
        assert_eq!(
            store.get_secret("s1").unwrap().unwrap().encrypted.folder,
            vec![5]
        );

        store.update_secrets(&[first, second]).unwrap();
        assert_eq!(
            store.get_secret("s1").unwrap().unwrap().encrypted.folder,
            vec![41]
        );
        assert_eq!(
            store.get_secret("s2").unwrap().unwrap().encrypted.folder,
            vec![42]
        );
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
            store.unarchive_secret("s1", "t").unwrap_err(),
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

        store.unarchive_secret("s1", "t3").unwrap();
        assert_eq!(store.get_secret("s1").unwrap().unwrap().updated_at, "t3");
        assert_eq!(store.list_secrets().unwrap().len(), 1);
        assert!(store.list_archived().unwrap().is_empty());
    }

    #[test]
    fn update_secret_archives_prior_version_atomically() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();

        let err = store
            .update_secret(
                &test_secret("missing"),
                Some(&test_version("s1", 1)),
                10,
                "t0",
            )
            .unwrap_err();
        assert!(matches!(err, StoreError::SecretNotFound));
        assert!(store.list_versions("s1").unwrap().is_empty());

        let mut updated = test_secret("s1");
        updated.encrypted.title = vec![42];
        updated.updated_at = "t1".into();
        store
            .update_secret(&updated, Some(&test_version("s1", 1)), 10, "t0")
            .unwrap();
        assert_eq!(store.list_versions("s1").unwrap().len(), 1);
        assert_eq!(
            store.get_secret("s1").unwrap().unwrap().encrypted.title,
            vec![42]
        );
    }

    #[test]
    fn update_secret_refuses_a_row_that_changed_since_it_was_read() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        let mut stale = test_secret("s1");
        stale.encrypted.title = vec![42];

        let err = store
            .update_secret(&stale, Some(&test_version("s1", 1)), 10, "older")
            .unwrap_err();
        assert!(matches!(err, StoreError::Conflict));
        assert!(store.list_versions("s1").unwrap().is_empty());
        assert_eq!(
            store.get_secret("s1").unwrap().unwrap().encrypted.title,
            vec![4]
        );
    }
}
