use crate::{Store, StoreError, StoreResult, VaultFlags, VaultMetaRecord};
use rusqlite::{params, Connection, OptionalExtension};

impl Store {
    pub fn vault_flags(&self) -> StoreResult<VaultFlags> {
        let flags = self
            .conn
            .query_row(
                "SELECT wrapped_vault_key_recovery IS NOT NULL, wrapped_vault_key_device IS NOT NULL \
                 FROM vault_meta WHERE id = 1",
                [],
                |row| {
                    Ok(VaultFlags {
                        initialized: true,
                        has_recovery: row.get(0)?,
                        has_device_key: row.get(1)?,
                    })
                },
            )
            .optional()?;
        Ok(flags.unwrap_or(VaultFlags {
            initialized: false,
            has_recovery: false,
            has_device_key: false,
        }))
    }

    pub fn get_vault_meta(&self) -> StoreResult<Option<VaultMetaRecord>> {
        read_vault_meta(&self.conn)
    }

    pub fn insert_vault_meta(&self, meta: &VaultMetaRecord) -> StoreResult<()> {
        self.conn.execute(
            "INSERT INTO vault_meta (
               id, salt, argon2_memory_kib, argon2_iterations, argon2_parallelism,
               wrapped_vault_key_pw, wrapped_vault_key_recovery, wrapped_vault_key_device,
               created_at, updated_at
             ) VALUES (1, ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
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

    pub fn ui_state(&self) -> StoreResult<Option<Vec<u8>>> {
        Ok(self
            .conn
            .query_row(
                "SELECT CASE WHEN typeof(encrypted_ui_state) = 'blob' THEN encrypted_ui_state END \
                 FROM vault_meta WHERE id = 1",
                [],
                |row| row.get(0),
            )
            .optional()?
            .flatten())
    }

    pub fn set_ui_state(&self, sealed: Option<&[u8]>) -> StoreResult<()> {
        self.execute_expecting_change(
            "UPDATE vault_meta SET encrypted_ui_state = ?1 WHERE id = 1",
            params![sealed],
            StoreError::VaultMetaMissing,
        )
    }

    fn set_wrap_column(
        &self,
        column: &'static str,
        wrap: Option<&[u8]>,
        updated_at: &str,
    ) -> StoreResult<()> {
        self.execute_expecting_change(
            &format!("UPDATE vault_meta SET {column} = ?1, updated_at = ?2 WHERE id = 1"),
            params![wrap, updated_at],
            StoreError::VaultMetaMissing,
        )
    }
}

pub(crate) fn read_vault_meta(conn: &Connection) -> StoreResult<Option<VaultMetaRecord>> {
    Ok(conn
        .query_row(
            "SELECT salt, argon2_memory_kib, argon2_iterations, argon2_parallelism,
                    wrapped_vault_key_pw, wrapped_vault_key_recovery, wrapped_vault_key_device,
                    created_at, updated_at
             FROM vault_meta WHERE id = 1",
            [],
            |row| {
                Ok(VaultMetaRecord {
                    salt: row.get(0)?,
                    argon2_memory_kib: row.get(1)?,
                    argon2_iterations: row.get(2)?,
                    argon2_parallelism: row.get(3)?,
                    wrapped_vault_key_pw: row.get(4)?,
                    wrapped_vault_key_recovery: row.get(5)?,
                    wrapped_vault_key_device: row.get(6)?,
                    created_at: row.get(7)?,
                    updated_at: row.get(8)?,
                })
            },
        )
        .optional()?)
}

#[cfg(test)]
mod tests {
    use crate::test_support::open_temp_store;
    use crate::Store;
    use tempfile::tempdir;

    #[test]
    fn vault_without_meta_is_not_initialized() {
        let dir = tempdir().unwrap();
        let store = Store::open(dir.path().join("vault.db")).unwrap();
        assert!(!store.vault_flags().unwrap().initialized);
        assert!(store.get_vault_meta().unwrap().is_none());
    }

    #[test]
    fn wrap_columns_round_trip() {
        let (_dir, store) = open_temp_store();

        let flags = store.vault_flags().unwrap();
        assert!(flags.initialized && !flags.has_recovery && !flags.has_device_key);

        store.set_recovery_wrap(Some(&[9; 48]), "t1").unwrap();
        store.set_device_wrap(Some(&[8; 48]), "t1").unwrap();
        let flags = store.vault_flags().unwrap();
        assert!(flags.has_recovery && flags.has_device_key);

        let meta = store.get_vault_meta().unwrap().unwrap();
        assert_eq!(meta.wrapped_vault_key_recovery, Some(vec![9; 48]));

        store.set_recovery_wrap(None, "t2").unwrap();
        assert!(!store.vault_flags().unwrap().has_recovery);
    }

    #[test]
    fn ui_state_round_trips_and_needs_meta() {
        let (_dir, store) = open_temp_store();
        assert_eq!(store.ui_state().unwrap(), None);
        store.set_ui_state(Some(&[3; 40])).unwrap();
        assert_eq!(store.ui_state().unwrap(), Some(vec![3; 40]));
        store.set_ui_state(None).unwrap();
        assert_eq!(store.ui_state().unwrap(), None);

        for stored in ["'text'", "42", "4.5"] {
            store
                .conn
                .execute_batch(&format!(
                    "UPDATE vault_meta SET encrypted_ui_state = {stored} WHERE id = 1;"
                ))
                .unwrap();
            assert_eq!(store.ui_state().unwrap(), None, "{stored}");
        }

        let dir = tempdir().unwrap();
        let empty = Store::open(dir.path().join("vault.db")).unwrap();
        assert_eq!(empty.ui_state().unwrap(), None);
        assert!(empty.set_ui_state(Some(&[1])).is_err());
    }
}
