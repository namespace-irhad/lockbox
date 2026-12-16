use crate::payload::decode_fields;
use crate::{CoreError, CoreResult, Environment, Secret, SecretType, SecretVersion, DEFAULT_SPACE};
use lockbox_crypto::{decrypt, encrypt, CryptoError, KEY_LEN};
use lockbox_store::{EncryptedColumns, EncryptedSecretRecord, EncryptedVersionRecord};
use zeroize::Zeroizing;

pub(crate) const AAD_VERSION: u8 = 3;
const LEGACY_AAD_VERSION: u8 = 2;

const ON_DISK_FOLDER_AAD_LABEL: &str = "project";
const LEGACY_AAD_LAYOUT_TAG: &str = "v1";
const AAD_LAYOUT_TAG: &str = "v3";

#[derive(Clone, Copy)]
pub(crate) enum Column {
    Title,
    Folder,
    Content,
    Notes,
    Url,
    Space,
}

impl Column {
    fn aad_name(self) -> &'static str {
        match self {
            Self::Title => "title",
            Self::Folder => ON_DISK_FOLDER_AAD_LABEL,
            Self::Content => "content",
            Self::Notes => "notes",
            Self::Url => "url",
            Self::Space => "space",
        }
    }

    fn ciphertext(self, columns: &EncryptedColumns) -> Option<&[u8]> {
        match self {
            Self::Title => Some(&columns.title),
            Self::Folder => Some(&columns.folder),
            Self::Content => Some(&columns.content),
            Self::Notes => columns.notes.as_deref(),
            Self::Url => columns.url.as_deref(),
            Self::Space => columns.space.as_deref(),
        }
    }
}

#[derive(Clone, Copy)]
enum Row<'a> {
    Secret(&'a str),
    Version(&'a str, u32),
}

#[derive(Clone, Copy)]
pub(crate) struct RowMeta<'a> {
    row: Row<'a>,
    environment: u8,
    secret_type: u8,
    expires_at: Option<&'a str>,
}

#[derive(Clone, Copy)]
struct Presence {
    notes: bool,
    url: bool,
    space: bool,
}

impl Presence {
    fn of(columns: &EncryptedColumns) -> Self {
        Self {
            notes: columns.notes.is_some(),
            url: columns.url.is_some(),
            space: columns.space.is_some(),
        }
    }

    fn marker(self) -> String {
        [self.notes, self.url, self.space]
            .map(|present| if present { '1' } else { '0' })
            .iter()
            .collect()
    }
}

#[derive(Clone, Copy)]
enum Layout {
    Legacy,
    Current(Presence),
}

#[derive(Clone, Copy)]
pub(crate) struct AadBinding<'a> {
    meta: RowMeta<'a>,
    layout: Layout,
}

impl<'a> RowMeta<'a> {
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
}

impl<'a> AadBinding<'a> {
    pub(crate) fn of_secret(record: &'a EncryptedSecretRecord) -> CoreResult<Self> {
        let meta = RowMeta::for_secret(
            require_record_id(&record.id)?,
            record.environment,
            record.secret_type,
            record.expires_at.as_deref(),
        );
        Self::stored(meta, record.aad_version, &record.encrypted)
    }

    pub(crate) fn of_version(record: &'a EncryptedVersionRecord) -> CoreResult<Self> {
        let meta = RowMeta::for_version(
            require_record_id(&record.secret_id)?,
            record.version,
            record.environment,
            record.secret_type,
        );
        Self::stored(meta, record.aad_version, &record.encrypted)
    }

    fn stored(meta: RowMeta<'a>, aad_version: u8, columns: &EncryptedColumns) -> CoreResult<Self> {
        let layout = match aad_version {
            AAD_VERSION => Layout::Current(Presence::of(columns)),
            LEGACY_AAD_VERSION => Layout::Legacy,
            _ => return Err(CoreError::TamperDetected),
        };
        Ok(Self { meta, layout })
    }

    fn aad(&self, column: Column) -> String {
        let meta = &self.meta;
        let row = match meta.row {
            Row::Secret(id) => format!("secret:{id}"),
            Row::Version(id, version) => format!("secret:{id}:version:{version}"),
        };
        let expiry = match meta.expires_at {
            Some(expires_at) => format!("1{expires_at}"),
            None => "0".to_string(),
        };
        let name = column.aad_name();
        let (environment, secret_type) = (meta.environment, meta.secret_type);
        match self.layout {
            Layout::Legacy => format!(
                "{row}:{name}:{LEGACY_AAD_LAYOUT_TAG}:meta:{environment}:{secret_type}:{expiry}"
            ),
            Layout::Current(presence) => format!(
                "{row}:{name}:{AAD_LAYOUT_TAG}:meta:{environment}:{secret_type}:{expiry}:present:{}",
                presence.marker()
            ),
        }
    }
}

fn require_record_id(id: &str) -> CoreResult<&str> {
    if id.len() != uuid::fmt::Hyphenated::LENGTH || uuid::Uuid::try_parse(id).is_err() {
        return Err(CoreError::TamperDetected);
    }
    Ok(id)
}

pub(crate) struct PlainColumns {
    pub(crate) title: Zeroizing<String>,
    pub(crate) space: Zeroizing<String>,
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
            space: open_space(key, binding, columns)?,
            folder: open_column(key, binding, columns, Column::Folder)?,
            content: open_column(key, binding, columns, Column::Content)?,
            notes: open_column(key, binding, columns, Column::Notes)?,
            url: open_column(key, binding, columns, Column::Url)?,
        })
    }

    pub(crate) fn seal(
        &self,
        key: &[u8; KEY_LEN],
        meta: &RowMeta<'_>,
    ) -> CoreResult<EncryptedColumns> {
        let binding = &AadBinding {
            meta: *meta,
            layout: Layout::Current(Presence {
                notes: !self.notes.is_empty(),
                url: !self.url.is_empty(),
                space: true,
            }),
        };
        Ok(EncryptedColumns {
            title: seal_column(key, binding, Column::Title, &self.title)?,
            folder: seal_column(key, binding, Column::Folder, &self.folder)?,
            content: seal_column(key, binding, Column::Content, &self.content)?,
            notes: seal_unless_empty(key, binding, Column::Notes, &self.notes)?,
            url: seal_unless_empty(key, binding, Column::Url, &self.url)?,
            space: Some(seal_column(key, binding, Column::Space, &self.space)?),
        })
    }
}

pub(crate) fn open_space(
    key: &[u8; KEY_LEN],
    binding: &AadBinding<'_>,
    columns: &EncryptedColumns,
) -> CoreResult<Zeroizing<String>> {
    match (&columns.space, binding.layout) {
        (Some(_), _) => open_column(key, binding, columns, Column::Space),
        (None, Layout::Legacy) => Ok(Zeroizing::new(DEFAULT_SPACE.to_string())),
        (None, Layout::Current(_)) => Err(CoreError::TamperDetected),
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
        PlainColumns::open(old_key, &binding, &record.encrypted)?.seal(new_key, &binding.meta)?;
    Ok(EncryptedSecretRecord {
        encrypted,
        aad_version: AAD_VERSION,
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
        PlainColumns::open(old_key, &binding, &record.encrypted)?.seal(new_key, &binding.meta)?;
    Ok(EncryptedVersionRecord {
        encrypted,
        aad_version: AAD_VERSION,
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
        space: plain.space.to_string(),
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
        space: plain.space.to_string(),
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

    fn legacy(meta: RowMeta<'_>) -> AadBinding<'_> {
        AadBinding {
            meta,
            layout: Layout::Legacy,
        }
    }

    fn current(meta: RowMeta<'_>, notes: bool, url: bool, space: bool) -> AadBinding<'_> {
        AadBinding {
            meta,
            layout: Layout::Current(Presence { notes, url, space }),
        }
    }

    #[test]
    fn legacy_aad_layout_matches_existing_vaults() {
        let secret = legacy(RowMeta::for_secret(
            "id-1",
            2,
            0,
            Some("2027-01-01T00:00:00+00:00"),
        ));
        assert_eq!(
            secret.aad(Column::Title),
            "secret:id-1:title:v1:meta:2:0:12027-01-01T00:00:00+00:00"
        );
        assert_eq!(
            secret.aad(Column::Folder),
            "secret:id-1:project:v1:meta:2:0:12027-01-01T00:00:00+00:00"
        );

        let without_expiry = legacy(RowMeta::for_secret("id-1", 0, 4, None));
        assert_eq!(
            without_expiry.aad(Column::Content),
            "secret:id-1:content:v1:meta:0:4:0"
        );
        assert_eq!(
            without_expiry.aad(Column::Notes),
            "secret:id-1:notes:v1:meta:0:4:0"
        );

        let version = legacy(RowMeta::for_version("id-1", 7, 1, 3));
        assert_eq!(
            version.aad(Column::Url),
            "secret:id-1:version:7:url:v1:meta:1:3:0"
        );
        assert_eq!(
            version.aad(Column::Space),
            "secret:id-1:version:7:space:v1:meta:1:3:0"
        );
    }

    #[test]
    fn current_aad_layout_binds_which_optional_columns_are_present() {
        let secret = current(
            RowMeta::for_secret("id-1", 2, 0, Some("2027-01-01T00:00:00+00:00")),
            true,
            false,
            true,
        );
        assert_eq!(
            secret.aad(Column::Folder),
            "secret:id-1:project:v3:meta:2:0:12027-01-01T00:00:00+00:00:present:101"
        );
        let version = current(RowMeta::for_version("id-1", 7, 1, 3), false, true, true);
        assert_eq!(
            version.aad(Column::Title),
            "secret:id-1:version:7:title:v3:meta:1:3:0:present:011"
        );
    }

    #[test]
    fn removing_an_optional_column_from_a_current_row_is_detected() {
        let removals: [fn(&mut EncryptedColumns); 3] =
            [|c| c.notes = None, |c| c.url = None, |c| c.space = None];
        for remove in removals {
            let (_dir, vault) = unlocked_vault();
            let saved = vault
                .save_secret(SecretDraft {
                    notes: "rotate quarterly".into(),
                    url: "https://dashboard.stripe.com".into(),
                    ..sample_draft()
                })
                .unwrap();
            let mut record = raw_secret(&vault, &saved.id);
            remove(&mut record.encrypted);
            overwrite_raw(&vault, &record);
            assert_tampered(&vault, &saved.id);
        }
    }

    #[test]
    fn adding_an_optional_column_to_a_current_row_is_detected() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let mut record = raw_secret(&vault, &saved.id);
        record.encrypted.notes = Some(record.encrypted.title.clone());
        overwrite_raw(&vault, &record);
        assert_tampered(&vault, &saved.id);
    }

    #[test]
    fn a_row_whose_id_is_not_a_uuid_is_rejected() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        rename(&vault, &saved.id, "Renamed");
        let version = vault.store.get_version(&saved.id, 1).unwrap().unwrap();
        let mut forged = raw_secret(&vault, &saved.id);
        forged.id = format!("{}:version:1", saved.id);
        forged.encrypted = version.encrypted;
        forged.expires_at = None;
        vault.store.insert_secret(&forged).unwrap();
        assert!(matches!(
            vault.get_secret(&forged.id).unwrap_err(),
            CoreError::TamperDetected
        ));
        assert!(matches!(
            vault.list_secrets().unwrap_err(),
            CoreError::TamperDetected
        ));
    }

    #[test]
    fn metadata_tampering_is_detected() {
        let tamperings: [fn(&mut EncryptedSecretRecord); 7] = [
            |r| r.environment = Environment::Development as u8,
            |r| r.secret_type = SecretType::Token as u8,
            |r| r.expires_at = Some("2099-01-01T00:00:00+00:00".into()),
            |r| r.expires_at = None,
            |r| r.aad_version = 1,
            |r| r.aad_version = LEGACY_AAD_VERSION,
            |r| r.aad_version = AAD_VERSION + 1,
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
    fn secrets_without_an_environment_round_trip_and_stay_bound() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault
            .save_secret(SecretDraft {
                environment: Environment::None,
                ..sample_draft()
            })
            .unwrap();
        assert_eq!(saved.environment, Environment::None);
        assert_eq!(
            vault.get_secret(&saved.id).unwrap().environment,
            Environment::None
        );
        assert_eq!(
            vault.list_secrets().unwrap()[0].environment,
            Environment::None
        );
        assert_eq!(
            vault.search_secrets("none").unwrap(),
            vec![saved.id.clone()]
        );
        assert!(vault.search_secrets("production").unwrap().is_empty());

        let mut record = raw_secret(&vault, &saved.id);
        record.environment = Environment::Development as u8;
        overwrite_raw(&vault, &record);
        assert_tampered(&vault, &saved.id);
    }

    #[test]
    fn moving_a_secret_out_of_its_environment_is_tampering() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let mut record = raw_secret(&vault, &saved.id);
        record.environment = Environment::None as u8;
        overwrite_raw(&vault, &record);
        assert_tampered(&vault, &saved.id);
    }

    #[test]
    fn version_metadata_tampering_is_detected() {
        let tamperings: [fn(&mut EncryptedVersionRecord); 4] = [
            |v| v.environment = Environment::Development as u8,
            |v| v.aad_version = 1,
            |v| v.aad_version = LEGACY_AAD_VERSION,
            |v| v.encrypted.space = None,
        ];
        for tamper in tamperings {
            let (_dir, vault) = unlocked_vault();
            let saved = vault.save_secret(sample_draft()).unwrap();
            rename(&vault, &saved.id, "Renamed");
            let secret = raw_secret(&vault, &saved.id);
            let mut version = vault.store.get_version(&saved.id, 1).unwrap().unwrap();
            tamper(&mut version);
            vault.trash_secret(&saved.id).unwrap();
            vault.purge_secret(&saved.id).unwrap();
            vault.store.insert_secret(&secret).unwrap();
            vault
                .store
                .update_secret(&secret, Some(&version), VERSION_CAP, &secret.updated_at)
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
        let swaps: [fn(&mut EncryptedColumns); 3] = [
            |c| std::mem::swap(&mut c.title, &mut c.folder),
            |c| std::mem::swap(c.space.as_mut().unwrap(), &mut c.folder),
            |c| c.space = Some(c.title.clone()),
        ];
        for swap in swaps {
            let (_dir, vault) = unlocked_vault();
            let saved = vault.save_secret(sample_draft()).unwrap();
            let mut record = raw_secret(&vault, &saved.id);
            swap(&mut record.encrypted);
            overwrite_raw(&vault, &record);
            assert_tampered(&vault, &saved.id);
        }
    }

    #[test]
    fn space_moved_between_secrets_is_detected() {
        let (_dir, vault) = unlocked_vault();
        let first = vault.save_secret(sample_draft()).unwrap();
        let second = vault.save_secret(sample_draft()).unwrap();
        let mut record = raw_secret(&vault, &first.id);
        record.encrypted.space = raw_secret(&vault, &second.id).encrypted.space;
        overwrite_raw(&vault, &record);
        assert_tampered(&vault, &first.id);
        vault.get_secret(&second.id).unwrap();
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
