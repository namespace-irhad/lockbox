use super::secret::SecretField;
use super::{CoreError, CoreResult};
use serde::{Deserialize, Serialize};
use zeroize::{Zeroize, Zeroizing};

#[derive(Serialize, Deserialize, Zeroize)]
struct Payload {
    fields: Vec<SecretField>,
}

pub fn encode_fields(fields: &[SecretField]) -> CoreResult<Zeroizing<String>> {
    let normalized: Vec<SecretField> = fields
        .iter()
        .filter(|field| !field.name.trim().is_empty() || !field.value.is_empty())
        .map(|field| SecretField {
            name: if field.name.trim().is_empty() {
                "secret".to_string()
            } else {
                field.name.trim().to_string()
            },
            value: field.value.clone(),
            hidden: field.hidden,
        })
        .collect();
    let payload = Zeroizing::new(Payload {
        fields: if normalized.is_empty() {
            vec![SecretField {
                name: "secret".to_string(),
                value: String::new(),
                hidden: true,
            }]
        } else {
            normalized
        },
    });
    serde_json::to_string(&*payload)
        .map(Zeroizing::new)
        .map_err(|_| CoreError::InvalidInput("payload encode failed"))
}

pub fn decode_fields(raw: &str) -> CoreResult<Vec<SecretField>> {
    if raw.trim().is_empty() {
        return Ok(vec![SecretField {
            name: "secret".to_string(),
            value: String::new(),
            hidden: true,
        }]);
    }
    let payload: Payload = serde_json::from_str(raw).map_err(|_| CoreError::TamperDetected)?;
    Ok(payload.fields)
}
