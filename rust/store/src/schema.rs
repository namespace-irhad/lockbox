use crate::{StoreError, StoreResult};
use rusqlite::Connection;

pub(crate) const SCHEMA_VERSION: i64 = 4;

const SCHEMA: &str = "
    CREATE TABLE vault_meta (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      salt BLOB NOT NULL,
      argon2_memory_kib INTEGER NOT NULL,
      argon2_iterations INTEGER NOT NULL,
      argon2_parallelism INTEGER NOT NULL,
      wrapped_vault_key_pw BLOB NOT NULL,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      wrapped_vault_key_recovery BLOB,
      wrapped_vault_key_device BLOB
    );

    CREATE TABLE secrets (
      id TEXT PRIMARY KEY,
      encrypted_title BLOB NOT NULL,
      encrypted_project BLOB NOT NULL,
      environment INTEGER NOT NULL,
      secret_type INTEGER NOT NULL,
      encrypted_content BLOB NOT NULL,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      encrypted_notes BLOB,
      encrypted_url BLOB,
      expires_at TEXT,
      archived_at TEXT,
      aad_version INTEGER NOT NULL
    );

    CREATE TABLE secret_versions (
      secret_id TEXT NOT NULL REFERENCES secrets(id) ON DELETE CASCADE,
      version INTEGER NOT NULL,
      encrypted_title BLOB NOT NULL,
      encrypted_project BLOB NOT NULL,
      environment INTEGER NOT NULL,
      secret_type INTEGER NOT NULL,
      encrypted_content BLOB NOT NULL,
      saved_at TEXT NOT NULL,
      encrypted_notes BLOB,
      encrypted_url BLOB,
      aad_version INTEGER NOT NULL,
      PRIMARY KEY (secret_id, version)
    );

    CREATE INDEX idx_secrets_updated_at ON secrets(updated_at DESC);
    CREATE INDEX idx_secrets_deleted_at ON secrets(deleted_at);
";

pub(crate) fn create_or_verify(conn: &Connection) -> StoreResult<()> {
    let version = user_version(conn)?;
    if version == SCHEMA_VERSION {
        return Ok(());
    }
    if version != 0 || has_any_table(conn)? {
        return Err(StoreError::UnsupportedVersion(version));
    }
    conn.execute_batch(&format!(
        "BEGIN; {SCHEMA} PRAGMA user_version = {SCHEMA_VERSION}; COMMIT;"
    ))?;
    Ok(())
}

pub(crate) fn user_version(conn: &Connection) -> StoreResult<i64> {
    Ok(conn.pragma_query_value(None, "user_version", |row| row.get(0))?)
}

pub(crate) fn has_vault_meta_table(conn: &Connection) -> StoreResult<bool> {
    Ok(conn
        .prepare("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'vault_meta'")?
        .exists([])?)
}

fn has_any_table(conn: &Connection) -> StoreResult<bool> {
    Ok(conn
        .prepare("SELECT 1 FROM sqlite_master WHERE type = 'table'")?
        .exists([])?)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_support::{open_temp_store, test_secret};
    use crate::Store;
    use tempfile::tempdir;

    fn set_user_version(path: &std::path::Path, version: i64) {
        Connection::open(path)
            .unwrap()
            .pragma_update(None, "user_version", version)
            .unwrap();
    }

    #[test]
    fn fresh_vault_is_created_at_the_current_schema_and_reopens() {
        let (dir, store) = open_temp_store();
        assert_eq!(user_version(&store.conn).unwrap(), SCHEMA_VERSION);
        store.insert_secret(&test_secret("s1")).unwrap();
        drop(store);

        let reopened = Store::open(dir.path().join("vault.db")).unwrap();
        assert!(reopened.vault_flags().unwrap().initialized);
        assert!(reopened.get_secret("s1").unwrap().is_some());
    }

    #[test]
    fn refuses_every_other_schema_version() {
        for version in [1, 3, SCHEMA_VERSION + 1] {
            let dir = tempdir().unwrap();
            let path = dir.path().join("vault.db");
            drop(Store::open(&path).unwrap());
            set_user_version(&path, version);
            assert!(matches!(
                Store::open(&path).err().unwrap(),
                StoreError::UnsupportedVersion(found) if found == version
            ));
            assert!(matches!(
                Store::probe(&path).unwrap_err(),
                StoreError::UnsupportedVersion(found) if found == version
            ));
        }
    }

    #[test]
    fn refuses_unversioned_database_that_already_has_tables() {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        Connection::open(&path)
            .unwrap()
            .execute_batch("CREATE TABLE vault_meta (id INTEGER PRIMARY KEY);")
            .unwrap();
        assert!(matches!(
            Store::open(&path).err().unwrap(),
            StoreError::UnsupportedVersion(0)
        ));
        assert!(matches!(
            Store::probe(&path).unwrap_err(),
            StoreError::UnsupportedVersion(0)
        ));
    }
}
