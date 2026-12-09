use crate::{CoreError, CoreResult, SecretField};
use serde::{Deserialize, Serialize};
use zeroize::{Zeroize, Zeroizing};

const DEFAULT_FIELD_NAME: &str = "secret";

#[derive(Serialize, Deserialize, Zeroize)]
struct Payload {
    fields: Vec<SecretField>,
}

pub(crate) fn encode_fields(fields: &[SecretField]) -> Zeroizing<String> {
    let mut kept: Vec<SecretField> = fields.iter().filter_map(normalized).collect();
    if kept.is_empty() {
        kept.push(placeholder_field());
    }
    let payload = Zeroizing::new(Payload { fields: kept });
    Zeroizing::new(serde_json::to_string(&*payload).expect("fields are plain strings and bools"))
}

pub(crate) fn decode_fields(raw: &str) -> CoreResult<Vec<SecretField>> {
    let payload: Payload = serde_json::from_str(raw).map_err(|_| CoreError::TamperDetected)?;
    Ok(payload.fields)
}

fn normalized(field: &SecretField) -> Option<SecretField> {
    let name = match field.name.trim() {
        "" if field.value.is_empty() => return None,
        "" => DEFAULT_FIELD_NAME,
        name => name,
    };
    Some(SecretField {
        name: name.to_string(),
        value: field.value.clone(),
        hidden: field.hidden,
    })
}

fn placeholder_field() -> SecretField {
    SecretField {
        name: DEFAULT_FIELD_NAME.to_string(),
        value: String::new(),
        hidden: true,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn field(name: &str, value: &str) -> SecretField {
        SecretField {
            name: name.into(),
            value: value.into(),
            hidden: false,
        }
    }

    #[test]
    fn fields_round_trip() {
        let fields = vec![field("user", "admin"), field("password", "hunter2 \"x\"")];
        assert_eq!(decode_fields(&encode_fields(&fields)).unwrap(), fields);
    }

    #[test]
    fn encoding_matches_the_stored_format() {
        assert_eq!(
            encode_fields(&[field("key", "value")]).as_str(),
            r#"{"fields":[{"name":"key","value":"value","hidden":false}]}"#
        );
    }

    #[test]
    fn names_are_trimmed_and_blank_rows_dropped() {
        let encoded = encode_fields(&[field("  user ", "admin"), field("  ", ""), field("", "x")]);
        assert_eq!(
            decode_fields(&encoded).unwrap(),
            vec![field("user", "admin"), field(DEFAULT_FIELD_NAME, "x")]
        );
    }

    #[test]
    fn no_fields_yields_the_placeholder() {
        assert_eq!(
            decode_fields(&encode_fields(&[])).unwrap(),
            vec![placeholder_field()]
        );
    }

    #[test]
    fn malformed_payload_is_tampering() {
        for raw in ["{not json", ""] {
            assert!(matches!(
                decode_fields(raw).unwrap_err(),
                CoreError::TamperDetected
            ));
        }
    }
}
