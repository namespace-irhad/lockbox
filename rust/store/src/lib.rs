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
    pub encrypted_notes: Option<Vec<u8>>,
    pub encrypted_url: Option<Vec<u8>>,
    pub expires_at: Option<String>,
    pub created_at: String,
    pub updated_at: String,
    pub deleted_at: Option<String>,
    pub archived_at: Option<String>,
}

#[derive(Debug, Clone)]
pub struct EncryptedVersionRecord {
    pub secret_id: String,
    pub version: u32,
    pub encrypted_title: Vec<u8>,
    pub encrypted_project: Vec<u8>,
    pub environment: u8,
    pub secret_type: u8,
    pub encrypted_content: Vec<u8>,
    pub encrypted_notes: Option<Vec<u8>>,
    pub encrypted_url: Option<Vec<u8>>,
    pub saved_at: String,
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

const SECRET_COLUMNS: &str = "id, encrypted_title, encrypted_project, environment, secret_type, \
     encrypted_content, encrypted_notes, encrypted_url, expires_at, created_at, updated_at, \
     deleted_at, archived_at";

const VERSION_COLUMNS: &str = "secret_id, version, encrypted_title, encrypted_project, \
     environment, secret_type, encrypted_content, encrypted_notes, encrypted_url, saved_at";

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
            let drop_legacy = if has_legacy_columns {
                "ALTER TABLE vault_meta DROP COLUMN vault_key_digest;"
            } else {
                ""
            };
            self.conn.execute_batch(&format!(
                "BEGIN;
                 {drop_legacy}
                 ALTER TABLE vault_meta ADD COLUMN wrapped_vault_key_recovery BLOB;
                 ALTER TABLE vault_meta ADD COLUMN wrapped_vault_key_device BLOB;
                 PRAGMA user_version = 1;
                 COMMIT;"
            ))?;
        }
        if version < 2 {
            self.conn.execute_batch(
                "BEGIN;
                 ALTER TABLE secrets ADD COLUMN deleted_at TEXT;
                 CREATE TABLE secret_versions (
                   secret_id TEXT NOT NULL REFERENCES secrets(id) ON DELETE CASCADE,
                   version INTEGER NOT NULL,
                   encrypted_title BLOB NOT NULL,
                   encrypted_project BLOB NOT NULL,
                   environment INTEGER NOT NULL,
                   secret_type INTEGER NOT NULL,
                   encrypted_content BLOB NOT NULL,
                   saved_at TEXT NOT NULL,
                   PRIMARY KEY (secret_id, version)
                 );
                 CREATE INDEX idx_secrets_deleted_at ON secrets(deleted_at);
                 PRAGMA user_version = 2;
                 COMMIT;",
            )?;
        }
        if version < 3 {
            self.conn.execute_batch(
                "BEGIN;
                 ALTER TABLE secrets ADD COLUMN encrypted_notes BLOB;
                 ALTER TABLE secrets ADD COLUMN encrypted_url BLOB;
                 ALTER TABLE secrets ADD COLUMN expires_at TEXT;
                 ALTER TABLE secrets ADD COLUMN archived_at TEXT;
                 ALTER TABLE secret_versions ADD COLUMN encrypted_notes BLOB;
                 ALTER TABLE secret_versions ADD COLUMN encrypted_url BLOB;
                 PRAGMA user_version = 3;
                 COMMIT;",
            )?;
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
        versions: &[EncryptedVersionRecord],
    ) -> StoreResult<()> {
        self.conn.pragma_update(None, "synchronous", "FULL")?;
        let result = self.rotate_vault_tx(meta, secrets, versions);
        let restore = self.conn.pragma_update(None, "synchronous", "NORMAL");
        result?;
        restore?;
        Ok(())
    }

    fn rotate_vault_tx(
        &mut self,
        meta: &VaultMetaRecord,
        secrets: &[EncryptedSecretRecord],
        versions: &[EncryptedVersionRecord],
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
                    encrypted_content = ?3,
                    encrypted_notes = ?4,
                    encrypted_url = ?5
                WHERE id = ?6
                ",
            )?;
            for record in secrets {
                let changed = stmt.execute(params![
                    record.encrypted_title,
                    record.encrypted_project,
                    record.encrypted_content,
                    record.encrypted_notes,
                    record.encrypted_url,
                    record.id,
                ])?;
                if changed == 0 {
                    return Err(StoreError::SecretNotFound);
                }
            }
        }
        {
            let mut stmt = tx.prepare(
                "
                UPDATE secret_versions
                SET encrypted_title = ?1,
                    encrypted_project = ?2,
                    encrypted_content = ?3,
                    encrypted_notes = ?4,
                    encrypted_url = ?5
                WHERE secret_id = ?6 AND version = ?7
                ",
            )?;
            for record in versions {
                let changed = stmt.execute(params![
                    record.encrypted_title,
                    record.encrypted_project,
                    record.encrypted_content,
                    record.encrypted_notes,
                    record.encrypted_url,
                    record.secret_id,
                    record.version,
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
            &format!(
                "INSERT INTO secrets ({SECRET_COLUMNS}) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)"
            ),
            params![
                record.id,
                record.encrypted_title,
                record.encrypted_project,
                record.environment,
                record.secret_type,
                record.encrypted_content,
                record.encrypted_notes,
                record.encrypted_url,
                record.expires_at,
                record.created_at,
                record.updated_at,
                record.deleted_at,
                record.archived_at,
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
                encrypted_notes = ?6,
                encrypted_url = ?7,
                expires_at = ?8,
                updated_at = ?9
            WHERE id = ?10
            ",
            params![
                record.encrypted_title,
                record.encrypted_project,
                record.environment,
                record.secret_type,
                record.encrypted_content,
                record.encrypted_notes,
                record.encrypted_url,
                record.expires_at,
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
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {SECRET_COLUMNS} FROM secrets WHERE id = ?1"
        ))?;
        let mut rows = stmt.query(params![id])?;
        match rows.next()? {
            Some(row) => Ok(Some(read_secret_row(row)?)),
            None => Ok(None),
        }
    }

    pub fn list_secrets(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        self.query_secrets(&format!(
            "SELECT {SECRET_COLUMNS} FROM secrets \
             WHERE deleted_at IS NULL AND archived_at IS NULL ORDER BY updated_at DESC"
        ))
    }

    pub fn list_archived(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        self.query_secrets(&format!(
            "SELECT {SECRET_COLUMNS} FROM secrets \
             WHERE deleted_at IS NULL AND archived_at IS NOT NULL ORDER BY archived_at DESC"
        ))
    }

    pub fn archive_secret(&self, id: &str, archived_at: &str) -> StoreResult<()> {
        let changed = self.conn.execute(
            "UPDATE secrets SET archived_at = ?1 \
             WHERE id = ?2 AND deleted_at IS NULL AND archived_at IS NULL",
            params![archived_at, id],
        )?;
        if changed == 0 {
            return Err(StoreError::SecretNotFound);
        }
        Ok(())
    }

    pub fn unarchive_secret(&self, id: &str) -> StoreResult<()> {
        let changed = self.conn.execute(
            "UPDATE secrets SET archived_at = NULL WHERE id = ?1 AND archived_at IS NOT NULL",
            params![id],
        )?;
        if changed == 0 {
            return Err(StoreError::SecretNotFound);
        }
        Ok(())
    }

    pub fn list_trashed(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        self.query_secrets(&format!(
            "SELECT {SECRET_COLUMNS} FROM secrets WHERE deleted_at IS NOT NULL \
             ORDER BY deleted_at DESC"
        ))
    }

    pub fn list_all_secrets(&self) -> StoreResult<Vec<EncryptedSecretRecord>> {
        self.query_secrets(&format!(
            "SELECT {SECRET_COLUMNS} FROM secrets ORDER BY updated_at DESC"
        ))
    }

    fn query_secrets(&self, sql: &str) -> StoreResult<Vec<EncryptedSecretRecord>> {
        let mut stmt = self.conn.prepare(sql)?;
        let mut rows = stmt.query([])?;
        let mut records = Vec::new();
        while let Some(row) = rows.next()? {
            records.push(read_secret_row(row)?);
        }
        Ok(records)
    }

    pub fn trash_secret(&self, id: &str, deleted_at: &str) -> StoreResult<()> {
        let changed = self.conn.execute(
            "UPDATE secrets SET deleted_at = ?1 WHERE id = ?2 AND deleted_at IS NULL",
            params![deleted_at, id],
        )?;
        if changed == 0 {
            return Err(StoreError::SecretNotFound);
        }
        Ok(())
    }

    pub fn restore_secret(&self, id: &str) -> StoreResult<()> {
        let changed = self.conn.execute(
            "UPDATE secrets SET deleted_at = NULL WHERE id = ?1 AND deleted_at IS NOT NULL",
            params![id],
        )?;
        if changed == 0 {
            return Err(StoreError::SecretNotFound);
        }
        Ok(())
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

    pub fn purge_trashed_before(&self, cutoff: &str) -> StoreResult<u32> {
        let removed = self.conn.execute(
            "DELETE FROM secrets WHERE deleted_at IS NOT NULL AND deleted_at < ?1",
            params![cutoff],
        )?;
        Ok(removed as u32)
    }

    pub fn empty_trash(&self) -> StoreResult<u32> {
        let removed = self
            .conn
            .execute("DELETE FROM secrets WHERE deleted_at IS NOT NULL", [])?;
        Ok(removed as u32)
    }

    pub fn next_version(&self, secret_id: &str) -> StoreResult<u32> {
        let next: u32 = self.conn.query_row(
            "SELECT COALESCE(MAX(version), 0) + 1 FROM secret_versions WHERE secret_id = ?1",
            params![secret_id],
            |row| row.get(0),
        )?;
        Ok(next)
    }

    pub fn insert_version(&self, record: &EncryptedVersionRecord, cap: u32) -> StoreResult<()> {
        let tx = self.conn.unchecked_transaction()?;
        tx.execute(
            &format!(
                "INSERT INTO secret_versions ({VERSION_COLUMNS}) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)"
            ),
            params![
                record.secret_id,
                record.version,
                record.encrypted_title,
                record.encrypted_project,
                record.environment,
                record.secret_type,
                record.encrypted_content,
                record.encrypted_notes,
                record.encrypted_url,
                record.saved_at,
            ],
        )?;
        tx.execute(
            "DELETE FROM secret_versions WHERE secret_id = ?1 AND version + ?2 <= ?3",
            params![record.secret_id, cap, record.version],
        )?;
        tx.commit()?;
        Ok(())
    }

    pub fn list_versions(&self, secret_id: &str) -> StoreResult<Vec<EncryptedVersionRecord>> {
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {VERSION_COLUMNS} FROM secret_versions WHERE secret_id = ?1 \
             ORDER BY version DESC"
        ))?;
        let mut rows = stmt.query(params![secret_id])?;
        let mut records = Vec::new();
        while let Some(row) = rows.next()? {
            records.push(read_version_row(row)?);
        }
        Ok(records)
    }

    pub fn get_version(
        &self,
        secret_id: &str,
        version: u32,
    ) -> StoreResult<Option<EncryptedVersionRecord>> {
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {VERSION_COLUMNS} FROM secret_versions WHERE secret_id = ?1 AND version = ?2"
        ))?;
        let mut rows = stmt.query(params![secret_id, version])?;
        match rows.next()? {
            Some(row) => Ok(Some(read_version_row(row)?)),
            None => Ok(None),
        }
    }

    pub fn list_all_versions(&self) -> StoreResult<Vec<EncryptedVersionRecord>> {
        let mut stmt = self.conn.prepare(&format!(
            "SELECT {VERSION_COLUMNS} FROM secret_versions ORDER BY secret_id, version"
        ))?;
        let mut rows = stmt.query([])?;
        let mut records = Vec::new();
        while let Some(row) = rows.next()? {
            records.push(read_version_row(row)?);
        }
        Ok(records)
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
        encrypted_notes: row.get(6)?,
        encrypted_url: row.get(7)?,
        expires_at: row.get(8)?,
        created_at: row.get(9)?,
        updated_at: row.get(10)?,
        deleted_at: row.get(11)?,
        archived_at: row.get(12)?,
    })
}

fn read_version_row(row: &rusqlite::Row<'_>) -> Result<EncryptedVersionRecord, rusqlite::Error> {
    Ok(EncryptedVersionRecord {
        secret_id: row.get(0)?,
        version: row.get(1)?,
        encrypted_title: row.get(2)?,
        encrypted_project: row.get(3)?,
        environment: row.get(4)?,
        secret_type: row.get(5)?,
        encrypted_content: row.get(6)?,
        encrypted_notes: row.get(7)?,
        encrypted_url: row.get(8)?,
        saved_at: row.get(9)?,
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
                encrypted_notes: None,
                encrypted_url: None,
                expires_at: None,
                created_at: "t0".into(),
                updated_at: "t0".into(),
                deleted_at: None,
                archived_at: None,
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
        assert_eq!(version, 3);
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

    fn test_secret(id: &str) -> EncryptedSecretRecord {
        EncryptedSecretRecord {
            id: id.into(),
            encrypted_title: vec![4],
            encrypted_project: vec![5],
            environment: 0,
            secret_type: 0,
            encrypted_content: vec![6],
            encrypted_notes: None,
            encrypted_url: None,
            expires_at: None,
            created_at: "t0".into(),
            updated_at: "t0".into(),
            deleted_at: None,
            archived_at: None,
        }
    }

    fn test_version(secret_id: &str, version: u32) -> EncryptedVersionRecord {
        EncryptedVersionRecord {
            secret_id: secret_id.into(),
            version,
            encrypted_title: vec![1],
            encrypted_project: vec![2],
            environment: 0,
            secret_type: 0,
            encrypted_content: vec![3],
            encrypted_notes: None,
            encrypted_url: None,
            saved_at: "t0".into(),
        }
    }

    #[test]
    fn trash_restore_and_purge() {
        let dir = tempdir().unwrap();
        let store = Store::open(dir.path().join("vault.db")).unwrap();
        store.insert_vault_meta(&test_meta()).unwrap();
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
            StoreError::SecretNotFound
        ));

        store.restore_secret("s1").unwrap();
        assert_eq!(store.list_secrets().unwrap().len(), 2);
        assert!(matches!(
            store.restore_secret("s1").unwrap_err(),
            StoreError::SecretNotFound
        ));

        store
            .trash_secret("s1", "2026-01-01T00:00:00+00:00")
            .unwrap();
        store
            .trash_secret("s2", "2026-03-01T00:00:00+00:00")
            .unwrap();
        let purged = store
            .purge_trashed_before("2026-02-01T00:00:00+00:00")
            .unwrap();
        assert_eq!(purged, 1);
        assert!(store.get_secret("s1").unwrap().is_none());
        assert_eq!(store.empty_trash().unwrap(), 1);
        assert!(store.get_secret("s2").unwrap().is_none());
    }

    #[test]
    fn versions_cap_and_cascade() {
        let dir = tempdir().unwrap();
        let store = Store::open(dir.path().join("vault.db")).unwrap();
        store.insert_vault_meta(&test_meta()).unwrap();
        store.insert_secret(&test_secret("s1")).unwrap();

        for _ in 0..12 {
            let next = store.next_version("s1").unwrap();
            store.insert_version(&test_version("s1", next), 10).unwrap();
        }
        let versions = store.list_versions("s1").unwrap();
        assert_eq!(versions.len(), 10);
        assert_eq!(versions[0].version, 12);
        assert_eq!(versions[9].version, 3);
        assert!(store.get_version("s1", 2).unwrap().is_none());
        assert!(store.get_version("s1", 12).unwrap().is_some());

        store.delete_secret("s1").unwrap();
        assert!(store.list_versions("s1").unwrap().is_empty());
        assert!(store.list_all_versions().unwrap().is_empty());
    }

    #[test]
    fn rotate_vault_covers_versions_and_trashed() {
        let dir = tempdir().unwrap();
        let mut store = Store::open(dir.path().join("vault.db")).unwrap();
        store.insert_vault_meta(&test_meta()).unwrap();
        store.insert_secret(&test_secret("s1")).unwrap();
        store
            .trash_secret("s1", "2026-01-01T00:00:00+00:00")
            .unwrap();
        store.insert_version(&test_version("s1", 1), 10).unwrap();

        let mut rotated_secret = test_secret("s1");
        rotated_secret.encrypted_title = vec![21];
        let mut rotated_version = test_version("s1", 1);
        rotated_version.encrypted_title = vec![31];
        store
            .rotate_vault(&test_meta(), &[rotated_secret], &[rotated_version])
            .unwrap();

        assert_eq!(
            store.get_secret("s1").unwrap().unwrap().encrypted_title,
            vec![21]
        );
        assert!(store
            .get_secret("s1")
            .unwrap()
            .unwrap()
            .deleted_at
            .is_some());
        assert_eq!(
            store.get_version("s1", 1).unwrap().unwrap().encrypted_title,
            vec![31]
        );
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
                encrypted_notes: None,
                encrypted_url: None,
                expires_at: None,
                created_at: "t0".into(),
                updated_at: "t0".into(),
                deleted_at: None,
                archived_at: None,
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
            encrypted_notes: None,
            encrypted_url: None,
            expires_at: None,
            created_at: "t0".into(),
            updated_at: "t0".into(),
            deleted_at: None,
            archived_at: None,
        }];
        store.rotate_vault(&meta, &rotated, &[]).unwrap();

        let loaded = store.load_vault_meta().unwrap().unwrap();
        assert_eq!(loaded.salt, vec![7; 16]);
        assert_eq!(loaded.wrapped_vault_key_recovery, None);
        let secret = store.get_secret("s1").unwrap().unwrap();
        assert_eq!(secret.encrypted_title, vec![11]);
        assert_eq!(secret.updated_at, "t0");
    }
}
