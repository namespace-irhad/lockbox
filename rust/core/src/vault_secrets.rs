use crate::payload::{decode_fields, encode_fields};
use crate::sealing::{
    decrypt_secret, decrypt_version, open_column, open_space, AadBinding, Column, PlainColumns,
    RowMeta, AAD_VERSION,
};
use crate::vault::now_iso;
use crate::{
    CoreError, CoreResult, Environment, Secret, SecretDraft, SecretSummary, SecretType,
    SecretVersion, VaultService, DEFAULT_FOLDER, DEFAULT_SPACE, DEFAULT_SPACES,
};
use lockbox_crypto::KEY_LEN;
use lockbox_store::{EncryptedSecretRecord, EncryptedVersionRecord};
use std::collections::{HashMap, HashSet};
use std::hash::{Hash, Hasher};
use unicode_normalization::UnicodeNormalization;
use uuid::Uuid;
use zeroize::Zeroizing;

pub const VERSION_CAP: u32 = 10;

impl VaultService {
    pub fn list_secrets(&self) -> CoreResult<Vec<SecretSummary>> {
        let key = self.require_key()?;
        summaries(key, self.store.list_secrets()?)
    }

    pub fn list_trashed(&self) -> CoreResult<Vec<SecretSummary>> {
        let key = self.require_key()?;
        summaries(key, self.store.list_trashed()?)
    }

    pub fn list_archived(&self) -> CoreResult<Vec<SecretSummary>> {
        let key = self.require_key()?;
        summaries(key, self.store.list_archived()?)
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

    fn require_live_secret(&self, id: &str) -> CoreResult<EncryptedSecretRecord> {
        let record = self.require_secret(id)?;
        if record.deleted_at.is_some() {
            return Err(CoreError::InvalidState("secret is in the trash"));
        }
        Ok(record)
    }

    pub fn save_secret(&self, draft: SecretDraft) -> CoreResult<Secret> {
        self.save(draft, None)
    }

    pub fn save_secret_if_unchanged(
        &self,
        draft: SecretDraft,
        expected_updated_at: &str,
    ) -> CoreResult<Secret> {
        self.require_key()?;
        if draft.id.is_none() {
            return Err(CoreError::InvalidInput(
                "only an existing secret can be saved against its last change",
            ));
        }
        self.save(draft, Some(expected_updated_at))
    }

    fn save(&self, draft: SecretDraft, expected_updated_at: Option<&str>) -> CoreResult<Secret> {
        let key = self.require_key()?;
        let fields = Zeroizing::new(draft.fields);
        let title = draft.title.trim();
        if title.is_empty() {
            return Err(CoreError::InvalidInput("secret title cannot be empty"));
        }
        let mut plain = PlainColumns {
            title: Zeroizing::new(title.to_string()),
            space: name_or(&draft.space, DEFAULT_SPACE),
            folder: name_or(&draft.folder, DEFAULT_FOLDER),
            content: encode_fields(&fields),
            notes: Zeroizing::new(draft.notes),
            url: Zeroizing::new(draft.url),
        };
        let environment = draft.environment as u8;
        let secret_type = draft.secret_type as u8;
        let expires_at = draft.expires_at;
        match draft.id {
            Some(id) => self.update_secret(
                key,
                &id,
                &mut plain,
                (environment, secret_type, expires_at),
                expected_updated_at,
            ),
            None => self.create_secret(key, &mut plain, environment, secret_type, expires_at),
        }
    }

    fn existing_names(
        &self,
        key: &[u8; KEY_LEN],
        counts: impl Fn(&str) -> bool,
    ) -> CoreResult<ExistingNames> {
        let others = self
            .store
            .list_placement_records()?
            .iter()
            .filter(|record| counts(&record.id))
            .map(|record| Placement::open(key, record))
            .collect::<CoreResult<Vec<_>>>()?;
        Ok(ExistingNames::of(others))
    }

    fn create_secret(
        &self,
        key: &[u8; KEY_LEN],
        plain: &mut PlainColumns,
        environment: u8,
        secret_type: u8,
        expires_at: Option<String>,
    ) -> CoreResult<Secret> {
        self.existing_names(key, |_| true)?.respell(plain);
        let id = Uuid::new_v4().to_string();
        let meta = RowMeta::for_secret(&id, environment, secret_type, expires_at.as_deref());
        let encrypted = plain.seal(key, &meta)?;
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
        key: &[u8; KEY_LEN],
        id: &str,
        plain: &mut PlainColumns,
        (environment, secret_type, expires_at): (u8, u8, Option<String>),
        expected_updated_at: Option<&str>,
    ) -> CoreResult<Secret> {
        let existing = self.require_live_secret(id)?;
        let read_at = existing.updated_at.clone();
        if expected_updated_at.is_some_and(|expected| expected != read_at) {
            return Err(CoreError::Conflict);
        }
        let prior = open_secret(key, &existing)?;
        if prior.space != plain.space || prior.folder != plain.folder {
            self.existing_names(key, |other| other != id)?
                .respell(plain);
        }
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
        let meta = RowMeta::for_secret(id, environment, secret_type, expires_at.as_deref());
        let encrypted = plain.seal(key, &meta)?;
        let record = EncryptedSecretRecord {
            encrypted,
            environment,
            secret_type,
            expires_at,
            updated_at: now_iso(),
            aad_version: AAD_VERSION,
            ..existing
        };
        self.store
            .update_secret(&record, version_to_archive.as_ref(), VERSION_CAP, &read_at)?;
        decrypt_secret(key, record)
    }

    fn version_record(
        &self,
        key: &[u8; KEY_LEN],
        existing: &EncryptedSecretRecord,
        prior: &PlainColumns,
    ) -> CoreResult<EncryptedVersionRecord> {
        let version = self.store.next_version(&existing.id)?;
        let meta = RowMeta::for_version(
            &existing.id,
            version,
            existing.environment,
            existing.secret_type,
        );
        Ok(EncryptedVersionRecord {
            secret_id: existing.id.clone(),
            version,
            encrypted: prior.seal(key, &meta)?,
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

    pub fn trash_secret_if_unchanged(&self, id: &str, expected_updated_at: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store
            .trash_secret_if_unchanged(id, &now_iso(), expected_updated_at)?;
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

    pub fn purge_trashed(&self, ids: &[String]) -> CoreResult<()> {
        self.require_key()?;
        self.store.purge_trashed(ids)?;
        Ok(())
    }

    pub fn empty_trash(&self) -> CoreResult<()> {
        self.require_key()?;
        self.store.empty_trash()?;
        Ok(())
    }

    pub fn move_secrets(
        &self,
        ids: &[String],
        space: Option<&str>,
        folder: Option<&str>,
    ) -> CoreResult<()> {
        let key = self.require_key()?;
        let moving: HashSet<&str> = ids.iter().map(String::as_str).collect();
        let names = self.existing_names(key, |id| !moving.contains(id))?;
        let moved = ids
            .iter()
            .map(|id| {
                let record = self.require_live_secret(id)?;
                let plain = open_secret(key, &record)?;
                relocated(key, record, plain, (space, folder), &names)
            })
            .collect::<CoreResult<Vec<_>>>()?;
        self.store.update_secrets(&moved)?;
        Ok(())
    }

    pub fn rename_space(&self, old: &str, new: &str) -> CoreResult<()> {
        self.relocate_where(|placed| same_name(&placed.space, old), Some(new), None)
    }

    pub fn rename_folder(&self, space: Option<&str>, old: &str, new: &str) -> CoreResult<()> {
        self.relocate_where(
            |placed| {
                same_name(&placed.folder, old)
                    && space.is_none_or(|space| same_name(&placed.space, space))
            },
            None,
            Some(new),
        )
    }

    fn relocate_where(
        &self,
        selects: impl Fn(&Placement) -> bool,
        space: Option<&str>,
        folder: Option<&str>,
    ) -> CoreResult<()> {
        let key = self.require_key()?;
        let mut selected = Vec::new();
        let mut others = Vec::new();
        for record in self.store.list_placement_records()? {
            let placed = Placement::open(key, &record)?;
            if selects(&placed) {
                selected.push(record.id);
            } else {
                others.push(placed);
            }
        }
        let names = ExistingNames::of(others);
        let moved = selected
            .iter()
            .map(|id| {
                let record = self.require_secret(id)?;
                let plain = open_secret(key, &record)?;
                relocated(key, record, plain, (space, folder), &names)
            })
            .collect::<CoreResult<Vec<_>>>()?;
        self.store.update_secrets(&moved)?;
        Ok(())
    }

    pub fn archive_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.archive_secret(id, &now_iso())?;
        Ok(())
    }

    pub fn unarchive_secret(&self, id: &str) -> CoreResult<()> {
        self.require_key()?;
        self.store.unarchive_secret(id, &now_iso())?;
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
        let binding = AadBinding::of_secret(&current)?;
        let current_space = open_space(key, &binding, &current.encrypted)?;
        let current_folder = open_column(key, &binding, &current.encrypted, Column::Folder)?;
        self.save_secret(SecretDraft {
            id: Some(id.to_string()),
            title: snapshot.title,
            space: current_space.to_string(),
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

fn summaries(
    key: &[u8; KEY_LEN],
    records: Vec<EncryptedSecretRecord>,
) -> CoreResult<Vec<SecretSummary>> {
    records
        .into_iter()
        .map(|record| {
            let binding = AadBinding::of_secret(&record)?;
            let title = open_column(key, &binding, &record.encrypted, Column::Title)?;
            let space = open_space(key, &binding, &record.encrypted)?;
            let folder = open_column(key, &binding, &record.encrypted, Column::Folder)?;
            Ok(SecretSummary {
                field_names: field_names(key, &binding, &record)?,
                title: title.to_string(),
                space: space.to_string(),
                folder: folder.to_string(),
                environment: Environment::try_from(record.environment)?,
                secret_type: SecretType::try_from(record.secret_type)?,
                id: record.id,
                expires_at: record.expires_at,
                updated_at: record.updated_at,
                deleted_at: record.deleted_at,
                archived_at: record.archived_at,
            })
        })
        .collect()
}

fn open_secret(key: &[u8; KEY_LEN], record: &EncryptedSecretRecord) -> CoreResult<PlainColumns> {
    PlainColumns::open(key, &AadBinding::of_secret(record)?, &record.encrypted)
}

struct Placement {
    space: Zeroizing<String>,
    folder: Zeroizing<String>,
}

impl Placement {
    fn open(key: &[u8; KEY_LEN], record: &EncryptedSecretRecord) -> CoreResult<Self> {
        let binding = AadBinding::of_secret(record)?;
        Ok(Self {
            space: open_space(key, &binding, &record.encrypted)?,
            folder: open_column(key, &binding, &record.encrypted, Column::Folder)?,
        })
    }
}

#[derive(PartialEq, Eq)]
struct FoldedName(Zeroizing<String>);

impl FoldedName {
    fn of(name: &str) -> Self {
        let mut folded = Zeroizing::new(String::with_capacity(name.len()));
        folded.extend(name.chars().flat_map(char::to_lowercase).nfd());
        Self(folded)
    }
}

impl Hash for FoldedName {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.0.as_str().hash(state);
    }
}

struct ExistingNames {
    spaces: HashMap<FoldedName, Zeroizing<String>>,
    folders: HashMap<(FoldedName, FoldedName), Zeroizing<String>>,
}

impl ExistingNames {
    fn of(others: impl IntoIterator<Item = Placement>) -> Self {
        let mut spaces = HashMap::new();
        let mut folders = HashMap::new();
        for other in others {
            let space = FoldedName::of(&other.space);
            folders
                .entry((FoldedName::of(&other.space), FoldedName::of(&other.folder)))
                .or_insert(other.folder);
            spaces.entry(space).or_insert(other.space);
        }
        for default in DEFAULT_SPACES {
            spaces
                .entry(FoldedName::of(default))
                .or_insert_with(|| Zeroizing::new(default.to_string()));
        }
        Self { spaces, folders }
    }

    fn respell(&self, plain: &mut PlainColumns) {
        if let Some(space) = self.spaces.get(&FoldedName::of(&plain.space)) {
            plain.space = space.clone();
        }
        let placement = (FoldedName::of(&plain.space), FoldedName::of(&plain.folder));
        if let Some(folder) = self.folders.get(&placement) {
            plain.folder = folder.clone();
        }
    }
}

fn same_name(a: &str, b: &str) -> bool {
    folded(a).eq(folded(b))
}

fn folded(name: &str) -> impl Iterator<Item = char> + '_ {
    name.chars().flat_map(char::to_lowercase).nfd()
}

fn relocated(
    key: &[u8; KEY_LEN],
    record: EncryptedSecretRecord,
    mut plain: PlainColumns,
    (space, folder): (Option<&str>, Option<&str>),
    names: &ExistingNames,
) -> CoreResult<EncryptedSecretRecord> {
    if let Some(space) = space {
        plain.space = name_or(space, DEFAULT_SPACE);
    }
    if let Some(folder) = folder {
        plain.folder = name_or(folder, DEFAULT_FOLDER);
    }
    names.respell(&mut plain);
    let encrypted = plain.seal(
        key,
        &RowMeta::for_secret(
            &record.id,
            record.environment,
            record.secret_type,
            record.expires_at.as_deref(),
        ),
    )?;
    Ok(EncryptedSecretRecord {
        encrypted,
        updated_at: now_iso(),
        aad_version: AAD_VERSION,
        ..record
    })
}

fn name_or(raw: &str, default: &str) -> Zeroizing<String> {
    match raw.trim() {
        "" => Zeroizing::new(default.to_string()),
        name => Zeroizing::new(name.to_string()),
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
    fn save_validates_title_and_defaults_the_space_and_folder() {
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
                space: "  ".into(),
                folder: "  ".into(),
                ..sample_draft()
            })
            .unwrap();
        assert_eq!(saved.title, "Stripe");
        assert_eq!(saved.space, DEFAULT_SPACE);
        assert_eq!(saved.folder, DEFAULT_FOLDER);

        let saved = vault
            .save_secret(SecretDraft {
                space: "  Work ".into(),
                ..sample_draft()
            })
            .unwrap();
        assert_eq!(saved.space, "Work");
        assert_eq!(vault.get_secret(&saved.id).unwrap().space, "Work");
        let summaries = vault.list_secrets().unwrap();
        let summary = summaries.iter().find(|s| s.id == saved.id).unwrap();
        assert_eq!(summary.space, "Work");
    }

    #[test]
    fn every_protected_operation_reports_locked_first() {
        let (_dir, mut vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        vault.trash_secret(&saved.id).unwrap();
        vault.lock();
        let ids = vec![saved.id.clone()];
        let results = [
            vault.list_secrets().map(drop),
            vault.list_trashed().map(drop),
            vault.list_archived().map(drop),
            vault.search_secrets("x").map(drop),
            vault.get_secret("missing").map(drop),
            vault
                .save_secret(SecretDraft {
                    id: Some(saved.id.clone()),
                    title: String::new(),
                    ..sample_draft()
                })
                .map(drop),
            vault.trash_secret("missing"),
            vault.trash_secret_if_unchanged("missing", "t0"),
            vault.restore_secret("missing"),
            vault.purge_secret("missing"),
            vault.purge_trashed(&ids),
            vault.empty_trash(),
            vault.archive_secret("missing"),
            vault.unarchive_secret("missing"),
            vault.list_versions("missing").map(drop),
            vault.restore_version("missing", 1).map(drop),
            vault.move_secrets(&ids, Some("Elsewhere"), None),
            vault.rename_space("Acme", "Other"),
            vault.rename_folder(None, "Work", "Other"),
        ];
        for result in results {
            assert!(matches!(result.unwrap_err(), CoreError::Locked));
        }
        assert!(vault.store.get_secret(&saved.id).unwrap().is_some());
    }

    #[test]
    fn moving_secrets_changes_only_their_space_and_folder_in_one_step() {
        let (_dir, vault) = unlocked_vault();
        let first = vault
            .save_secret(SecretDraft {
                notes: "kept".into(),
                ..sample_draft()
            })
            .unwrap();
        let second = vault.save_secret(sample_draft()).unwrap();
        let ids = vec![first.id.clone(), second.id.clone()];

        vault.move_secrets(&ids, Some(" Work "), None).unwrap();
        let moved = vault.get_secret(&first.id).unwrap();
        assert_eq!(
            (moved.space.as_str(), moved.folder.as_str()),
            ("Work", "Work")
        );
        assert_eq!(moved.notes, "kept");
        assert_eq!(moved.fields, first.fields);
        assert!(moved.updated_at >= first.updated_at);
        assert!(vault.list_versions(&first.id).unwrap().is_empty());

        vault.move_secrets(&ids, None, Some("Payments")).unwrap();
        vault
            .move_secrets(&ids[1..], Some("Home"), Some(""))
            .unwrap();
        let first = vault.get_secret(&first.id).unwrap();
        let second = vault.get_secret(&second.id).unwrap();
        assert_eq!(
            (first.space.as_str(), first.folder.as_str()),
            ("Work", "Payments")
        );
        assert_eq!(
            (second.space.as_str(), second.folder.as_str()),
            ("Home", DEFAULT_FOLDER)
        );

        vault.trash_secret(&second.id).unwrap();
        assert!(matches!(
            vault.move_secrets(&ids, Some("Moved"), None).unwrap_err(),
            CoreError::InvalidState(_)
        ));
        assert!(matches!(
            vault
                .move_secrets(&[first.id.clone(), "missing".into()], Some("Moved"), None)
                .unwrap_err(),
            CoreError::SecretNotFound
        ));
        assert_eq!(vault.get_secret(&first.id).unwrap().space, "Work");
    }

    #[test]
    fn renaming_a_space_or_folder_relabels_every_matching_secret() {
        let (_dir, vault) = unlocked_vault();
        let draft = |space: &str, folder: &str| SecretDraft {
            space: space.into(),
            folder: folder.into(),
            ..sample_draft()
        };
        let live = vault.save_secret(draft("Acme", "Work")).unwrap();
        let archived = vault.save_secret(draft("Acme", "Work")).unwrap();
        let trashed = vault.save_secret(draft("Acme", "Ops")).unwrap();
        let elsewhere = vault.save_secret(draft("Home", "Work")).unwrap();
        vault.archive_secret(&archived.id).unwrap();
        vault.trash_secret(&trashed.id).unwrap();

        vault
            .rename_folder(Some("Acme"), "Work", "Backend")
            .unwrap();
        let folder = |id: &str| vault.get_secret(id).unwrap().folder;
        assert_eq!(folder(&live.id), "Backend");
        assert_eq!(folder(&archived.id), "Backend");
        assert_eq!(folder(&trashed.id), "Ops");
        assert_eq!(folder(&elsewhere.id), "Work");

        vault.rename_folder(None, "Ops", "Infra").unwrap();
        assert_eq!(folder(&trashed.id), "Infra");

        vault.rename_space("Acme", "Acme Inc").unwrap();
        let space = |id: &str| vault.get_secret(id).unwrap().space;
        for id in [&live.id, &archived.id, &trashed.id] {
            assert_eq!(space(id), "Acme Inc");
        }
        assert_eq!(space(&elsewhere.id), "Home");
        assert!(vault.list_versions(&live.id).unwrap().is_empty());
    }

    #[test]
    fn spaces_and_folders_take_the_spelling_that_already_exists() {
        let (_dir, vault) = unlocked_vault();
        let draft = |space: &str, folder: &str| SecretDraft {
            space: space.into(),
            folder: folder.into(),
            ..sample_draft()
        };
        let placed = |secret: Secret| (secret.space, secret.folder);
        let first = vault.save_secret(draft("acme", "work")).unwrap();
        assert_eq!(placed(first.clone()), ("acme".into(), "work".into()));
        assert_eq!(
            placed(vault.save_secret(draft("ACME", "Work")).unwrap()),
            ("acme".into(), "work".into())
        );
        assert_eq!(
            placed(vault.save_secret(draft("work", "WORK")).unwrap()),
            ("Work".into(), "WORK".into())
        );

        let recased = vault
            .save_secret(SecretDraft {
                id: Some(first.id.clone()),
                ..draft("Acme", "Work")
            })
            .unwrap();
        assert_eq!(placed(recased), ("acme".into(), "work".into()));

        let home = vault.save_secret(draft("Home", "Ops")).unwrap();
        vault
            .move_secrets(std::slice::from_ref(&first.id), Some("HOME"), Some("ops"))
            .unwrap();
        assert_eq!(
            placed(vault.get_secret(&first.id).unwrap()),
            ("Home".into(), "Ops".into())
        );

        vault.rename_space("ACME", "home").unwrap();
        vault.rename_folder(Some("HOME"), "OPS", "ops").unwrap();
        assert!(vault
            .list_secrets()
            .unwrap()
            .iter()
            .filter(|summary| summary.space.eq_ignore_ascii_case("home"))
            .all(|summary| summary.space == "Home"));
        assert_eq!(placed(vault.get_secret(&home.id).unwrap()).1, "ops");
    }

    #[test]
    fn names_compare_by_case_folded_canonical_form() {
        assert!(same_name("Caf\u{e9}", "CAFE\u{301}"));
        assert!(same_name("\u{10C}aj", "\u{10D}AJ"));
        assert!(!same_name("Cafe", "Caf\u{e9}"));

        let (_dir, vault) = unlocked_vault();
        let composed = vault
            .save_secret(SecretDraft {
                space: "Caf\u{e9}".into(),
                ..sample_draft()
            })
            .unwrap();
        let decomposed = vault
            .save_secret(SecretDraft {
                space: "CAFE\u{301}".into(),
                ..sample_draft()
            })
            .unwrap();
        assert_eq!(decomposed.space, composed.space);
        vault.rename_space("cafe\u{301}", "Bar").unwrap();
        assert!(vault
            .list_secrets()
            .unwrap()
            .iter()
            .all(|summary| summary.space == "Bar"));
    }

    #[test]
    fn saving_against_a_stale_read_reports_a_conflict_and_changes_nothing() {
        let (_dir, vault) = unlocked_vault();
        let saved = vault.save_secret(sample_draft()).unwrap();
        let edit = |title: &str| SecretDraft {
            id: Some(saved.id.clone()),
            title: title.into(),
            ..sample_draft()
        };
        let newer = vault
            .save_secret_if_unchanged(edit("First"), &saved.updated_at)
            .unwrap();
        assert!(matches!(
            vault
                .save_secret_if_unchanged(edit("Second"), &saved.updated_at)
                .unwrap_err(),
            CoreError::Conflict
        ));
        assert_eq!(vault.get_secret(&saved.id).unwrap().title, "First");
        assert_eq!(vault.list_versions(&saved.id).unwrap().len(), 1);
        vault
            .save_secret_if_unchanged(edit("Second"), &newer.updated_at)
            .unwrap();
        assert!(matches!(
            vault
                .save_secret_if_unchanged(sample_draft(), &newer.updated_at)
                .unwrap_err(),
            CoreError::InvalidInput(_)
        ));
        assert!(matches!(
            vault
                .save_secret_if_unchanged(
                    SecretDraft {
                        id: Some("missing".into()),
                        ..sample_draft()
                    },
                    "t0"
                )
                .unwrap_err(),
            CoreError::SecretNotFound
        ));
    }

    #[test]
    fn purge_trashed_deletes_only_listed_secrets_that_are_in_the_trash() {
        let (_dir, vault) = unlocked_vault();
        let listed = vault.save_secret(sample_draft()).unwrap();
        let active = vault.save_secret(sample_draft()).unwrap();
        let unlisted = vault.save_secret(sample_draft()).unwrap();
        vault.trash_secret(&listed.id).unwrap();
        vault.trash_secret(&unlisted.id).unwrap();

        assert!(matches!(
            vault.purge_secret(&active.id).unwrap_err(),
            CoreError::InvalidState(_)
        ));
        vault
            .purge_trashed(&[listed.id.clone(), active.id.clone()])
            .unwrap();
        assert!(matches!(
            vault.get_secret(&listed.id).unwrap_err(),
            CoreError::SecretNotFound
        ));
        vault.get_secret(&active.id).unwrap();
        assert_eq!(vault.list_trashed().unwrap()[0].id, unlisted.id);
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
        let rotated = vault.get_secret(&saved.id).unwrap();
        assert_eq!(rotated.notes, "rotated");
        assert_eq!(rotated.space, "Acme");
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions[0].notes, "rotate quarterly");
        assert_eq!(versions[0].space, "Acme");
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
    fn versions_capture_restore_and_skip_space_and_folder_moves() {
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
                space: "Moved".into(),
                folder: "Elsewhere".into(),
                ..sample_draft()
            })
            .unwrap();
        assert!(vault.list_versions(&saved.id).unwrap().is_empty());

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                title: "Stripe Live".into(),
                space: "Moved".into(),
                folder: "Elsewhere".into(),
                ..sample_draft()
            })
            .unwrap();
        let versions = vault.list_versions(&saved.id).unwrap();
        assert_eq!(versions.len(), 1);
        assert_eq!(versions[0].title, "Stripe");
        assert_eq!(versions[0].space, "Moved");
        assert_eq!(versions[0].fields[0].value, "sk_live_123");

        vault
            .save_secret(SecretDraft {
                id: Some(saved.id.clone()),
                title: "Stripe Live".into(),
                space: "Final".into(),
                folder: "Elsewhere".into(),
                ..sample_draft()
            })
            .unwrap();
        let restored = vault
            .restore_version(&saved.id, versions[0].version)
            .unwrap();
        assert_eq!(restored.title, "Stripe");
        assert_eq!(restored.space, "Final");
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
