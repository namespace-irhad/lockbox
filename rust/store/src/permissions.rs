use crate::{StoreError, StoreResult};
use std::fs::{File, OpenOptions, Permissions};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};

pub(crate) const OWNER_ONLY_FILE: u32 = 0o600;
pub(crate) const OWNER_ONLY_DIRECTORY: u32 = 0o700;

pub(crate) fn acquire_instance_lock(vault_path: &Path) -> StoreResult<File> {
    let file = create_owner_only_file(&lock_path(vault_path))?;
    if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0 {
        return Ok(file);
    }
    let err = std::io::Error::last_os_error();
    Err(if err.raw_os_error() == Some(libc::EWOULDBLOCK) {
        StoreError::AlreadyOpen
    } else {
        StoreError::Io(err)
    })
}

fn lock_path(vault_path: &Path) -> PathBuf {
    let mut path = vault_path.as_os_str().to_owned();
    path.push(".lock");
    path.into()
}

pub(crate) fn create_owner_only_file(path: &Path) -> StoreResult<File> {
    Ok(OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .mode(OWNER_ONLY_FILE)
        .open(path)?)
}

pub(crate) fn restrict_permissions(path: &Path, mode: u32) -> StoreResult<()> {
    std::fs::set_permissions(path, Permissions::from_mode(mode))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Store;
    use tempfile::tempdir;

    fn mode_of(path: &Path) -> u32 {
        std::fs::metadata(path).unwrap().permissions().mode() & 0o777
    }

    #[test]
    fn open_leaves_existing_directory_permissions() {
        let dir = tempdir().unwrap();
        let shared = dir.path().join("shared");
        std::fs::create_dir(&shared).unwrap();
        restrict_permissions(&shared, 0o755).unwrap();
        drop(Store::open(shared.join("vault.db")).unwrap());
        assert_eq!(mode_of(&shared), 0o755);

        let fresh = dir.path().join("fresh");
        drop(Store::open(fresh.join("vault.db")).unwrap());
        assert_eq!(mode_of(&fresh), OWNER_ONLY_DIRECTORY);
        assert_eq!(mode_of(&fresh.join("vault.db")), OWNER_ONLY_FILE);
    }

    #[test]
    fn lock_file_sits_next_to_the_vault() {
        assert_eq!(
            lock_path(Path::new("/tmp/vault.db")),
            Path::new("/tmp/vault.db.lock")
        );
        assert_eq!(
            lock_path(Path::new("/tmp/backup.lockboxbackup")),
            Path::new("/tmp/backup.lockboxbackup.lock")
        );
    }

    #[test]
    fn second_open_of_the_same_vault_is_refused() {
        let dir = tempdir().unwrap();
        let path = dir.path().join("vault.db");
        let first = Store::open(&path).unwrap();
        assert!(matches!(
            Store::open(&path).err().unwrap(),
            StoreError::AlreadyOpen
        ));
        drop(first);
        Store::open(&path).unwrap();
    }
}
