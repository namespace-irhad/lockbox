use crate::payload::{decode_fields, encode_fields};
use crate::sealing::{
    decrypt_secret, decrypt_version, open_column, AadBinding, Column, PlainColumns, AAD_VERSION,
};
use crate::vault::now_iso;
use crate::{
    CoreError, CoreResult, Environment, Secret, SecretDraft, SecretSummary, SecretType,
    SecretVersion, VaultService, DEFAULT_FOLDER,
};
use lockbox_crypto::KEY_LEN;
use lockbox_store::{EncryptedSecretRecord, EncryptedVersionRecord};
use unicode_normalization::UnicodeNormalization;
use uuid::Uuid;
use zeroize::Zeroizing;

pub const VERSION_CAP: u32 = 10;

impl VaultService {
    pub fn list_secrets(&self) -> CoreResult<Vec<SecretSummary>> {
        self.summaries(self.store.list_secrets()?)
    }

    pub fn list_trashed(&self) -> CoreResult<Vec<SecretSummary>> {
        self.summaries(self.store.list_trashed()?)
    }

    pub fn list_archived(&self) -> CoreResult<Vec<SecretSummary>> {
        self.summaries(self.store.list_archived()?)
    }

    fn summaries(&self, records: Vec<EncryptedSecretRecord>) -> CoreResult<Vec<SecretSummary>> {
        let key = self.require_key()?;
        records
            .into_iter()
            .map(|record| {
                let binding = AadBinding::of_secret(&record)?;
                let title = open_column(key, &binding, &record.encrypted, Column::Title)?;
                let folder = open_column(key, &binding, &record.encrypted, Column::Folder)?;
                Ok(SecretSummary {
                    field_names: field_names(key, &binding, &record)?,
                    title: title.to_string(),
                    folder: folder.to_string(),
                    environment: Environment::try_from(record.environment)?,
                    secret_type: SecretType::try_from(record.secret_type)?,
                    id: record.id,
                    expires_at: record.expires_at,
                    created_at: record.created_at,
                    updated_at: record.updated_at,
                    deleted_at: record.deleted_at,
                    archived_at: record.archived_at,
                })
            })
            .collect()
    }

    pub fn search_secrets(&self, query: &str) -> CoreResult<Vec<String>> {
        let key = self.require_key()?;
        let query = nfkc_lowercase(query);
        let words: Vec<&str> = query.split_whitespace().collect();
        let mut ids = Vec::new();
        for record in self.store.list_all_secrets()? {
            let searchable = searchable_text(key, &record)?;
            if words.iter().all(|word| searchable.contains(word)) {
                ids.push(record.id);
            }
        }
        Ok(ids)
    }

    pub fn get_secret(&self, id: &str) -> CoreResult<Secret> {
        let key = self.require_key()?;
        decrypt_secret(key, self.require_secret(id)?)
    }

    fn require_secret(&self, id: &str) -> CoreResult<EncryptedSecretRecord> {
        self.store.get_secret(id)?.ok_or(CoreError::SecretNotFound)
    }

    pub fn save_secret(&self, draft: SecretDraft) -> CoreResult<Secret> {
        let fields = Zeroizing::new(draft.fields);
        let title = draft.title.trim();
        if title.is_empty() {
            return Err(CoreError::InvalidInput("secret title cannot be empty"));
        }
        let folder = match draft.folder.trim() {
            "" => DEFAULT_FOLDER,
            folder => folder,
        };
        let plain = PlainColumns {
            title: Zeroizing::new(title.to_string()),
            folder: Zeroizing::new(folder.to_string()),
            content: encode_fields(&fields),
            notes: Zeroizing::new(draft.notes),
            url: Zeroizing::new(draft.url),
        };
        let environment = draft.environment as u8;
        let secret_type = draft.secret_type as u8;
        match draft.id {
            Some(id) => self.update_secret(&id, &plain, environment, secret_type, draft.expires_at),
            None => self.create_secret(&plain, environment, secret_type, draft.expires_at),
        }
    }

    fn create_secret(
        &self,
        plain: &PlainColumns,
        environment: u8,
        secret_type: u8,
        expires_at: Option<String>,
    ) -> CoreResult<Secret> {
        let key = self.require_key()?;
        let id = Uuid::new_v4().to_string();
        let binding = AadBinding::for_secret(&id, environment, secret_type, expires_at.as_deref());
        let encrypted = plain.seal(key, &binding)?;
        let now = now_iso();
        let record = EncryptedSecretRecord {
            id,
            encrypted,
            environment,
            secret_type,
            expires_at,
            created_at: now.clone(),
            updated_at: now,
            deleted_at: None,
            archived_at: None,
            aad_version: AAD_VERSION,
        };
        self.store.insert_secret(&record)?;
        decrypt_secret(key, record)
    }

    fn update_secret(
        &self,
        id: &str,
        plain: &PlainColumns,
        environment: u8,
        secret_type: u8,
        expires_at: Option<String>,
    ) -> CoreResult<Secret> {
        let existing = self.require_secret(id)?;
        if existing.deleted_at.is_some() {
            return Err(CoreError::InvalidState("secret is in the trash"));
        }
        let key = self.require_key()?;
        let prior =
            PlainColumns::open(key, &AadBinding::of_secret(&existing)?, &existing.encrypted)?;
        let versioned_columns_changed = prior.title != plain.title
            || prior.content != plain.content
            || prior.notes != plain.notes
            || prior.url != plain.url
            || existing.environment != environment
            || existing.secret_type != secret_type;
        let version_to_archive = if versioned_columns_changed {
            Some(self.version_record(key, &existing, &prior)?)
        } else {
            None
        };
        let binding = AadBinding::for_secret(id, environment, secret_type, expires_at.as_deref());
        let encrypted = plain.seal(key, &binding)?;
        let record = EncryptedSecretRecord {
            encrypted,
            environment,
            secret_type,
            expires_at,
            updated_at: now_iso(),
            ..existing
        };
        self.store
            .update_secret(&record, version_to_archive.as_ref(), VERSION_CAP)?;
        decrypt_secret(key, record)
    }

    fn version_record(
        &self,
        key: &[u8; KEY_LEN],
        existing: &EncryptedSecretRecord,
        prior: &PlainColumns,
    ) -> CoreResult<EncryptedVersionRecord> {
        let version = self.store.next_version(&existing.id)?;
        let binding = AadBinding::for_version(
            &existing.id,
            version,
            existing.environment,
            existing.secret_type,
        );
        Ok(EncryptedVersionRecord {
            secret_id: existing.id.clone(),
            version,
            encrypted: prior.seal(key, &binding)?,
            environment: existing.environment,
            secret_type: existing.secret_type,
            saved_at: existing.updated_at.clone(),
            aad_version: AAD_VERSION,
        })
    }

    pub fn trash_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.trash_secret(id, &now_iso())?;
        Ok(())
    }

    pub fn restore_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.restore_secret(id)?;
        Ok(())
    }

    pub fn purge_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.purge_secret(id)?;
        Ok(())
    }

    pub fn empty_trash(&self) -> CoreResult<()> {
        self.require_key()?;
        self.store.empty_trash()?;
        Ok(())
    }

    pub fn archive_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.archive_secret(id, &now_iso())?;
        Ok(())
    }

    pub fn unarchive_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.unarchive_secret(id)?;
        Ok(())
    }

    pub fn list_versions(&self, id: &str) -> CoreResult<Vec<SecretVersion>> {
        let key = self.require_key()?;
        self.store
            .list_versions(id)?
            .into_iter()
            .map(|record| decrypt_version(key, record))
            .collect()
    }

    pub fn restore_version(&self, id: &str, version: u32) -> CoreResult<Secret> {
        let key = self.require_key()?;
        let current = self.require_secret(id)?;
        let record = self
            .store
            .get_version(id, version)?
            .ok_or(CoreError::SecretNotFound)?;
        let snapshot = decrypt_version(key, record)?;
        let current_folder = open_column(
            key,
            &AadBinding::of_secret(&current)?,
            &current.encrypted,
            Column::Folder,
        )?;
        self.save_secret(SecretDraft {
            id: Some(id.to_string()),
            title: snapshot.title,
            folder: current_folder.to_string(),
            environment: snapshot.environment,
            secret_type: snapshot.secret_type,
            fields: snapshot.fields,
            notes: snapshot.notes,
            url: snapshot.url,
            expires_at: current.expires_at,
        })
    }
}

fn field_names(
    key: &[u8; KEY_LEN],
    binding: &AadBinding<'_>,
    record: &EncryptedSecretRecord,
) -> CoreResult<Vec<String>> {
    let content = open_column(key, binding, &record.encrypted, Column::Content)?;
    let fields = Zeroizing::new(decode_fields(&content)?);
    Ok(fields.iter().map(|field| field.name.clone()).collect())
}

fn searchable_text(
    key: &[u8; KEY_LEN],
    record: &EncryptedSecretRecord,
) -> CoreResult<Zeroizing<String>> {
    let binding = AadBinding::of_secret(record)?;
    let title = open_column(key, &binding, &record.encrypted, Column::Title)?;
    let folder = open_column(key, &binding, &record.encrypted, Column::Folder)?;
    let notes = open_column(key, &binding, &record.encrypted, Column::Notes)?;
    let mut parts = vec![
        title.as_str(),
        folder.as_str(),
        notes.as_str(),
        SecretType::try_from(record.secret_type)?.search_name(),
        Environment::try_from(record.environment)?.search_name(),
    ];
    let field_names = field_names(key, &binding, record)?;
    parts.extend(field_names.iter().map(String::as_str));
    Ok(nfkc_lowercase(&Zeroizing::new(parts.join("\n"))))
}

fn nfkc_lowercase(text: &str) -> Zeroizing<String> {
    let mut folded = Zeroizing::new(String::with_capacity(text.len()));
    folded.extend(text.nfkc().flat_map(char::to_lowercase));
    folded
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_support::{sample_draft, unlocked_vault, NEXT_PASSWORD, TEST_PASSWORD};
    use crate::SecretField;

    #[test]
    fn summaries_carry_field_names_only() {
        let (_dir, vault) = unlocked_vault();
        vault.save_secret(sample_draft()).unwrap();
        let summary = &vault.list_secrets().unwrap()[0];
        assert_eq!(summary.field_names, vec!["key".to_string()]);
        assert!(!format!("{summary:?}").contains("sk_live_123"));
    }

    #[test]
    fn save_validates_title_and_defaults_the_folder() {
        let (_dir, vault) = unlocked_vault();
        assert!(matches!(
            vault
                .save_secret(SecretDraft {
                    title: "   ".into(),
                    ..sample_draft()
                })
                .unwrap_err(),
            CoreError::InvalidInput(_)
        ));

        let saved = vault
            .save_secret(SecretDraft {
                title: "  Stripe  ".into(),
                folder: "  ".into(),
                ..sample_draft()
            })
            .unwrap();
        assert_eq!(saved.title, "Stripe");
        assert_eq!(saved.folder, DEFAULT_FOLDER);
    }

    #[test]
    fn saving_an_unknown_id_reports_not_found() {
        let (_dir, vault) = unlocked_vault();
        assert!(matches!(
            vault
                .save_secret(SecretDraft {
                    id: Some("missing".into()),
                    ..sample_draft()
                })
                .unwrap_err(),
            CoreError::SecretNotFound
        ));
    }

    #[test]
    fn notes_url_and_expiry_survive_archiving_edits_and_password_change() {
        let (_dir, mut vault) = unlocked_vault();
        let saved = vault
            .save_secret(SecretDraft {
                notes: "rotate quarterly".into(),
                url: "https://dashboard.stripe.com".into(),
                expires_at: Some("2027-01-01T00:00:00+00:00".into()),
                ..sample_draft()
            })
            .unwrap();
        let loaded = vault.get_secret(&saved.id).unwrap();
        assert_eq!(loaded.notes, "rotate quarterly");
        assert_eq!(loaded.url, "https://dashboard.stripe.com");
        assert_eq!(
            loaded.expires_at.as_deref(),
            Some("2027-01-01T00:00:00+00:00")
        );

        vault.archive_secret(&saved.id).unwrap();
        assert!(vault.list_secrets().unwrap().is_empty());
        let archive = vault.list_archived().unwrap();
        assert_eq!(archive.len(), 1);
        assert!(archive[0].archived_at.is_some());
        assert!(vault.list_trashed().unwrap().is_empty());

        vault.unarchive_secret(&saved.id).unwrap();
        assert_eq!(vault.list_secrets().unwrap().len(), 1);

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                notes: "rotated".into(),
                url: "https://dashboard.stripe.com".into(),
                expires_at: Some("2027-01-01T00:00:00+00:00".into()),
                ..sample_draft()
            })
            .unwrap();
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions.len(), 1);
        assert_eq!(versions[0].notes, "rotate quarterly");

        vault.change_password(TEST_PASSWORD, NEXT_PASSWORD).unwrap();
        assert_eq!(vault.get_secret(&saved.id).unwrap().notes, "rotated");
        assert_eq!(
            vault.list_versions(&saved.id).unwrap()[0].notes,
            "rotate quarterly"
        );
    }

    #[test]
    fn search_matches_every_word_somewhere_but_never_in_values() {
        let (_dir, mut vault) = unlocked_vault();
        let noted = vault
            .save_secret(SecretDraft {
                title: "Alpha".into(),
                folder: "Backend".into(),
                environment: Environment::Staging,
                secret_type: SecretType::SecureItem,
                notes: "Rotate before the Audit".into(),
                ..sample_draft()
            })
            .unwrap();
        let named = vault
            .save_secret(SecretDraft {
                title: "Beta".into(),
                fields: vec![SecretField {
                    name: "Webhook Signing Secret".into(),
                    value: "whsec_zzz".into(),
                    hidden: true,
                }],
                ..sample_draft()
            })
            .unwrap();
        for query in [
            "audit",
            "AUDIT",
            "alph",
            "backend",
            "secure item",
            "staging",
            "alpha audit",
            "  stag   back key rotate ",
        ] {
            assert_eq!(
                vault.search_secrets(query).unwrap(),
                vec![noted.id.clone()],
                "{query}"
            );
        }
        for query in ["webhook", "WeBhOoK", "beta work prod api signing"] {
            assert_eq!(
                vault.search_secrets(query).unwrap(),
                vec![named.id.clone()],
                "{query}"
            );
        }
        for query in ["whsec_zzz", "sk_live_123", "alpha webhook", "beta staging"] {
            assert!(vault.search_secrets(query).unwrap().is_empty(), "{query}");
        }
        assert_eq!(vault.search_secrets("key").unwrap().len(), 2);
        assert_eq!(vault.search_secrets("   ").unwrap().len(), 2);

        vault.archive_secret(&named.id).unwrap();
        vault.trash_secret(&noted.id).unwrap();
        assert_eq!(vault.search_secrets("audit").unwrap(), vec![noted.id]);
        assert_eq!(vault.search_secrets("webhook").unwrap(), vec![named.id]);

        vault.lock();
        assert!(matches!(
            vault.search_secrets("audit").unwrap_err(),
            CoreError::Locked
        ));
    }

    #[test]
    fn search_normalizes_unicode() {
        let (_dir, vault) = unlocked_vault();
        let noted = vault
            .save_secret(SecretDraft {
                notes: "Rotate the cafe\u{301} Wi-Fi".into(),
                ..sample_draft()
            })
            .unwrap();
        let named = vault
            .save_secret(SecretDraft {
                fields: vec![SecretField {
                    name: "\u{FF37}\u{FF45}\u{FF42}hook".into(),
                    value: "x".into(),
                    hidden: true,
                }],
                ..sample_draft()
            })
            .unwrap();

        assert_eq!(vault.search_secrets("CAF\u{C9}").unwrap(), vec![noted.id]);
        assert_eq!(vault.search_secrets("webhook").unwrap(), vec![named.id]);
    }

    #[test]
    fn trash_lifecycle_and_scope() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();

        vault.trash_secret(&saved.id).unwrap();
        assert!(vault.list_secrets().unwrap().is_empty());
        let trash = vault.list_trashed().unwrap();
        assert_eq!(trash.len(), 1);
        assert!(trash[0].deleted_at.is_some());

        assert!(vault.get_secret(&saved.id).unwrap().deleted_at.is_some());
        assert!(matches!(
            vault
                .save_secret(SecretDraft {
                    id: Some(saved.id.clone()),
                    ..sample_draft()
                })
                .unwrap_err(),
            CoreError::InvalidState(_)
        ));

        vault.restore_secret(&saved.id).unwrap();
        assert_eq!(vault.list_secrets().unwrap().len(), 1);
        assert!(vault.list_trashed().unwrap().is_empty());

        vault.trash_secret(&saved.id).unwrap();
        vault.purge_secret(&saved.id).unwrap();
        assert!(vault.list_trashed().unwrap().is_empty());
        assert!(matches!(
            vault.get_secret(&saved.id).unwrap_err(),
            CoreError::SecretNotFound
        ));
    }

    #[test]
    fn empty_trash_removes_all_trashed() {
        let (_dir, vault) = unlocked_vault();
        let trashed = vault.save_secret(sample_draft()).unwrap();
        let kept = vault
            .save_secret(SecretDraft {
                title: "Other".into(),
                ..sample_draft()
            })
            .unwrap();
        vault.trash_secret(&trashed.id).unwrap();
        vault.empty_trash().unwrap();
        assert!(vault.list_trashed().unwrap().is_empty());
        assert!(matches!(
            vault.get_secret(&trashed.id).unwrap_err(),
            CoreError::SecretNotFound
        ));
        assert_eq!(vault.list_secrets().unwrap()[0].id, kept.id);
    }

    #[test]
    fn versions_capture_restore_and_skip_folder_moves() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        assert!(vault.list_versions(&saved.id).unwrap().is_empty());

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                folder: "Elsewhere".into(),
                ..sample_draft()
            })
            .unwrap();
        assert!(vault.list_versions(&saved.id).unwrap().is_empty());

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                title: "Stripe Live".into(),
                folder: "Elsewhere".into(),
                ..sample_draft()
            })
            .unwrap();
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions.len(), 1);
        assert_eq!(versions[0].title, "Stripe");
        assert_eq!(versions[0].fields[0].value, "sk_live_123");

        let restored = vault
            .restore_version(&saved.id, versions[0].version)
            .unwrap();
        assert_eq!(restored.title, "Stripe");
        assert_eq!(restored.folder, "Elsewhere");
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions.len(), 2);
        assert_eq!(versions[0].title, "Stripe Live");

        assert!(matches!(
            vault.restore_version(&saved.id, 99).unwrap_err(),
            CoreError::SecretNotFound
        ));
        assert!(matches!(
            vault.restore_version("missing", 1).unwrap_err(),
            CoreError::SecretNotFound
        ));
        vault.trash_secret(&saved.id).unwrap();
        assert!(matches!(
            vault.restore_version(&saved.id, 1).unwrap_err(),
            CoreError::InvalidState(_)
        ));
    }

    #[test]
    fn restoring_a_version_keeps_the_current_expiry() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                title: "Stripe Live".into(),
                expires_at: Some("2027-01-01T00:00:00+00:00".into()),
                ..sample_draft()
            })
            .unwrap();

        let restored = vault.restore_version(&saved.id, 1).unwrap();
        assert_eq!(restored.title, "Stripe");
        assert_eq!(
            restored.expires_at.as_deref(),
            Some("2027-01-01T00:00:00+00:00")
        );
    }

    #[test]
    fn state_transitions_report_invalid_state() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        vault.trash_secret(&saved.id).unwrap();
        assert!(matches!(
            vault.trash_secret(&saved.id).unwrap_err(),
            CoreError::InvalidState(_)
        ));
        assert!(matches!(
            vault.archive_secret(&saved.id).unwrap_err(),
            CoreError::InvalidState(_)
        ));
        assert!(matches!(
            vault.archive_secret("missing").unwrap_err(),
            CoreError::SecretNotFound
        ));
    }
}
