//! Wire-level field validation for the sorting directory documented in M02.
use thiserror::Error;

use crate::{RecordKind, domain::effective_date};

const DICTIONARY: &str = include_str!("../research/discovery/dictionary.tsv");

#[derive(Debug, Error, PartialEq, Eq)]
pub enum SchemaError {
    #[error("invalid embedded sorting directory dictionary at line {line}: {reason}")]
    Dictionary { line: usize, reason: &'static str },
    #[error("type {} requires {expected} fields, found {actual}", kind.tag())]
    FieldCount {
        kind: RecordKind,
        expected: usize,
        actual: usize,
    },
    #[error("REC_ART differs from expected type {}", expected.tag())]
    RecordType { expected: RecordKind },
    #[error("{field} is required")]
    Missing { field: &'static str },
    #[error("{field} exceeds its maximum width of {maximum}")]
    Width { field: &'static str, maximum: usize },
    #[error("{field} requires ASCII decimal digits")]
    Decimal { field: &'static str },
    #[error("{field} requires a valid YYYYMMDD date")]
    Date { field: &'static str },
}

#[derive(Debug)]
enum Format {
    Text(usize),
    Decimal(usize),
    Date,
}

#[derive(Debug)]
struct Field {
    name: &'static str,
    format: Format,
    required: bool,
}

impl Field {
    fn validate(&self, value: &str) -> Result<(), SchemaError> {
        let field = self.name;
        if value.is_empty() {
            return if self.required {
                Err(SchemaError::Missing { field })
            } else {
                Ok(())
            };
        }
        match self.format {
            Format::Text(maximum) if value.chars().nth(maximum).is_some() => {
                Err(SchemaError::Width { field, maximum })
            }
            Format::Decimal(maximum) if value.len() > maximum => {
                Err(SchemaError::Width { field, maximum })
            }
            Format::Decimal(_) if !value.bytes().all(|byte| byte.is_ascii_digit()) => {
                Err(SchemaError::Decimal { field })
            }
            Format::Date if effective_date(value).is_err() => Err(SchemaError::Date { field }),
            _ => Ok(()),
        }
    }
}

/// The schema is compiled from trusted repository metadata once per input stream.
#[derive(Debug)]
pub struct SortingSchema {
    by_kind: [Vec<Field>; RecordKind::ALL.len()],
}

impl SortingSchema {
    /// Source field names in the publisher's positional order.
    pub fn field_names(&self, kind: RecordKind) -> impl Iterator<Item = &'static str> + '_ {
        self.by_kind[kind as usize].iter().map(|field| field.name)
    }

    pub fn load() -> Result<Self, SchemaError> {
        Self::from_dictionary(DICTIONARY)
    }

    fn from_dictionary(dictionary: &'static str) -> Result<Self, SchemaError> {
        let mut rows = dictionary.lines();
        if rows.next() != Some("tag\tfield\ttype\trequired\tmeaning") {
            return Err(SchemaError::Dictionary {
                line: 1,
                reason: "unexpected dictionary header",
            });
        }
        let mut by_kind: [Vec<Field>; RecordKind::ALL.len()] = Default::default();
        for (index, row) in rows.enumerate() {
            let invalid = |reason| SchemaError::Dictionary {
                line: index + 2,
                reason,
            };
            let columns: Vec<_> = row.split('\t').collect();
            let &[tag, name, spec, requirement, _meaning] = columns.as_slice() else {
                return Err(invalid("expected five dictionary columns"));
            };
            let kind = RecordKind::from_tag(tag).ok_or_else(|| invalid("unknown record type"))?;
            let fields = &mut by_kind[kind as usize];
            if name.is_empty() || fields.iter().any(|field| field.name == name) {
                return Err(invalid("missing or repeated field name"));
            }
            let Some((letter, width)) = spec.split_at_checked(1) else {
                return Err(invalid("missing field format"));
            };
            let maximum = width
                .parse::<usize>()
                .ok()
                .filter(|&n| n > 0 && width.bytes().all(|b| b.is_ascii_digit()))
                .ok_or_else(|| invalid("invalid field width"))?;
            let format = match (letter, maximum) {
                ("N", n) => Format::Decimal(n),
                ("V", n) => Format::Text(n),
                ("D", 8) => Format::Date,
                _ => return Err(invalid("unsupported field format")),
            };
            let required = match requirement {
                "yes" => true,
                "no" => false,
                _ => return Err(invalid("unsupported required flag")),
            };
            if fields.is_empty() && !(name == "REC_ART" && required && spec == "V2") {
                return Err(invalid(
                    "record must begin with required two-character REC_ART",
                ));
            }
            fields.push(Field {
                name,
                format,
                required,
            });
        }
        if by_kind.iter().any(Vec::is_empty) {
            return Err(SchemaError::Dictionary {
                line: dictionary.lines().count() + 1,
                reason: "record type missing at end of dictionary",
            });
        }
        Ok(Self { by_kind })
    }

    /// Check lexical representation. Edition-specific code meanings and links
    /// are assessed during dataset validation.
    pub fn validate(&self, kind: RecordKind, fields: &[&str]) -> Result<(), SchemaError> {
        let expected = &self.by_kind[kind as usize];
        if fields.len() != expected.len() {
            return Err(SchemaError::FieldCount {
                kind,
                expected: expected.len(),
                actual: fields.len(),
            });
        }
        if fields.first() != Some(&kind.tag()) {
            return Err(SchemaError::RecordType { expected: kind });
        }
        for (field, value) in expected.iter().zip(fields) {
            field.validate(value)?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn checks_every_record_in_the_synthetic_delivery() {
        let schema = SortingSchema::load().unwrap();
        let fixture = include_str!("../research/discovery/fixtures/sorting.utf8");
        let rows: Vec<_> = fixture.lines().collect();
        assert_eq!(rows.len(), RecordKind::ALL.len());
        for (kind, line) in RecordKind::ALL.into_iter().zip(rows) {
            let fields: Vec<_> = line.split(';').collect();
            schema.validate(kind, &fields).unwrap();
            for count in 0..fields.len() {
                assert!(matches!(
                    schema.validate(kind, &fields[..count]),
                    Err(SchemaError::FieldCount { .. })
                ));
            }
        }
    }

    #[test]
    fn reports_the_field_without_disclosing_input() {
        let schema = SortingSchema::load().unwrap();
        let mut locality = [
            "01", "1", "2", "10", "1234", "00", "1234", "Ville", "Ville", "VD", "2", "", "",
            "20400229", "123400", "",
        ];
        for (index, bad, error) in [
            (2, "", SchemaError::Missing { field: "BFSNR" }),
            (1, "-2", SchemaError::Decimal { field: "ONRP" }),
            (1, "１２", SchemaError::Decimal { field: "ONRP" }),
            (
                5,
                "ééé",
                SchemaError::Width {
                    field: "PLZ_ZZ",
                    maximum: 2,
                },
            ),
            (
                14,
                "1234000",
                SchemaError::Width {
                    field: "PLZ_BRIEFZUST",
                    maximum: 6,
                },
            ),
            (
                13,
                "21000229",
                SchemaError::Date {
                    field: "GILT_AB_DAT",
                },
            ),
            (
                0,
                "08",
                SchemaError::RecordType {
                    expected: RecordKind::Locality,
                },
            ),
        ] {
            let before = locality[index];
            locality[index] = bad;
            assert_eq!(schema.validate(RecordKind::Locality, &locality), Err(error));
            locality[index] = before;
        }
    }

    #[test]
    fn text_limits_count_characters_and_unknown_codes_survive() {
        let schema = SortingSchema::load().unwrap();
        let mut alias = ["02", "1", "001", "3", "1", "éééééééééééééééééé", "Muster"];
        schema.validate(RecordKind::LocalityAlias, &alias).unwrap();
        alias[5] = "ééééééééééééééééééé";
        assert_eq!(
            schema.validate(RecordKind::LocalityAlias, &alias),
            Err(SchemaError::Width {
                field: "ORTBEZ18",
                maximum: 18
            })
        );
    }

    #[test]
    fn malformed_embedded_metadata_is_reported() {
        for dictionary in [
            "",
            "tag\tfield\ttype\trequired\tmeaning\n",
            "tag\tfield\ttype\trequired\tmeaning\n00\tREC_ART\tD7\tyes\tType",
            "tag\tfield\ttype\trequired\tmeaning\n00\tREC_ART\tV2\tno\tType",
            "tag\tfield\ttype\trequired\tmeaning\n99\tREC_ART\tV2\tyes\tType",
        ] {
            assert!(matches!(
                SortingSchema::from_dictionary(dictionary),
                Err(SchemaError::Dictionary { .. })
            ));
        }
    }
}
