use crate::{StoreError, StoreResult};
use rusqlite::{params, Connection};

pub(crate) const SCHEMA_VERSION: i64 = 5;
const SPACELESS_SCHEMA_VERSION: i64 = 4;

const ADD_SPACE_COLUMNS: &str = "
    ALTER TABLE secrets ADD COLUMN encrypted_space BLOB;
    ALTER TABLE secret_versions ADD COLUMN encrypted_space BLOB;
";
const ADD_UI_STATE_COLUMN: &str = "ALTER TABLE vault_meta ADD COLUMN encrypted_ui_state BLOB;";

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
      wrapped_vault_key_device BLOB,
      encrypted_ui_state BLOB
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
      aad_version INTEGER NOT NULL,
      encrypted_space BLOB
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
      encrypted_space BLOB,
      PRIMARY KEY (secret_id, version)
    );

    CREATE INDEX idx_secrets_updated_at ON secrets(updated_at DESC);
    CREATE INDEX idx_secrets_deleted_at ON secrets(deleted_at);
";

const SCHEMA_OBJECTS: [(&str, &str); 7] = [
    ("table", "vault_meta"),
    ("table", "secrets"),
    ("table", "secret_versions"),
    ("index", "idx_secrets_updated_at"),
    ("index", "idx_secrets_deleted_at"),
    ("index", "sqlite_autoindex_secrets_1"),
    ("index", "sqlite_autoindex_secret_versions_1"),
];
const LEGACY_SCHEMA_OBJECT: (&str, &str) = ("index", "idx_secrets_secret_type");
const SQLITE_INTERNAL_TABLES: [(&str, &str); 5] = [
    ("table", "sqlite_stat1"),
    ("table", "sqlite_stat2"),
    ("table", "sqlite_stat3"),
    ("table", "sqlite_stat4"),
    ("table", "sqlite_sequence"),
];

const SPACELESS_COLUMNS: [(&str, &str); 35] = [
    ("vault_meta", "id"),
    ("vault_meta", "salt"),
    ("vault_meta", "argon2_memory_kib"),
    ("vault_meta", "argon2_iterations"),
    ("vault_meta", "argon2_parallelism"),
    ("vault_meta", "wrapped_vault_key_pw"),
    ("vault_meta", "created_at"),
    ("vault_meta", "updated_at"),
    ("vault_meta", "wrapped_vault_key_recovery"),
    ("vault_meta", "wrapped_vault_key_device"),
    ("secrets", "id"),
    ("secrets", "encrypted_title"),
    ("secrets", "encrypted_project"),
    ("secrets", "environment"),
    ("secrets", "secret_type"),
    ("secrets", "encrypted_content"),
    ("secrets", "created_at"),
    ("secrets", "updated_at"),
    ("secrets", "deleted_at"),
    ("secrets", "encrypted_notes"),
    ("secrets", "encrypted_url"),
    ("secrets", "expires_at"),
    ("secrets", "archived_at"),
    ("secrets", "aad_version"),
    ("secret_versions", "secret_id"),
    ("secret_versions", "version"),
    ("secret_versions", "encrypted_title"),
    ("secret_versions", "encrypted_project"),
    ("secret_versions", "environment"),
    ("secret_versions", "secret_type"),
    ("secret_versions", "encrypted_content"),
    ("secret_versions", "saved_at"),
    ("secret_versions", "encrypted_notes"),
    ("secret_versions", "encrypted_url"),
    ("secret_versions", "aad_version"),
];
const SPACE_COLUMNS: [(&str, &str); 2] = [
    ("secrets", "encrypted_space"),
    ("secret_versions", "encrypted_space"),
];
const UI_STATE_COLUMN: (&str, &str) = ("vault_meta", "encrypted_ui_state");
const VAULT_TABLES: [&str; 3] = ["vault_meta", "secrets", "secret_versions"];

pub(crate) fn create_or_verify(conn: &Connection) -> StoreResult<()> {
    let version = user_version(conn)?;
    if is_openable_version(version) {
        verify_objects(conn)?;
        verify_columns(conn, version)?;
    }
    if version == SCHEMA_VERSION {
        if !has_column(conn, UI_STATE_COLUMN)? {
            conn.execute_batch(ADD_UI_STATE_COLUMN)?;
        }
        return Ok(());
    }
    if version == SPACELESS_SCHEMA_VERSION {
        let tx = conn.unchecked_transaction()?;
        tx.execute_batch(&format!(
            "{ADD_SPACE_COLUMNS} {ADD_UI_STATE_COLUMN} PRAGMA user_version = {SCHEMA_VERSION};"
        ))?;
        tx.commit()?;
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

pub(crate) fn is_openable_version(version: i64) -> bool {
    version == SCHEMA_VERSION || version == SPACELESS_SCHEMA_VERSION
}

pub(crate) fn verify_objects(conn: &Connection) -> StoreResult<()> {
    let found = conn
        .prepare("SELECT type, name FROM sqlite_master")?
        .query_map([], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
        })?
        .collect::<Result<Vec<_>, _>>()?;
    let is_known = |object: &(&str, &str)| {
        SCHEMA_OBJECTS.contains(object)
            || *object == LEGACY_SCHEMA_OBJECT
            || SQLITE_INTERNAL_TABLES.contains(object)
    };
    let all_known = found
        .iter()
        .all(|(kind, name)| is_known(&(kind.as_str(), name.as_str())));
    let all_present = SCHEMA_OBJECTS.iter().all(|expected| {
        found
            .iter()
            .any(|(kind, name)| (kind.as_str(), name.as_str()) == *expected)
    });
    if !(all_known && all_present) {
        return Err(StoreError::Corrupt);
    }
    Ok(())
}

pub(crate) fn verify_columns(conn: &Connection, version: i64) -> StoreResult<()> {
    let is_current = version == SCHEMA_VERSION;
    for column in SPACELESS_COLUMNS {
        if !has_column(conn, column)? {
            return Err(StoreError::Corrupt);
        }
    }
    for column in SPACE_COLUMNS {
        if has_column(conn, column)? != is_current {
            return Err(StoreError::Corrupt);
        }
    }
    if !is_current && has_column(conn, UI_STATE_COLUMN)? {
        return Err(StoreError::Corrupt);
    }
    for table in VAULT_TABLES {
        if has_hidden_or_generated_column(conn, table)? {
            return Err(StoreError::Corrupt);
        }
    }
    Ok(())
}

fn has_column(conn: &Connection, (table, column): (&str, &str)) -> StoreResult<bool> {
    Ok(conn
        .prepare("SELECT 1 FROM pragma_table_xinfo(?1) WHERE name = ?2 COLLATE NOCASE")?
        .exists(params![table, column])?)
}

fn has_hidden_or_generated_column(conn: &Connection, table: &str) -> StoreResult<bool> {
    Ok(conn
        .prepare("SELECT 1 FROM pragma_table_xinfo(?1) WHERE hidden != 0")?
        .exists(params![table])?)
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
    use crate::test_support::{open_temp_store, test_secret, test_version};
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

    fn spaceless_copy(dir: &std::path::Path, labelled: i64) -> std::path::PathBuf {
        let path = dir.join("vault.db");
        Connection::open(&path)
            .unwrap()
            .execute_batch(&format!(
                "ALTER TABLE secrets DROP COLUMN encrypted_space;
                 ALTER TABLE secret_versions DROP COLUMN encrypted_space;
                 ALTER TABLE vault_meta DROP COLUMN encrypted_ui_state;
                 PRAGMA user_version = {labelled};"
            ))
            .unwrap();
        path
    }

    #[test]
    fn spaceless_vault_is_migrated_and_keeps_its_rows() {
        let (dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        store.insert_version(&test_version("s1", 1), 10).unwrap();
        drop(store);
        let path = spaceless_copy(dir.path(), SPACELESS_SCHEMA_VERSION);
        assert!(Store::probe(&path).unwrap().is_some());

        let migrated = Store::open(&path).unwrap();
        assert_eq!(user_version(&migrated.conn).unwrap(), SCHEMA_VERSION);
        assert!(has_column(&migrated.conn, UI_STATE_COLUMN).unwrap());
        assert_eq!(migrated.ui_state().unwrap(), None);
        let secret = migrated.get_secret("s1").unwrap().unwrap();
        assert_eq!(secret.encrypted.title, vec![4]);
        assert_eq!(secret.encrypted.space, None);
        let version = migrated.get_version("s1", 1).unwrap().unwrap();
        assert_eq!(version.encrypted.title, vec![1]);
        assert_eq!(version.encrypted.space, None);
        drop(migrated);

        let reopened = Store::open(&path).unwrap();
        assert_eq!(user_version(&reopened.conn).unwrap(), SCHEMA_VERSION);
    }

    #[test]
    fn a_spaceless_vault_labelled_current_is_refused_cleanly() {
        let (dir, store) = open_temp_store();
        store.insert_secret(&test_secret("s1")).unwrap();
        drop(store);
        let path = spaceless_copy(dir.path(), SCHEMA_VERSION);
        assert!(matches!(
            Store::probe(&path).unwrap_err(),
            StoreError::Corrupt
        ));
        assert!(matches!(
            Store::open(&path).err().unwrap(),
            StoreError::Corrupt
        ));
    }

    #[test]
    fn analyzed_vaults_of_either_version_still_open() {
        for labelled in [SPACELESS_SCHEMA_VERSION, SCHEMA_VERSION] {
            let (dir, store) = open_temp_store();
            store.insert_secret(&test_secret("s1")).unwrap();
            drop(store);
            let path = if labelled == SCHEMA_VERSION {
                dir.path().join("vault.db")
            } else {
                spaceless_copy(dir.path(), labelled)
            };
            Connection::open(&path)
                .unwrap()
                .execute_batch("ANALYZE;")
                .unwrap();
            assert!(Store::probe(&path).unwrap().is_some(), "{labelled}");
            let store = Store::open(&path).unwrap();
            assert!(store.get_secret("s1").unwrap().is_some(), "{labelled}");
        }
    }

    #[test]
    fn a_spaceless_label_on_a_vault_with_current_columns_is_refused() {
        let (dir, store) = open_temp_store();
        drop(store);
        let path = dir.path().join("vault.db");
        set_user_version(&path, SPACELESS_SCHEMA_VERSION);
        assert!(matches!(
            Store::probe(&path).unwrap_err(),
            StoreError::Corrupt
        ));
        assert!(matches!(
            Store::open(&path).err().unwrap(),
            StoreError::Corrupt
        ));
    }

    #[test]
    fn spaceless_columns_that_would_collide_with_the_migration_are_refused() {
        for added in [
            "ALTER TABLE secrets ADD COLUMN ENCRYPTED_SPACE BLOB;",
            "ALTER TABLE secrets ADD COLUMN encrypted_space BLOB AS (encrypted_title);",
            "ALTER TABLE vault_meta ADD COLUMN Encrypted_UI_State BLOB;",
        ] {
            let (dir, store) = open_temp_store();
            drop(store);
            let path = spaceless_copy(dir.path(), SPACELESS_SCHEMA_VERSION);
            Connection::open(&path)
                .unwrap()
                .execute_batch(added)
                .unwrap();
            assert!(
                matches!(Store::probe(&path).unwrap_err(), StoreError::Corrupt),
                "{added}"
            );
            assert!(
                matches!(Store::open(&path).err().unwrap(), StoreError::Corrupt),
                "{added}"
            );
        }
    }

    #[test]
    fn generated_columns_are_refused_in_either_version() {
        for labelled in [SPACELESS_SCHEMA_VERSION, SCHEMA_VERSION] {
            let (dir, store) = open_temp_store();
            drop(store);
            let path = if labelled == SCHEMA_VERSION {
                dir.path().join("vault.db")
            } else {
                spaceless_copy(dir.path(), labelled)
            };
            Connection::open(&path)
                .unwrap()
                .execute_batch(
                    "ALTER TABLE secret_versions ADD COLUMN shadow BLOB AS (encrypted_title);",
                )
                .unwrap();
            assert!(
                matches!(Store::probe(&path).unwrap_err(), StoreError::Corrupt),
                "{labelled}"
            );
            assert!(
                matches!(Store::open(&path).err().unwrap(), StoreError::Corrupt),
                "{labelled}"
            );
        }
    }

    #[test]
    fn required_columns_match_whatever_their_case() {
        let (dir, store) = open_temp_store();
        drop(store);
        let path = dir.path().join("vault.db");
        Connection::open(&path)
            .unwrap()
            .execute_batch("ALTER TABLE secrets RENAME COLUMN encrypted_url TO ENCRYPTED_URL;")
            .unwrap();
        assert!(Store::probe(&path).unwrap().is_some());
        Store::open(&path).unwrap();
    }

    #[test]
    fn refuses_a_vault_missing_a_required_column() {
        for (labelled, column) in [
            (SPACELESS_SCHEMA_VERSION, "encrypted_url"),
            (SCHEMA_VERSION, "encrypted_url"),
            (SCHEMA_VERSION, "encrypted_space"),
        ] {
            let (dir, store) = open_temp_store();
            drop(store);
            let path = dir.path().join("vault.db");
            Connection::open(&path)
                .unwrap()
                .execute_batch(&format!(
                    "ALTER TABLE secrets DROP COLUMN {column};
                     PRAGMA user_version = {labelled};"
                ))
                .unwrap();
            assert!(
                matches!(Store::probe(&path).unwrap_err(), StoreError::Corrupt),
                "{labelled} {column}"
            );
            assert!(
                matches!(Store::open(&path).err().unwrap(), StoreError::Corrupt),
                "{labelled} {column}"
            );
        }
    }

    #[test]
    fn a_current_vault_without_the_ui_state_column_gains_it() {
        let (dir, store) = open_temp_store();
        drop(store);
        let path = dir.path().join("vault.db");
        Connection::open(&path)
            .unwrap()
            .execute_batch("ALTER TABLE vault_meta DROP COLUMN encrypted_ui_state;")
            .unwrap();
        assert!(Store::probe(&path).unwrap().is_some());

        let store = Store::open(&path).unwrap();
        assert!(has_column(&store.conn, UI_STATE_COLUMN).unwrap());
        store.set_ui_state(Some(&[1])).unwrap();
    }

    #[test]
    fn refuses_every_other_schema_version() {
        for version in [1, 2, 3, SCHEMA_VERSION + 1] {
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
    fn refuses_unexpected_or_missing_schema_objects() {
        for change in [
            "CREATE TRIGGER keep_rows BEFORE DELETE ON secrets BEGIN SELECT RAISE(IGNORE); END;",
            "CREATE VIEW everything AS SELECT * FROM secrets;",
            "CREATE TABLE extra (x INTEGER);",
            "CREATE INDEX idx_extra ON secrets(created_at);",
            "DROP TABLE secret_versions;",
            "DROP INDEX idx_secrets_deleted_at;",
        ] {
            let (dir, store) = open_temp_store();
            drop(store);
            let path = dir.path().join("vault.db");
            Connection::open(&path)
                .unwrap()
                .execute_batch(change)
                .unwrap();
            assert!(
                matches!(Store::open(&path).err().unwrap(), StoreError::Corrupt),
                "{change}"
            );
            assert!(
                matches!(Store::probe(&path).unwrap_err(), StoreError::Corrupt),
                "{change}"
            );
        }
    }

    #[test]
    fn accepts_the_index_older_vaults_still_carry_and_distrusts_the_schema() {
        let (dir, store) = open_temp_store();
        drop(store);
        let path = dir.path().join("vault.db");
        Connection::open(&path)
            .unwrap()
            .execute_batch("CREATE INDEX idx_secrets_secret_type ON secrets(secret_type);")
            .unwrap();
        assert!(Store::probe(&path).unwrap().is_some());
        let store = Store::open(&path).unwrap();
        let trusted: bool = store
            .conn
            .pragma_query_value(None, "trusted_schema", |row| row.get(0))
            .unwrap();
        assert!(!trusted);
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
