//! Structural inspection of a Swiss Post sorting-directory member.
pub mod domain;

use std::borrow::Cow;
use std::fmt;
use std::io::{self, BufRead, Read};

use domain::{DomainError, parse_building, parse_header};
use thiserror::Error;

/// Includes the terminating CRLF. The observed maximum in the 20261006 archive is 160.
pub const MAX_RECORD_BYTES: usize = 4096;

#[derive(Debug, Clone, Copy, Eq, PartialEq)]
#[repr(u8)]
pub enum RecordKind {
    Header,
    Locality,
    LocalityAlias,
    Municipality,
    Street,
    StreetAlias,
    Building,
    BuildingAlias,
    DeliveryRoute,
}

impl RecordKind {
    pub const ALL: [Self; 9] = [
        Self::Header,
        Self::Locality,
        Self::LocalityAlias,
        Self::Municipality,
        Self::Street,
        Self::StreetAlias,
        Self::Building,
        Self::BuildingAlias,
        Self::DeliveryRoute,
    ];

    fn from_tag(tag: &str) -> Option<Self> {
        match tag.as_bytes() {
            [b'0', digit @ b'0'..=b'8'] => Self::ALL.get(usize::from(digit - b'0')).copied(),
            _ => None,
        }
    }

    pub fn tag(self) -> &'static str {
        ["00", "01", "02", "03", "04", "05", "06", "07", "08"][self as usize]
    }

    fn field_count(self) -> usize {
        [3, 16, 7, 5, 12, 10, 8, 5, 8][self as usize]
    }
}

#[derive(Debug, Error)]
pub enum InspectError {
    #[error("record {record}: could not read input: {source}")]
    Read {
        record: u64,
        #[source]
        source: io::Error,
    },
    #[error("record {record}: {cause}")]
    Invalid {
        record: u64,
        #[source]
        cause: RecordError,
    },
}

#[derive(Debug, Error)]
pub enum RecordError {
    #[error("record exceeds the {MAX_RECORD_BYTES}-byte limit")]
    TooLong,
    #[error("expected exactly one CRLF-terminated record")]
    LineEnding,
    #[error("unexpected NUL byte at column {column}")]
    NullByte { column: usize },
    #[error("undefined Windows-1252 byte at column {column}")]
    Encoding { column: usize },
    #[error("unsupported record type for the sorting directory")]
    UnsupportedTag,
    #[error("expected one leading 00 header")]
    HeaderPosition,
    #[error("expected at least one data record after the header")]
    MissingData,
    #[error("type {} requires {expected} fields, found {actual}", kind.tag())]
    Arity {
        kind: RecordKind,
        expected: usize,
        actual: usize,
    },
    #[error(transparent)]
    Domain(#[from] DomainError),
}

// Windows-1252 agrees with Unicode for ASCII and 0xA0..=0xFF.
// The five undefined code points must produce errors with a byte position.
const C1: [char; 32] = [
    '€', '\0', '‚', 'ƒ', '„', '…', '†', '‡', 'ˆ', '‰', 'Š', '‹', 'Œ', '\0', 'Ž', '\0', '\0', '‘',
    '’', '“', '”', '•', '–', '—', '˜', '™', 'š', '›', 'œ', '\0', 'ž', 'Ÿ',
];

fn decode(bytes: &[u8]) -> Result<Cow<'_, str>, RecordError> {
    if bytes.is_ascii() {
        return Ok(String::from_utf8_lossy(bytes));
    }
    let mut text = String::with_capacity(bytes.len());
    for (i, &b) in bytes.iter().enumerate() {
        if let 0x80..=0x9f = b {
            let c = C1[usize::from(b - 0x80)];
            if c == '\0' {
                return Err(RecordError::Encoding { column: i + 1 });
            }
            text.push(c);
        } else {
            text.push(char::from(b));
        }
    }
    Ok(Cow::Owned(text))
}

#[derive(Debug)]
pub struct Inspection {
    pub effective_date: String,
    pub edition_code: String,
    counts: [u64; 9],
}

impl Inspection {
    pub fn count(&self, kind: RecordKind) -> u64 {
        self.counts[kind as usize]
    }

    pub fn total(&self) -> u64 {
        self.counts.iter().sum()
    }
}

impl fmt::Display for Inspection {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        writeln!(f, "effective_date={}", self.effective_date)?;
        writeln!(f, "edition_code={}", self.edition_code)?;
        writeln!(f, "records={}", self.total())?;
        for kind in RecordKind::ALL {
            writeln!(f, "{}={}", kind.tag(), self.count(kind))?;
        }
        Ok(())
    }
}

fn inspect_record(bytes: &[u8], record: u64, report: &mut Inspection) -> Result<(), RecordError> {
    let body = bytes.strip_suffix(b"\r\n").ok_or(RecordError::LineEnding)?;
    if body.contains(&b'\r') {
        return Err(RecordError::LineEnding);
    }
    if let Some(i) = body.iter().position(|&b| b == 0) {
        return Err(RecordError::NullByte { column: i + 1 });
    }
    let text = decode(body)?;
    let mut parts = text.split(';');
    let kind = parts
        .next()
        .and_then(RecordKind::from_tag)
        .ok_or(RecordError::UnsupportedTag)?;
    if (record == 1) != (kind == RecordKind::Header) {
        return Err(RecordError::HeaderPosition);
    }
    let expected = kind.field_count();
    let actual = 1 + parts.count();
    if actual != expected {
        return Err(RecordError::Arity {
            kind,
            expected,
            actual,
        });
    }
    match kind {
        RecordKind::Header => {
            let fields: Vec<_> = text.split(';').collect();
            let header = parse_header(&fields)?;
            report.effective_date = header.effective_date.as_str().to_owned();
            report.edition_code = header.edition_code.to_owned();
        }
        RecordKind::Building => {
            let fields: Vec<_> = text.split(';').collect();
            parse_building(&fields)?;
        }
        _ => {}
    }
    report.counts[kind as usize] += 1;
    Ok(())
}

/// Inspect exactly one uncompressed sorting-directory member through EOF.
pub fn inspect(mut input: impl BufRead) -> Result<Inspection, InspectError> {
    let mut line = Vec::new();
    let mut report = Inspection {
        effective_date: String::new(),
        edition_code: String::new(),
        counts: [0; 9],
    };
    for record in 1..=u64::MAX {
        line.clear();
        let read = (&mut input)
            .take(MAX_RECORD_BYTES as u64 + 1)
            .read_until(b'\n', &mut line)
            .map_err(|source| InspectError::Read { record, source })?;
        if read == 0 {
            let cause = match record {
                1 => RecordError::HeaderPosition,
                2 => RecordError::MissingData,
                _ => return Ok(report),
            };
            return Err(InspectError::Invalid { record, cause });
        }
        if read > MAX_RECORD_BYTES {
            return Err(InspectError::Invalid {
                record,
                cause: RecordError::TooLong,
            });
        }
        inspect_record(&line, record, &mut report)
            .map_err(|cause| InspectError::Invalid { record, cause })?;
    }
    // A BufRead can represent an unending stream. Report counter exhaustion.
    Err(InspectError::Read {
        record: u64::MAX,
        source: io::Error::other("record counter exhausted"),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decoding_preserves_text_and_identifies_each_undefined_octet() {
        assert_eq!(
            decode(b"\x80\x91\x92\x8c\x9f\xa0\xe9\xfc").unwrap(),
            "€‘’ŒŸ\u{a0}éü"
        );
        for byte in 0..=255 {
            let bytes = [b'A', byte];
            match byte {
                0x81 | 0x8d | 0x8f | 0x90 | 0x9d => assert!(matches!(
                    decode(&bytes),
                    Err(RecordError::Encoding { column: 2 })
                )),
                _ => {
                    let decoded = decode(&bytes).unwrap();
                    assert_eq!(decoded.chars().count(), 2);
                    assert!(!decoded.contains('\u{fffd}'));
                }
            }
        }
    }
}
