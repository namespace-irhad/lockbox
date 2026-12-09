use crate::permissions::{create_owner_only_file, restrict_permissions, OWNER_ONLY_FILE};
use crate::schema::{has_vault_meta_table, user_version, SCHEMA_VERSION};
use crate::vault_meta::read_vault_meta;
use crate::{Store, StoreError, StoreResult, VaultMetaRecord};
use rusqlite::backup::Backup;
use rusqlite::{Connection, OpenFlags};
use std::path::Path;
use std::time::Duration;

impl Store {
    pub fn probe(path: impl AsRef<Path>) -> StoreResult<Option<VaultMetaRecord>> {
        let uri = format!(
            "file:{}?mode=ro&immutable=1",
            sqlite_uri_path(path.as_ref())
        );
        let conn = Connection::open_with_flags(
            uri,
            OpenFlags::SQLITE_OPEN_READ_ONLY
                | OpenFlags::SQLITE_OPEN_URI
                | OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        let version = user_version(&conn)?;
        let integrity: String = conn.query_row("PRAGMA quick_check", [], |row| row.get(0))?;
        if integrity != "ok" {
            return Err(StoreError::Corrupt);
        }
        if !has_vault_meta_table(&conn)? {
            return Ok(None);
        }
        if version != SCHEMA_VERSION {
            return Err(StoreError::UnsupportedVersion(version));
        }
        read_vault_meta(&conn)
    }

    pub fn backup_to(&self, destination: &Path) -> StoreResult<()> {
        create_owner_only_file(destination)?;
        let mut target = Connection::open(destination)?;
        restrict_permissions(destination, OWNER_ONLY_FILE)?;
        target.pragma_update(None, "secure_delete", "ON")?;
        let backup = Backup::new(&self.conn, &mut target)?;
        backup.run_to_completion(64, Duration::from_millis(50), None)?;
        drop(backup);
        target.execute(
            "UPDATE vault_meta SET wrapped_vault_key_device = NULL WHERE id = 1",
            [],
        )?;
        target.pragma_update(None, "wal_checkpoint", "TRUNCATE")?;
        Ok(())
    }
}

fn sqlite_uri_path(path: &Path) -> String {
    let mut escaped = String::new();
    for c in path.to_string_lossy().chars() {
        match c {
            '%' => escaped.push_str("%25"),
            '?' => escaped.push_str("%3f"),
            '#' => escaped.push_str("%23"),
            _ => escaped.push(c),
        }
    }
    escaped
}

#[cfg(test)]
mod tests {
    use crate::test_support::{open_temp_store, test_secret};
    use crate::Store;
    use rusqlite::Connection;
    use std::fs::Permissions;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn probe_reads_backup_without_side_effects() {
        let (dir, store) = open_temp_store();
        let backups = dir.path().join("backups dir #1?");
        std::fs::create_dir(&backups).unwrap();
        let backup = backups.join("vault.lockboxbackup");
        store.backup_to(&backup).unwrap();
        let files_before = std::fs::read_dir(&backups).unwrap().count();
        let bytes_before = std::fs::read(&backup).unwrap();

        let meta = Store::probe(&backup).unwrap().unwrap();
        assert_eq!(meta.salt, vec![1; 16]);
        assert_eq!(meta.argon2_memory_kib, 8);
        assert_eq!(std::fs::read_dir(&backups).unwrap().count(), files_before);
        assert_eq!(std::fs::read(&backup).unwrap(), bytes_before);
    }

    #[test]
    fn probe_tells_non_vaults_from_broken_files() {
        let dir = tempfile::tempdir().unwrap();

        let uninitialized = dir.path().join("uninitialized.db");
        drop(Store::open(&uninitialized).unwrap());
        assert!(Store::probe(&uninitialized).unwrap().is_none());

        let unrelated = dir.path().join("unrelated.db");
        Connection::open(&unrelated)
            .unwrap()
            .execute_batch("CREATE TABLE other (x INTEGER);")
            .unwrap();
        assert!(Store::probe(&unrelated).unwrap().is_none());

        let junk = dir.path().join("junk.db");
        std::fs::write(&junk, vec![7_u8; 4096]).unwrap();
        assert!(Store::probe(&junk).is_err());
        assert!(Store::probe(dir.path().join("missing.db")).is_err());
    }

    #[test]
    fn backup_strips_device_wrap_and_keeps_recovery_wrap() {
        let (dir, store) = open_temp_store();
        store.set_recovery_wrap(Some(&[9; 48]), "t1").unwrap();
        store.set_device_wrap(Some(&[8; 48]), "t1").unwrap();
        let backup = dir.path().join("backup.db");
        store.backup_to(&backup).unwrap();

        let meta = Store::probe(&backup).unwrap().unwrap();
        assert_eq!(meta.wrapped_vault_key_recovery, Some(vec![9; 48]));
        assert_eq!(meta.wrapped_vault_key_device, None);
        assert!(store.vault_flags().unwrap().has_device_key);
    }

    #[test]
    fn backup_file_does_not_keep_the_device_wrap_bytes() {
        let (dir, store) = open_temp_store();
        let device_wrap: Vec<u8> = (0..1000).map(|i| (i % 251) as u8).collect();
        store.set_device_wrap(Some(&device_wrap), "t1").unwrap();
        let backup = dir.path().join("backup.db");
        store.backup_to(&backup).unwrap();

        let bytes = std::fs::read(&backup).unwrap();
        assert!(!bytes.windows(8).any(|window| window == &device_wrap[..8]));
    }

    #[test]
    fn backup_restricts_an_existing_destination_to_its_owner() {
        let (dir, store) = open_temp_store();
        let backup = dir.path().join("backup.db");
        std::fs::write(&backup, []).unwrap();
        std::fs::set_permissions(&backup, Permissions::from_mode(0o644)).unwrap();
        store.backup_to(&backup).unwrap();

        let mode = std::fs::metadata(&backup).unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o600);
    }

    #[test]
    fn backup_overwrites_existing_file() {
        let (dir, store) = open_temp_store();
        let backup = dir.path().join("backup.db");
        store.backup_to(&backup).unwrap();
        store.insert_secret(&test_secret("s1")).unwrap();
        store.backup_to(&backup).unwrap();
        drop(store);

        let restored = Store::open(&backup).unwrap();
        assert!(restored.get_secret("s1").unwrap().is_some());
    }
}
