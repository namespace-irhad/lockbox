use rusqlite::Row;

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

#[derive(Debug, Clone, Copy)]
pub struct VaultFlags {
    pub initialized: bool,
    pub has_recovery: bool,
    pub has_device_key: bool,
}

#[derive(Debug, Clone)]
pub struct EncryptedColumns {
    pub title: Vec<u8>,
    pub folder: Vec<u8>,
    pub content: Vec<u8>,
    pub notes: Option<Vec<u8>>,
    pub url: Option<Vec<u8>>,
}

#[derive(Debug, Clone)]
pub struct EncryptedSecretRecord {
    pub id: String,
    pub encrypted: EncryptedColumns,
    pub environment: u8,
    pub secret_type: u8,
    pub expires_at: Option<String>,
    pub created_at: String,
    pub updated_at: String,
    pub deleted_at: Option<String>,
    pub archived_at: Option<String>,
    pub aad_version: u8,
}

#[derive(Debug, Clone)]
pub struct EncryptedVersionRecord {
    pub secret_id: String,
    pub version: u32,
    pub encrypted: EncryptedColumns,
    pub environment: u8,
    pub secret_type: u8,
    pub saved_at: String,
    pub aad_version: u8,
}

pub(crate) const SECRET_COLUMNS: &str =
    "id, encrypted_title, encrypted_project, encrypted_content, encrypted_notes, encrypted_url, \
     environment, secret_type, expires_at, created_at, updated_at, deleted_at, archived_at, \
     aad_version";

pub(crate) const VERSION_COLUMNS: &str =
    "secret_id, version, encrypted_title, encrypted_project, encrypted_content, encrypted_notes, \
     encrypted_url, environment, secret_type, saved_at, aad_version";

pub(crate) fn read_secret_row(row: &Row<'_>) -> rusqlite::Result<EncryptedSecretRecord> {
    Ok(EncryptedSecretRecord {
        id: row.get(0)?,
        encrypted: read_encrypted_columns(row, 1)?,
        environment: row.get(6)?,
        secret_type: row.get(7)?,
        expires_at: row.get(8)?,
        created_at: row.get(9)?,
        updated_at: row.get(10)?,
        deleted_at: row.get(11)?,
        archived_at: row.get(12)?,
        aad_version: row.get(13)?,
    })
}

pub(crate) fn read_version_row(row: &Row<'_>) -> rusqlite::Result<EncryptedVersionRecord> {
    Ok(EncryptedVersionRecord {
        secret_id: row.get(0)?,
        version: row.get(1)?,
        encrypted: read_encrypted_columns(row, 2)?,
        environment: row.get(7)?,
        secret_type: row.get(8)?,
        saved_at: row.get(9)?,
        aad_version: row.get(10)?,
    })
}

fn read_encrypted_columns(row: &Row<'_>, first: usize) -> rusqlite::Result<EncryptedColumns> {
    Ok(EncryptedColumns {
        title: row.get(first)?,
        folder: row.get(first + 1)?,
        content: row.get(first + 2)?,
        notes: row.get(first + 3)?,
        url: row.get(first + 4)?,
    })
}
