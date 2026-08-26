use rusqlite::config::DbConfig;
use rusqlite::{params, Connection};
#[cfg(unix)]
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::time::Duration;
use thiserror::Error;

#[derive(Debug, Clone)]
pub struct VaultMetaRecord {
    pub salt: Vec<u8>,
    pub argon2_memory_kib: u32,
    pub argon2_iterations: u32,
    pub argon2_parallelism: u32,
    pub wrapped_vault_key_pw: Vec<u8>,
    pub wrapped_vault_key_recovery: Option<Vec<u8>>,
    pub wrapped_vault_key_device: Option<Vec<u8>>,
    pub created_at: String,
    pub updated_at: String,
}

#[derive(Debug, Clone)]
pub struct EncryptedSecretRecord {
    pub id: String,
    pub encrypted_title: Vec<u8>,
    pub encrypted_project: Vec<u8>,
    pub environment: u8,
    pub secret_type: u8,
    pub encrypted_content: Vec<u8>,
    pub created_at: String,
    pub updated_at: String,
}

#[derive(Debug, Clone, Copy)]
pub struct WrapFlags {
    pub initialized: bool,
    pub has_recovery: bool,
    pub has_device: bool,
}

#[derive(Debug, Error)]
pub enum StoreError {
    #[error("sqlite error: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
    #[error("the vault is already open in another Lockbox instance")]
    AlreadyOpen,
    #[error("vault meta record already exists")]
    VaultMetaExists,
    #[error("vault meta record missing")]
    VaultMetaMissing,
    #[error("secret not found")]
    SecretNotFound,
}

pub type StoreResult<T> = Result<T, StoreError>;

pub struct Store {
    conn: Connection,
    _instance_lock: Option<std::fs::File>,
}

impl Store {
    pub fn open(path: impl AsRef<Path>) -> StoreResult<Self> {
        let path = path.as_ref();
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
            tighten_directory_permissions(parent)?;
        }
        let instance_lock = acquire_instance_lock(path)?;
        precreate_restricted(path)?;

        let conn = Connection::open(path)?;
        tighten_file_permissions(path)?;
        conn.pragma_update(None, "foreign_keys", true)?;
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "secure_delete", "ON")?;
        conn.busy_timeout(Duration::from_secs(5))?;
        conn.set_db_config(DbConfig::SQLITE_DBCONFIG_DEFENSIVE, true)?;
        let store = Self {
            conn,
            _instance_lock: instance_lock,
        };
        store.init_schema()?;
        store.migrate()?;
        Ok(store)
    }

    fn init_schema(&self) -> StoreResult<()> {
        self.conn.execute_batch(
            "
            CREATE TABLE IF NOT EXISTS vault_meta (
              id INTEGER PRIMARY KEY CHECK (id = 1),
              salt BLOB NOT NULL,
              argon2_memory_kib INTEGER NOT NULL,
              argon2_iterations INTEGER NOT NULL,
              argon2_parallelism INTEGER NOT NULL,
              wrapped_vault_key_pw BLOB NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS secrets (
              id TEXT PRIMARY KEY,
              encrypted_title BLOB NOT NULL,
              encrypted_project BLOB NOT NULL,
              environment INTEGER NOT NULL,
              secret_type INTEGER NOT NULL,
              encrypted_content BLOB NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            );

            CREATE INDEX IF NOT EXISTS idx_secrets_updated_at
              ON secrets(updated_at DESC);
            CREATE INDEX IF NOT EXISTS idx_secrets_secret_type
              ON secrets(secret_type);
            ",
        )?;
        Ok(())
    }

    fn migrate(&self) -> StoreResult<()> {
        let version: i64 = self
            .conn
            .pragma_query_value(None, "user_version", |row| row.get(0))?;
        if version < 1 {
            let has_legacy_columns: bool = self
                .conn
                .prepare(
                    "SELECT 1 FROM pragma_table_info('vault_meta') WHERE name = 'vault_key_digest'",
                )?
                .exists([])?;
            if has_legacy_columns {
                self.conn.execute_batch(
                    "BEGIN;
                     ALTER TABLE vault_meta DROP COLUMN vault_key_digest;
                     ALTER TABLE vault_meta ADD COLUMN wrapped_vault_key_recovery BLOB;
                     ALTER TABLE vault_meta ADD COLUMN wrapped_vault_key_device BLOB;
                     PRAGMA user_version = 1;
                     COMMIT;",
                )?;
            } else {
                self.conn.execute_batch(
                    "BEGIN;
                     ALTER TABLE vault_meta ADD COLUMN wrapped_vault_key_recovery BLOB;
                     ALTER TABLE vault_meta ADD COLUMN wrapped_vault_key_device BLOB;
                     PRAGMA user_version = 1;
                     COMMIT;",
                )?;
            }
        }
        Ok(())
    }

    pub fn wrap_flags(&self) -> StoreResult<WrapFlags> {
        let mut stmt = self.conn.prepare(
            "
            SELECT
              wrapped_vault_key_recovery IS NOT NULL,
              wrapped_vault_key_device IS NOT NULL
            FROM vault_meta
            WHERE id = 1
            ",
        )?;
        let mut rows = stmt.query([])?;
        match rows.next()? {
            Some(row) => Ok(WrapFlags {
                initialized: true,
                has_recovery: row.get(0)?,
                has_device: row.get(1)?,
            }),
            None => Ok(WrapFlags {
                initialized: false,
                has_recovery: false,
                has_device: false,
            }),
        }
    }

    pub fn has_vault_meta(&self) -> StoreResult<bool> {
        Ok(self.wrap_flags()?.initialized)
    }

    pub fn load_vault_meta(&self) -> StoreResult<Option<VaultMetaRecord>> {
        let mut stmt = self.conn.prepare(
            "
            SELECT
              salt,
              argon2_memory_kib,
              argon2_iterations,
              argon2_parallelism,
              wrapped_vault_key_pw,
              wrapped_vault_key_recovery,
              wrapped_vault_key_device,
              created_at,
              updated_at
            FROM vault_meta
            WHERE id = 1
            ",
        )?;
        let mut rows = stmt.query([])?;
        match rows.next()? {
            Some(row) => Ok(Some(VaultMetaRecord {
                salt: row.get(0)?,
                argon2_memory_kib: row.get(1)?,
                argon2_iterations: row.get(2)?,
                argon2_parallelism: row.get(3)?,
                wrapped_vault_key_pw: row.get(4)?,
                wrapped_vault_key_recovery: row.get(5)?,
                wrapped_vault_key_device: row.get(6)?,
                created_at: row.get(7)?,
                updated_at: row.get(8)?,
            })),
            None => Ok(None),
        }
    }

    pub fn insert_vault_meta(&self, meta: &VaultMetaRecord) -> StoreResult<()> {
        if self.has_vault_meta()? {
            return Err(StoreError::VaultMetaExists);
        }
        self.conn.execute(
            "
            INSERT INTO vault_meta (
              id, salt, argon2_memory_kib, argon2_iterations, argon2_parallelism,
              wrapped_vault_key_pw, wrapped_vault_key_recovery, wrapped_vault_key_device,
              created_at, updated_at
            ) VALUES (1, ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
            ",
            params![
                meta.salt,
                meta.argon2_memory_kib,
                meta.argon2_iterations,
                meta.argon2_parallelism,
                meta.wrapped_vault_key_pw,
                meta.wrapped_vault_key_recovery,
                meta.wrapped_vault_key_device,
                meta.created_at,
                meta.updated_at,
            ],
        )?;
        Ok(())
    }

    pub fn set_recovery_wrap(&self, wrap: Option<&[u8]>, updated_at: &str) -> StoreResult<()> {
        self.set_wrap_column("wrapped_vault_key_recovery", wrap, updated_at)
    }

    pub fn set_device_wrap(&self, wrap: Option<&[u8]>, updated_at: &str) -> StoreResult<()> {
        self.set_wrap_column("wrapped_vault_key_device", wrap, updated_at)
    }

    fn set_wrap_column(
        &self,
        column: &'static str,
        wrap: Option<&[u8]>,
        updated_at: &str,
    ) -> StoreResult<()> {
        let changed = self.conn.execute(
            &format!("UPDATE vault_meta SET {column} = ?1, updated_at = ?2 WHERE id = 1"),
            params![wrap, updated_at],
        )?;
        if changed == 0 {
            return Err(StoreError::VaultMetaMissing);
        }
        Ok(())
    }

    pub fn rotate_vault(
        &mut self,
        meta: &VaultMetaRecord,
        secrets: &[EncryptedSecretRecord],
    ) -> StoreResult<()> {
        self.conn.pragma_update(None, "synchronous", "FULL")?;
        let result = self.rotate_vault_tx(meta, secrets);
        let restore = self.conn.pragma_update(None, "synchronous", "NORMAL");
        result?;
        restore?;
        Ok(())
    }

    fn rotate_vault_tx(
        &mut self,
        meta: &VaultMetaRecord,
        secrets: &[EncryptedSecretRecord],
    ) -> StoreResult<()> {
        let tx = self.conn.transaction()?;
        let changed = tx.execute(
            "
            UPDATE vault_meta
            SET salt = ?1,
                argon2_memory_kib = ?2,
                argon2_iterations = ?3,
                argon2_parallelism = ?4,
                wrapped_vault_key_pw = ?5,
                wrapped_vault_key_recovery = NULL,
                wrapped_vault_key_device = NULL,
                updated_at = ?6
            WHERE id = 1
            ",
            params![
                meta.salt,
                meta.argon2_memory_kib,
                meta.argon2_iterations,
                meta.argon2_parallelism,
                meta.wrapped_vault_key_pw,
                meta.updated_at,
            ],
        )?;
        if changed == 0 {
            return Err(StoreError::VaultMetaMissing);
        }
        {
            let mut stmt = tx.prepare(
                "
                UPDATE secrets
                SET encrypted_title = ?1,
                    encrypted_project = ?2,
                    encrypted_content = ?3
                WHERE id = ?4
                ",
            )?;
            for record in secrets {
                let changed = stmt.execute(params![
                    record.encrypted_title,
                    record.encrypted_project,
                    record.encrypted_content,
                    record.id,
                ])?;
                if changed == 0 {
                    return Err(StoreError::SecretNotFound);
                }
            }
        }
        tx.commit()?;
        Ok(())
    }

    pub fn backup_to(&self, destination: &Path) -> StoreResult<()> {
        precreate_restricted(destination)?;
        let mut target = Connection::open(destination)?;
        let backup = rusqlite::backup::Backup::new(&self.conn, &mut target)?;
        backup.run_to_completion(64, Duration::from_millis(50), None)?;
        drop(backup);
        target.execute(
            "UPDATE vault_meta SET wrapped_vault_key_device = NULL WHERE id = 1",
            [],
        )?;
        target.pragma_update(None, "wal_checkpoint", "TRUNCATE")?;
        Ok(())
    }

    pub fn insert_secret(&self, record: &EncryptedSecretRecord) -> StoreResult<()> {
        self.conn.execute(
            "
            INSERT INTO secrets (
              id, encrypted_title, encrypted_project, environment, secret_type,
              encrypted_content, created_at, updated_at
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
            ",
            params![
                record.id,
                record.encrypted_title,
                record.encrypted_project,
                record.environment,
                record.secret_type,
                record.encrypted_content,
                record.created_at,
                record.updated_at,
            ],
        )?;
        Ok(())
    }

    pub fn update_secret(&self, record: &EncryptedSecretRecord) -> StoreResult<()> {
        let changed = self.conn.execute(
            "
            UPDATE secrets
            SET encrypted_title = ?1,
                encrypted_project = ?2,
                environment = ?3,
                secret_type = ?4,
                encrypted_content = ?5,
                updated_at = ?6
            WHERE id = ?7
            ",
            params![
                record.encrypted_title,
                record.encrypted_project,
                record.environment,
                record.secret_type,
                record.encrypted_content,
                record.updated_at,
                record.id,
            ],
        )?;
        if changed == 0 {
            return Err(StoreError::SecretNotFound);
        }
        Ok(())
    }

    pub fn get_secret(&self, id: &str) -> StoreResult<Option<EncryptedSecretRecord>> {
        let mut stmt = self.conn.prepare(
            "
            SELECT
              id, encrypted_title, encrypted_project, environment, secret_type,
              encrypted_content, created_at, updated_at
            FROM secrets
            WHERE id = ?1
            ",
        )?;
        let mut rows = stmt.query(params![id])?;
        match rows.next()? {
            Some(row) => Ok(Some(read_secret_row(row)?)),
            None => Ok(None),
        }
    }

    pub fn list_secrets(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        let mut stmt = self.conn.prepare(
            "
            SELECT
              id, encrypted_title, encrypted_project, environment, secret_type,
              encrypted_content, created_at, updated_at
            FROM secrets
            ORDER BY updated_at DESC
            ",
        )?;
        let mut rows = stmt.query([])?;
        let mut records = Vec::new();
        while let Some(row) = rows.next()? {
            records.push(read_secret_row(row)?);
        }
        Ok(records)
    }

    pub fn delete_secret(&self, id: &str) -> StoreResult<()> {
        let changed = self
            .conn
            .execute("DELETE FROM secrets WHERE id = ?1", params![id])?;
        if changed == 0 {
            return Err(StoreError::SecretNotFound);
        }
        Ok(())
    }
}

fn read_secret_row(row: &rusqlite::Row<'_>) -> Result<EncryptedSecretRecord, rusqlite::Error> {
    Ok(EncryptedSecretRecord {
        id: row.get(0)?,
        encrypted_title: row.get(1)?,
        encrypted_project: row.get(2)?,
        environment: row.get(3)?,
        secret_type: row.get(4)?,
        encrypted_content: row.get(5)?,
        created_at: row.get(6)?,
        updated_at: row.get(7)?,
    })
}

#[cfg(unix)]
fn acquire_instance_lock(path: &Path) -> StoreResult<Option<std::fs::File>> {
    use std::os::unix::fs::OpenOptionsExt;
    use std::os::unix::io::AsRawFd;
    let lock_path = path.with_extension("db.lock");
    let file = std::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .mode(0o600)
        .open(&lock_path)?;
    let rc = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
    if rc != 0 {
        return Err(StoreError::AlreadyOpen);
    }
    Ok(Some(file))
}

#[cfg(not(unix))]
fn acquire_instance_lock(_path: &Path) -> StoreResult<Option<std::fs::File>> {
    Ok(None)
}

#[cfg(unix)]
fn precreate_restricted(path: &Path) -> StoreResult<()> {
    use std::os::unix::fs::OpenOptionsExt;
    std::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .mode(0o600)
        .open(path)?;
    Ok(())
}

#[cfg(not(unix))]
fn precreate_restricted(_path: &Path) -> StoreResult<()> {
    Ok(())
}

#[cfg(unix)]
fn tighten_directory_permissions(path: &Path) -> StoreResult<()> {
    let mut perms = std::fs::metadata(path)?.permissions();
    perms.set_mode(0o700);
    std::fs::set_permissions(path, perms)?;
    Ok(())
}

#[cfg(not(unix))]
fn tighten_directory_permissions(_path: &Path) -> StoreResult<()> {
    Ok(())
}

#[cfg(unix)]
fn tighten_file_permissions(path: &Path) -> StoreResult<()> {
    let mut perms = std::fs::metadata(path)?.permissions();
    perms.set_mode(0o600);
    std::fs::set_permissions(path, perms)?;
    Ok(())
}

#[cfg(not(unix))]
fn tighten_file_permissions(_path: &Path) -> StoreResult<()> {
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    fn test_meta() -> VaultMetaRecord {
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

    #[test]
    fn opens_and_inserts_secret() {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let store = Store::open(&path).unwrap();
        assert!(!store.has_vault_meta().unwrap());

        store.insert_vault_meta(&test_meta()).unwrap();
        assert!(store.has_vault_meta().unwrap());

        store
            .insert_secret(&EncryptedSecretRecord {
                id: "s1".into(),
                encrypted_title: vec![4, 5],
                encrypted_project: vec![6, 7],
                environment: 0,
                secret_type: 0,
                encrypted_content: vec![8, 9],
                created_at: "t0".into(),
                updated_at: "t0".into(),
            })
            .unwrap();

        let loaded = store.get_secret("s1").unwrap().unwrap();
        assert_eq!(loaded.encrypted_title, vec![4, 5]);
        assert_eq!(store.list_secrets().unwrap().len(), 1);
        store.delete_secret("s1").unwrap();
        assert!(store.get_secret("s1").unwrap().is_none());
    }

    #[test]
    fn wrap_columns_round_trip() {
        let dir = tempdir().unwrap();
        let store = Store::open(dir.path().join("vault.db")).unwrap();
        store.insert_vault_meta(&test_meta()).unwrap();

        let flags = store.wrap_flags().unwrap();
        assert!(flags.initialized && !flags.has_recovery && !flags.has_device);

        store.set_recovery_wrap(Some(&[9; 48]), "t1").unwrap();
        store.set_device_wrap(Some(&[8; 48]), "t1").unwrap();
        let flags = store.wrap_flags().unwrap();
        assert!(flags.has_recovery && flags.has_device);

        let meta = store.load_vault_meta().unwrap().unwrap();
        assert_eq!(meta.wrapped_vault_key_recovery, Some(vec![9; 48]));

        store.set_recovery_wrap(None, "t2").unwrap();
        assert!(!store.wrap_flags().unwrap().has_recovery);
    }

    #[test]
    fn migrates_legacy_v0_database() {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        {
            let conn = Connection::open(&path).unwrap();
            conn.execute_batch(
                "
                CREATE TABLE vault_meta (
                  id INTEGER PRIMARY KEY CHECK (id = 1),
                  salt BLOB NOT NULL,
                  argon2_memory_kib INTEGER NOT NULL,
                  argon2_iterations INTEGER NOT NULL,
                  argon2_parallelism INTEGER NOT NULL,
                  wrapped_vault_key_pw BLOB NOT NULL,
                  vault_key_digest BLOB NOT NULL DEFAULT X'',
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL
                );
                CREATE TABLE secrets (
                  id TEXT PRIMARY KEY,
                  encrypted_title BLOB NOT NULL,
                  encrypted_project BLOB NOT NULL,
                  environment INTEGER NOT NULL,
                  secret_type INTEGER NOT NULL,
                  encrypted_content BLOB NOT NULL,
                  created_at TEXT NOT NULL,
                  updated_at TEXT NOT NULL
                );
                INSERT INTO vault_meta VALUES
                  (1, X'01', 8, 1, 1, X'02', X'03', 't0', 't0');
                INSERT INTO secrets VALUES
                  ('s1', X'04', X'05', 0, 0, X'06', 't0', 't0');
                ",
            )
            .unwrap();
        }

        let store = Store::open(&path).unwrap();
        let version: i64 = store
            .conn
            .pragma_query_value(None, "user_version", |row| row.get(0))
            .unwrap();
        assert_eq!(version, 1);
        let flags = store.wrap_flags().unwrap();
        assert!(flags.initialized && !flags.has_recovery && !flags.has_device);
        let meta = store.load_vault_meta().unwrap().unwrap();
        assert_eq!(meta.wrapped_vault_key_pw, vec![2]);
        assert_eq!(
            store.get_secret("s1").unwrap().unwrap().encrypted_title,
            vec![4]
        );
        drop(store);

        let reopened = Store::open(&path).unwrap();
        assert!(reopened.has_vault_meta().unwrap());
    }

    #[test]
    fn rotate_vault_replaces_meta_and_secrets() {
        let dir = tempdir().unwrap();
        let mut store = Store::open(dir.path().join("vault.db")).unwrap();
        store.insert_vault_meta(&test_meta()).unwrap();
        store.set_recovery_wrap(Some(&[9; 48]), "t1").unwrap();
        store
            .insert_secret(&EncryptedSecretRecord {
                id: "s1".into(),
                encrypted_title: vec![1],
                encrypted_project: vec![2],
                environment: 0,
                secret_type: 0,
                encrypted_content: vec![3],
                created_at: "t0".into(),
                updated_at: "t0".into(),
            })
            .unwrap();

        let mut meta = test_meta();
        meta.salt = vec![7; 16];
        meta.wrapped_vault_key_pw = vec![9; 48];
        meta.updated_at = "t2".into();
        let rotated = vec![EncryptedSecretRecord {
            id: "s1".into(),
            encrypted_title: vec![11],
            encrypted_project: vec![12],
            environment: 0,
            secret_type: 0,
            encrypted_content: vec![13],
            created_at: "t0".into(),
            updated_at: "t0".into(),
        }];
        store.rotate_vault(&meta, &rotated).unwrap();

        let loaded = store.load_vault_meta().unwrap().unwrap();
        assert_eq!(loaded.salt, vec![7; 16]);
        assert_eq!(loaded.wrapped_vault_key_recovery, None);
        let secret = store.get_secret("s1").unwrap().unwrap();
        assert_eq!(secret.encrypted_title, vec![11]);
        assert_eq!(secret.updated_at, "t0");
    }
}
