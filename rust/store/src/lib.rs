mod backup;
mod permissions;
mod records;
mod rekey;
mod schema;
mod secrets;
#[cfg(test)]
mod test_support;
mod vault_meta;
mod versions;

pub use records::{
    EncryptedColumns, EncryptedSecretRecord, EncryptedVersionRecord, VaultFlags, VaultMetaRecord,
};

use permissions::{
    acquire_instance_lock, create_owner_only_file, restrict_permissions, OWNER_ONLY_DIRECTORY,
    OWNER_ONLY_FILE,
};
use rusqlite::config::DbConfig;
use rusqlite::Connection;
use std::fs::File;
use std::path::Path;
use std::time::Duration;
use thiserror::Error;

#[derive(Debug, Error)]
pub enum StoreError {
    #[error("sqlite error: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
    #[error("the vault is already open in another Lockbox instance")]
    AlreadyOpen,
    #[error("vault meta record missing")]
    VaultMetaMissing,
    #[error("secret not found")]
    SecretNotFound,
    #[error("the secret changed since it was read")]
    Conflict,
    #[error("{0}")]
    InvalidState(&'static str),
    #[error("vault schema version {0} is not supported by this version of Lockbox")]
    UnsupportedVersion(i64),
    #[error("the vault file failed its integrity check")]
    Corrupt,
}

pub type StoreResult<T> = Result<T, StoreError>;

pub struct Store {
    conn: Connection,
    _instance_lock: File,
}

impl Store {
    pub fn open(path: impl AsRef<Path>) -> StoreResult<Self> {
        let path = path.as_ref();
        if let Some(missing_parent) = path
            .parent()
            .filter(|parent| !parent.as_os_str().is_empty() && !parent.exists())
        {
            std::fs::create_dir_all(missing_parent)?;
            restrict_permissions(missing_parent, OWNER_ONLY_DIRECTORY)?;
        }
        Self::open_holding(path, acquire_instance_lock(path)?)
    }

    fn open_holding(path: &Path, instance_lock: File) -> StoreResult<Self> {
        create_owner_only_file(path)?;

        let conn = Connection::open(path)?;
        restrict_permissions(path, OWNER_ONLY_FILE)?;
        conn.pragma_update(None, "trusted_schema", false)?;
        conn.pragma_update(None, "foreign_keys", true)?;
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "synchronous", "FULL")?;
        conn.pragma_update(None, "secure_delete", "ON")?;
        conn.busy_timeout(Duration::from_secs(5))?;
        conn.set_db_config(DbConfig::SQLITE_DBCONFIG_DEFENSIVE, true)?;
        schema::create_or_verify(&conn)?;
        Ok(Self {
            conn,
            _instance_lock: instance_lock,
        })
    }

    pub(crate) fn execute_expecting_change(
        &self,
        sql: &str,
        params: impl rusqlite::Params,
        err: StoreError,
    ) -> StoreResult<()> {
        require_changed(self.conn.execute(sql, params)?, err)
    }
}

pub(crate) fn require_changed(changed: usize, err: StoreError) -> StoreResult<()> {
    if changed == 0 {
        return Err(err);
    }
    Ok(())
}
