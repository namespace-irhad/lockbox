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

#[derive(Debug, Error)]
pub enum StoreError {
    #[error("sqlite error: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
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
}

impl Store {
    pub fn open(path: impl AsRef<Path>) -> StoreResult<Self> {
        let path = path.as_ref();
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
            tighten_directory_permissions(parent)?;
        }

        let conn = Connection::open(path)?;
        tighten_file_permissions(path)?;
        conn.pragma_update(None, "foreign_keys", true)?;
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "secure_delete", "ON")?;
        conn.busy_timeout(Duration::from_secs(5))?;
        conn.set_db_config(DbConfig::SQLITE_DBCONFIG_DEFENSIVE, true)?;
        let store = Self { conn };
        store.init_schema()?;
        Ok(store)
    }

    pub fn init_schema(&self) -> StoreResult<()> {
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

    pub fn has_vault_meta(&self) -> StoreResult<bool> {
        let mut stmt = self
            .conn
            .prepare("SELECT EXISTS(SELECT 1 FROM vault_meta WHERE id = 1)")?;
        let exists: i64 = stmt.query_row([], |row| row.get(0))?;
        Ok(exists == 1)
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
                created_at: row.get(5)?,
                updated_at: row.get(6)?,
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
              wrapped_vault_key_pw, created_at, updated_at
            ) VALUES (1, ?1, ?2, ?3, ?4, ?5, ?6, ?7)
            ",
            params![
                meta.salt,
                meta.argon2_memory_kib,
                meta.argon2_iterations,
                meta.argon2_parallelism,
                meta.wrapped_vault_key_pw,
                meta.created_at,
                meta.updated_at,
            ],
        )?;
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
            Some(row) => Ok(Some(EncryptedSecretRecord {
                id: row.get(0)?,
                encrypted_title: row.get(1)?,
                encrypted_project: row.get(2)?,
                environment: row.get(3)?,
                secret_type: row.get(4)?,
                encrypted_content: row.get(5)?,
                created_at: row.get(6)?,
                updated_at: row.get(7)?,
            })),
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
            records.push(EncryptedSecretRecord {
                id: row.get(0)?,
                encrypted_title: row.get(1)?,
                encrypted_project: row.get(2)?,
                environment: row.get(3)?,
                secret_type: row.get(4)?,
                encrypted_content: row.get(5)?,
                created_at: row.get(6)?,
                updated_at: row.get(7)?,
            });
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

    #[test]
    fn opens_and_inserts_secret() {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let store = Store::open(&path).unwrap();
        assert!(!store.has_vault_meta().unwrap());

        store
            .insert_vault_meta(&VaultMetaRecord {
                salt: vec![1; 16],
                argon2_memory_kib: 8,
                argon2_iterations: 1,
                argon2_parallelism: 1,
                wrapped_vault_key_pw: vec![2; 48],
                created_at: "t0".into(),
                updated_at: "t0".into(),
            })
            .unwrap();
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
}
