use crate::records::{read_version_row, VERSION_COLUMNS};
use crate::{EncryptedVersionRecord, Store, StoreResult};
use rusqlite::{params, Connection, OptionalExtension};

impl Store {
    pub fn next_version(&self, secret_id: &str) -> StoreResult<u32> {
        Ok(self.conn.query_row(
            "SELECT COALESCE(MAX(version), 0) + 1 FROM secret_versions WHERE secret_id = ?1",
            params![secret_id],
            |row| row.get(0),
        )?)
    }

    pub fn list_versions(&self, secret_id: &str) -> StoreResult<Vec<EncryptedVersionRecord>> {
        self.query_versions(
            "WHERE secret_id = ?1 ORDER BY version DESC",
            params![secret_id],
        )
    }

    pub fn list_all_versions(&self) -> StoreResult<Vec<EncryptedVersionRecord>> {
        self.query_versions("ORDER BY secret_id, version", [])
    }

    pub fn get_version(
        &self,
        secret_id: &str,
        version: u32,
    ) -> StoreResult<Option<EncryptedVersionRecord>> {
        Ok(self
            .conn
            .query_row(
                &format!(
                    "SELECT {VERSION_COLUMNS} FROM secret_versions \
                     WHERE secret_id = ?1 AND version = ?2"
                ),
                params![secret_id, version],
                read_version_row,
            )
            .optional()?)
    }

    fn query_versions(
        &self,
        clause: &str,
        params: impl rusqlite::Params,
    ) -> StoreResult<Vec<EncryptedVersionRecord>> {
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {VERSION_COLUMNS} FROM secret_versions {clause}"
        ))?;
        let records = stmt
            .query_map(params, read_version_row)?
            .collect::<Result<Vec<_>, _>>()?;
        Ok(records)
    }
}

pub(crate) fn insert_version(
    conn: &Connection,
    record: &EncryptedVersionRecord,
    version_cap: u32,
) -> StoreResult<()> {
    conn.execute(
        &format!(
            "INSERT INTO secret_versions ({VERSION_COLUMNS}) \
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)"
        ),
        params![
            record.secret_id,
            record.version,
            record.encrypted.title,
            record.encrypted.folder,
            record.encrypted.content,
            record.encrypted.notes,
            record.encrypted.url,
            record.encrypted.space,
            record.environment,
            record.secret_type,
            record.saved_at,
            record.aad_version,
        ],
    )?;
    let recent_versions_kept = version_cap.saturating_sub(1);
    let oldest_recent_version = (record.version + 1).saturating_sub(recent_versions_kept);
    conn.execute(
        "DELETE FROM secret_versions \
         WHERE secret_id = ?1 AND version < ?2 \
         AND version > (SELECT MIN(version) FROM secret_versions WHERE secret_id = ?1)",
        params![record.secret_id, oldest_recent_version],
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use crate::test_support::{open_temp_store, test_secret, test_version};

    #[test]
    fn versions_cap_keeps_the_original_and_the_newest() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        store.insert_secret(&test_secret("s2")).unwrap();
        store.insert_version(&test_version("s2", 1), 10).unwrap();

        for _ in 0..25 {
            let next = store.next_version("s1").unwrap();
            store.insert_version(&test_version("s1", next), 10).unwrap();
        }
        assert!(store.get_version("s1", 16).unwrap().is_none());
        let kept: Vec<u32> = store
            .list_versions("s1")
            .unwrap()
            .iter()
            .map(|record| record.version)
            .collect();
        assert_eq!(kept, [25, 24, 23, 22, 21, 20, 19, 18, 17, 1]);
        assert_eq!(store.list_versions("s2").unwrap().len(), 1);
    }

    #[test]
    fn versions_are_removed_with_their_secret() {
        let (_dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        store.insert_version(&test_version("s1", 1), 10).unwrap();

        store.trash_secret("s1", "t1").unwrap();
        store.purge_secret("s1").unwrap();
        assert!(store.list_versions("s1").unwrap().is_empty());
        assert!(store.list_all_versions().unwrap().is_empty());
    }
}
