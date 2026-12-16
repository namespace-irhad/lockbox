use crate::permissions::{
    acquire_instance_lock, create_owner_only_file, restrict_permissions, OWNER_ONLY_FILE,
};
use crate::schema::{
    has_vault_meta_table, is_openable_version, user_version, verify_columns, verify_objects,
};
use crate::vault_meta::read_vault_meta;
use crate::{Store, StoreError, StoreResult, VaultMetaRecord};
use rusqlite::backup::Backup;
use rusqlite::{Connection, OpenFlags};
use std::path::{Path, PathBuf};
use std::time::Duration;

const VAULT_FILE_SUFFIXES: [&str; 3] = ["", "-wal", "-shm"];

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
        conn.pragma_update(None, "trusted_schema", false)?;
        let version = user_version(&conn)?;
        let integrity: String = conn.query_row("PRAGMA quick_check", [], |row| row.get(0))?;
        if integrity != "ok" {
            return Err(StoreError::Corrupt);
        }
        if !has_vault_meta_table(&conn)? {
            return Ok(None);
        }
        if !is_openable_version(version) {
            return Err(StoreError::UnsupportedVersion(version));
        }
        verify_objects(&conn)?;
        verify_columns(&conn, version)?;
        read_vault_meta(&conn)
    }

    pub fn restore(path: &Path, backup: &Path, set_aside: &Path) -> StoreResult<Self> {
        let instance_lock = acquire_instance_lock(path)?;
        let mut moved = Vec::new();
        let mut backup_moved_in = false;
        let mut replace = || -> StoreResult<Self> {
            for suffix in VAULT_FILE_SUFFIXES {
                let live = with_suffix(path, suffix);
                if live.exists() {
                    std::fs::rename(&live, with_suffix(set_aside, suffix))?;
                    moved.push(suffix);
                }
            }
            std::fs::rename(backup, path)?;
            backup_moved_in = true;
            Self::open_holding(path, instance_lock.try_clone()?)
        };
        let restored = replace();
        if restored.is_err() {
            put_back(path, set_aside, &moved, backup_moved_in)?;
        }
        restored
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

fn put_back(
    path: &Path,
    set_aside: &Path,
    moved: &[&str],
    backup_moved_in: bool,
) -> StoreResult<()> {
    if backup_moved_in {
        for suffix in VAULT_FILE_SUFFIXES {
            let restored = with_suffix(path, suffix);
            if restored.exists() {
                std::fs::remove_file(restored)?;
            }
        }
    }
    for suffix in moved {
        std::fs::rename(with_suffix(set_aside, suffix), with_suffix(path, suffix))?;
    }
    Ok(())
}

fn with_suffix(path: &Path, suffix: &str) -> PathBuf {
    let mut joined = path.as_os_str().to_owned();
    joined.push(suffix);
    joined.into()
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
    use crate::{Store, StoreError};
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
    fn restore_swaps_in_the_backup_and_sets_the_live_vault_aside() {
        let (dir, store) = open_temp_store();
        let backup = dir.path().join("backup.db");
        store.backup_to(&backup).unwrap();
        store.insert_secret(&test_secret("live")).unwrap();
        drop(store);
        let path = dir.path().join("vault.db");
        let aside = dir.path().join("vault.db.pre-restore");

        let restored = Store::restore(&path, &backup, &aside).unwrap();
        assert!(restored.get_secret("live").unwrap().is_none());
        assert!(!backup.exists());
        assert!(matches!(
            Store::open(&path).err().unwrap(),
            StoreError::AlreadyOpen
        ));
        drop(restored);
        assert!(Store::open(&aside)
            .unwrap()
            .get_secret("live")
            .unwrap()
            .is_some());
    }

    #[test]
    fn restore_replaces_a_live_vault_that_no_longer_opens() {
        let (dir, store) = open_temp_store();
        let backup = dir.path().join("backup.db");
        store.backup_to(&backup).unwrap();
        drop(store);
        let path = dir.path().join("vault.db");
        std::fs::write(&path, vec![7_u8; 4096]).unwrap();
        assert!(Store::open(&path).is_err());

        let aside = dir.path().join("vault.db.pre-restore");
        let restored = Store::restore(&path, &backup, &aside).unwrap();
        assert!(restored.vault_flags().unwrap().initialized);
        assert_eq!(std::fs::read(&aside).unwrap(), vec![7_u8; 4096]);
    }

    #[test]
    fn restore_leaves_a_vault_another_instance_has_open_alone() {
        let (dir, store) = open_temp_store();
        let backup = dir.path().join("backup.db");
        store.backup_to(&backup).unwrap();
        store.insert_secret(&test_secret("live")).unwrap();
        let path = dir.path().join("vault.db");
        let aside = dir.path().join("vault.db.pre-restore");

        assert!(matches!(
            Store::restore(&path, &backup, &aside).err().unwrap(),
            StoreError::AlreadyOpen
        ));
        assert!(backup.exists());
        assert!(!aside.exists());
        assert!(store.get_secret("live").unwrap().is_some());
    }

    #[test]
    fn restore_puts_the_live_vault_back_when_the_backup_does_not_open() {
        let (dir, store) = open_temp_store();
        store.insert_secret(&test_secret("live")).unwrap();
        drop(store);
        let path = dir.path().join("vault.db");
        let aside = dir.path().join("vault.db.pre-restore");
        let backup = dir.path().join("backup.db");
        Connection::open(&backup)
            .unwrap()
            .execute_batch("CREATE TABLE other (x INTEGER);")
            .unwrap();

        assert!(matches!(
            Store::restore(&path, &backup, &aside).err().unwrap(),
            StoreError::UnsupportedVersion(0)
        ));
        assert!(!aside.exists());
        let reopened = Store::open(&path).unwrap();
        assert!(reopened.get_secret("live").unwrap().is_some());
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
