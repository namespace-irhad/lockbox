use crate::payload::decode_fields;
use crate::{CoreError, CoreResult, Environment, Secret, SecretType, SecretVersion};
use lockbox_crypto::{decrypt, encrypt, CryptoError, KEY_LEN};
use lockbox_store::{EncryptedColumns, EncryptedSecretRecord, EncryptedVersionRecord};
use zeroize::Zeroizing;

pub(crate) const AAD_VERSION: u8 = 2;

const ON_DISK_FOLDER_AAD_LABEL: &str = "project";
const ON_DISK_AAD_LAYOUT_TAG: &str = "v1";

#[derive(Clone, Copy)]
pub(crate) enum Column {
    Title,
    Folder,
    Content,
    Notes,
    Url,
}

impl Column {
    fn aad_name(self) -> &'static str {
        match self {
            Self::Title => "title",
            Self::Folder => ON_DISK_FOLDER_AAD_LABEL,
            Self::Content => "content",
            Self::Notes => "notes",
            Self::Url => "url",
        }
    }

    fn ciphertext(self, columns: &EncryptedColumns) -> Option<&[u8]> {
        match self {
            Self::Title => Some(&columns.title),
            Self::Folder => Some(&columns.folder),
            Self::Content => Some(&columns.content),
            Self::Notes => columns.notes.as_deref(),
            Self::Url => columns.url.as_deref(),
        }
    }
}

#[derive(Clone, Copy)]
enum Row<'a> {
    Secret(&'a str),
    Version(&'a str, u32),
}

#[derive(Clone, Copy)]
pub(crate) struct AadBinding<'a> {
    row: Row<'a>,
    environment: u8,
    secret_type: u8,
    expires_at: Option<&'a str>,
}

impl<'a> AadBinding<'a> {
    pub(crate) fn for_secret(
        id: &'a str,
        environment: u8,
        secret_type: u8,
        expires_at: Option<&'a str>,
    ) -> Self {
        Self {
            row: Row::Secret(id),
            environment,
            secret_type,
            expires_at,
        }
    }

    pub(crate) fn for_version(
        secret_id: &'a str,
        version: u32,
        environment: u8,
        secret_type: u8,
    ) -> Self {
        Self {
            row: Row::Version(secret_id, version),
            environment,
            secret_type,
            expires_at: None,
        }
    }

    pub(crate) fn of_secret(record: &'a EncryptedSecretRecord) -> CoreResult<Self> {
        require_current_aad_version(record.aad_version)?;
        Ok(Self::for_secret(
            &record.id,
            record.environment,
            record.secret_type,
            record.expires_at.as_deref(),
        ))
    }

    pub(crate) fn of_version(record: &'a EncryptedVersionRecord) -> CoreResult<Self> {
        require_current_aad_version(record.aad_version)?;
        Ok(Self::for_version(
            &record.secret_id,
            record.version,
            record.environment,
            record.secret_type,
        ))
    }

    fn aad(&self, column: Column) -> String {
        let row = match self.row {
            Row::Secret(id) => format!("secret:{id}"),
            Row::Version(id, version) => format!("secret:{id}:version:{version}"),
        };
        let expiry = match self.expires_at {
            Some(expires_at) => format!("1{expires_at}"),
            None => "0".to_string(),
        };
        format!(
            "{row}:{}:{ON_DISK_AAD_LAYOUT_TAG}:meta:{}:{}:{expiry}",
            column.aad_name(),
            self.environment,
            self.secret_type
        )
    }
}

fn require_current_aad_version(aad_version: u8) -> CoreResult<()> {
    if aad_version != AAD_VERSION {
        return Err(CoreError::TamperDetected);
    }
    Ok(())
}

pub(crate) struct PlainColumns {
    pub(crate) title: Zeroizing<String>,
    pub(crate) folder: Zeroizing<String>,
    pub(crate) content: Zeroizing<String>,
    pub(crate) notes: Zeroizing<String>,
    pub(crate) url: Zeroizing<String>,
}

impl PlainColumns {
    pub(crate) fn open(
        key: &[u8; KEY_LEN],
        binding: &AadBinding<'_>,
        columns: &EncryptedColumns,
    ) -> CoreResult<Self> {
        Ok(Self {
            title: open_column(key, binding, columns, Column::Title)?,
            folder: open_column(key, binding, columns, Column::Folder)?,
            content: open_column(key, binding, columns, Column::Content)?,
            notes: open_column(key, binding, columns, Column::Notes)?,
            url: open_column(key, binding, columns, Column::Url)?,
        })
    }

    pub(crate) fn seal(
        &self,
        key: &[u8; KEY_LEN],
        binding: &AadBinding<'_>,
    ) -> CoreResult<EncryptedColumns> {
        Ok(EncryptedColumns {
            title: seal_column(key, binding, Column::Title, &self.title)?,
            folder: seal_column(key, binding, Column::Folder, &self.folder)?,
            content: seal_column(key, binding, Column::Content, &self.content)?,
            notes: seal_unless_empty(key, binding, Column::Notes, &self.notes)?,
            url: seal_unless_empty(key, binding, Column::Url, &self.url)?,
        })
    }
}

pub(crate) fn open_column(
    key: &[u8; KEY_LEN],
    binding: &AadBinding<'_>,
    columns: &EncryptedColumns,
    column: Column,
) -> CoreResult<Zeroizing<String>> {
    let Some(ciphertext) = column.ciphertext(columns) else {
        return Ok(Zeroizing::new(String::new()));
    };
    let bytes = Zeroizing::new(
        decrypt(key, ciphertext, binding.aad(column).as_bytes())
            .map_err(|err| map_decrypt_failure(err, CoreError::TamperDetected))?,
    );
    let text = std::str::from_utf8(&bytes).map_err(|_| CoreError::TamperDetected)?;
    Ok(Zeroizing::new(text.to_string()))
}

fn seal_column(
    key: &[u8; KEY_LEN],
    binding: &AadBinding<'_>,
    column: Column,
    plaintext: &str,
) -> CoreResult<Vec<u8>> {
    Ok(encrypt(
        key,
        plaintext.as_bytes(),
        binding.aad(column).as_bytes(),
    )?)
}

fn seal_unless_empty(
    key: &[u8; KEY_LEN],
    binding: &AadBinding<'_>,
    column: Column,
    plaintext: &str,
) -> CoreResult<Option<Vec<u8>>> {
    if plaintext.is_empty() {
        return Ok(None);
    }
    seal_column(key, binding, column, plaintext).map(Some)
}

pub(crate) fn reseal_secret(
    old_key: &[u8; KEY_LEN],
    new_key: &[u8; KEY_LEN],
    record: EncryptedSecretRecord,
) -> CoreResult<EncryptedSecretRecord> {
    let binding = AadBinding::of_secret(&record)?;
    let encrypted =
        PlainColumns::open(old_key, &binding, &record.encrypted)?.seal(new_key, &binding)?;
    Ok(EncryptedSecretRecord {
        encrypted,
        ..record
    })
}

pub(crate) fn reseal_version(
    old_key: &[u8; KEY_LEN],
    new_key: &[u8; KEY_LEN],
    record: EncryptedVersionRecord,
) -> CoreResult<EncryptedVersionRecord> {
    let binding = AadBinding::of_version(&record)?;
    let encrypted =
        PlainColumns::open(old_key, &binding, &record.encrypted)?.seal(new_key, &binding)?;
    Ok(EncryptedVersionRecord {
        encrypted,
        ..record
    })
}

pub(crate) fn decrypt_secret(
    key: &[u8; KEY_LEN],
    record: EncryptedSecretRecord,
) -> CoreResult<Secret> {
    let plain = PlainColumns::open(key, &AadBinding::of_secret(&record)?, &record.encrypted)?;
    Ok(Secret {
        title: plain.title.to_string(),
        folder: plain.folder.to_string(),
        environment: Environment::try_from(record.environment)?,
        secret_type: SecretType::try_from(record.secret_type)?,
        fields: decode_fields(&plain.content)?,
        notes: plain.notes.to_string(),
        url: plain.url.to_string(),
        id: record.id,
        expires_at: record.expires_at,
        created_at: record.created_at,
        updated_at: record.updated_at,
        deleted_at: record.deleted_at,
        archived_at: record.archived_at,
    })
}

pub(crate) fn decrypt_version(
    key: &[u8; KEY_LEN],
    record: EncryptedVersionRecord,
) -> CoreResult<SecretVersion> {
    let plain = PlainColumns::open(key, &AadBinding::of_version(&record)?, &record.encrypted)?;
    Ok(SecretVersion {
        version: record.version,
        title: plain.title.to_string(),
        folder: plain.folder.to_string(),
        environment: Environment::try_from(record.environment)?,
        secret_type: SecretType::try_from(record.secret_type)?,
        fields: decode_fields(&plain.content)?,
        notes: plain.notes.to_string(),
        url: plain.url.to_string(),
        saved_at: record.saved_at,
    })
}

pub(crate) fn map_decrypt_failure(err: CryptoError, auth_failure: CoreError) -> CoreError {
    if matches!(
        err,
        CryptoError::DecryptionFailed | CryptoError::InvalidCiphertextFormat
    ) {
        auth_failure
    } else {
        CoreError::Crypto(err)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_support::{overwrite_raw, raw_secret, rename, sample_draft, unlocked_vault};
    use crate::{SecretDraft, VaultService, VERSION_CAP};

    fn assert_tampered(vault: &VaultService, id: &str) {
        assert!(matches!(
            vault.get_secret(id).unwrap_err(),
            CoreError::TamperDetected
        ));
        assert!(matches!(
            vault.list_secrets().unwrap_err(),
            CoreError::TamperDetected
        ));
    }

    #[test]
    fn aad_layout_matches_existing_vaults() {
        let secret = AadBinding::for_secret("id-1", 2, 0, Some("2027-01-01T00:00:00+00:00"));
        assert_eq!(
            secret.aad(Column::Title),
            "secret:id-1:title:v1:meta:2:0:12027-01-01T00:00:00+00:00"
        );
        assert_eq!(
            secret.aad(Column::Folder),
            "secret:id-1:project:v1:meta:2:0:12027-01-01T00:00:00+00:00"
        );

        let without_expiry = AadBinding::for_secret("id-1", 0, 4, None);
        assert_eq!(
            without_expiry.aad(Column::Content),
            "secret:id-1:content:v1:meta:0:4:0"
        );
        assert_eq!(
            without_expiry.aad(Column::Notes),
            "secret:id-1:notes:v1:meta:0:4:0"
        );

        let version = AadBinding::for_version("id-1", 7, 1, 3);
        assert_eq!(
            version.aad(Column::Url),
            "secret:id-1:version:7:url:v1:meta:1:3:0"
        );
    }

    #[test]
    fn metadata_tampering_is_detected() {
        let tamperings: [fn(&mut EncryptedSecretRecord); 5] = [
            |r| r.environment = Environment::Development as u8,
            |r| r.secret_type = SecretType::Token as u8,
            |r| r.expires_at = Some("2099-01-01T00:00:00+00:00".into()),
            |r| r.expires_at = None,
            |r| r.aad_version = 1,
        ];
        for tamper in tamperings {
            let (_dir, vault) = unlocked_vault();
            let saved = vault
                .save_secret(SecretDraft {
                    expires_at: Some("2027-01-01T00:00:00+00:00".into()),
                    ..sample_draft()
                })
                .unwrap();
            let mut record = raw_secret(&vault, &saved.id);
            tamper(&mut record);
            overwrite_raw(&vault, &record);
            assert_tampered(&vault, &saved.id);
        }
    }

    #[test]
    fn version_metadata_tampering_is_detected() {
        let tamperings: [fn(&mut EncryptedVersionRecord); 2] = [
            |v| v.environment = Environment::Development as u8,
            |v| v.aad_version = 1,
        ];
        for tamper in tamperings {
            let (_dir, vault) = unlocked_vault();
            let saved = vault.save_secret(sample_draft()).unwrap();
            rename(&vault, &saved.id, "Renamed");
            let secret = raw_secret(&vault, &saved.id);
            let mut version = vault.store.get_version(&saved.id, 1).unwrap().unwrap();
            tamper(&mut version);
            vault.store.purge_secret(&saved.id).unwrap();
            vault.store.insert_secret(&secret).unwrap();
            vault
                .store
                .update_secret(&secret, Some(&version), VERSION_CAP)
                .unwrap();
            assert!(matches!(
                vault.list_versions(&saved.id).unwrap_err(),
                CoreError::TamperDetected
            ));
        }
    }

    #[test]
    fn ciphertext_corruption_is_detected() {
        let corruptions: [fn(&mut Vec<u8>); 4] = [
            |c| {
                let last = c.len() - 1;
                c[last] ^= 0x01;
            },
            |c| c[0] ^= 0x80,
            |c| c.truncate(lockbox_crypto::NONCE_LEN),
            |c| c.clear(),
        ];
        for corrupt in corruptions {
            let (_dir, vault) = unlocked_vault();
            let saved = vault.save_secret(sample_draft()).unwrap();
            let mut record = raw_secret(&vault, &saved.id);
            corrupt(&mut record.encrypted.content);
            overwrite_raw(&vault, &record);
            assert!(matches!(
                vault.get_secret(&saved.id).unwrap_err(),
                CoreError::TamperDetected
            ));

            let mut record = raw_secret(&vault, &saved.id);
            corrupt(&mut record.encrypted.title);
            overwrite_raw(&vault, &record);
            assert_tampered(&vault, &saved.id);
        }
    }

    #[test]
    fn ciphertext_moved_between_columns_is_detected() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let mut record = raw_secret(&vault, &saved.id);
        std::mem::swap(&mut record.encrypted.title, &mut record.encrypted.folder);
        overwrite_raw(&vault, &record);
        assert_tampered(&vault, &saved.id);
    }

    #[test]
    fn ciphertext_moved_between_secrets_is_detected() {
        let (_dir, vault) = unlocked_vault();
        let first = vault.save_secret(sample_draft()).unwrap();
        let second = vault.save_secret(sample_draft()).unwrap();
        let mut record = raw_secret(&vault, &first.id);
        record.encrypted = raw_secret(&vault, &second.id).encrypted;
        overwrite_raw(&vault, &record);
        assert_tampered(&vault, &first.id);
        vault.get_secret(&second.id).unwrap();
    }

    #[test]
    fn ciphertext_moved_from_history_into_the_secret_is_detected() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        rename(&vault, &saved.id, "Renamed");
        let mut record = raw_secret(&vault, &saved.id);
        record.encrypted = vault
            .store
            .get_version(&saved.id, 1)
            .unwrap()
            .unwrap()
            .encrypted;
        overwrite_raw(&vault, &record);
        assert_tampered(&vault, &saved.id);
    }
}
