//! Structural inspection of a Swiss Post sorting-directory member.
pub mod archive;
pub mod domain;
pub mod observations;
pub mod record;
pub mod schema;
pub mod stage;
pub mod verification;

use schema::{SchemaError, SortingSchema};

use std::borrow::Cow;
use std::fmt;
use std::io::{self, BufRead, Read};

use domain::DomainError;
use observations::EditionObservations;
use record::{DirectoryRecord, RecordProjection, parse_record};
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
}

#[derive(Debug, Error)]
pub enum InspectError {
    #[error(transparent)]
    Schema(#[from] SchemaError),
    #[error("record {record}: could not read input: {source}")]
    Read {
        record: u64,
        #[source]
        source: io::Error,
    },
    #[error("record {record}: could not stage output: {source}")]
    Stage {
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
    #[error(transparent)]
    Field(#[from] SchemaError),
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
    pub observations: EditionObservations,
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
        self.observations.fmt(f)
    }
}

fn read_row<'a>(
    bytes: &'a [u8],
    decoded: &'a mut String,
    number: u64,
    schema: &SortingSchema,
) -> Result<DirectoryRecord<'a>, RecordError> {
    let body = bytes.strip_suffix(b"\r\n").ok_or(RecordError::LineEnding)?;
    if body.contains(&b'\r') {
        return Err(RecordError::LineEnding);
    }
    if let Some(i) = body.iter().position(|&b| b == 0) {
        return Err(RecordError::NullByte { column: i + 1 });
    }
    let text = match decode(body)? {
        Cow::Borrowed(text) => text,
        Cow::Owned(text) => {
            *decoded = text;
            decoded.as_str()
        }
    };
    let mut fields = Vec::with_capacity(16);
    fields.extend(text.split(';'));
    let kind = fields
        .first()
        .and_then(|tag| RecordKind::from_tag(tag))
        .ok_or(RecordError::UnsupportedTag)?;
    if (number == 1) != (kind == RecordKind::Header) {
        return Err(RecordError::HeaderPosition);
    }
    schema.validate(kind, &fields)?;
    Ok(parse_record(kind, fields)?)
}

/// Reads one validated record at a time. Returned text borrows the current
/// input buffer. Consumers must read through EOF before accepting a delivery.
pub struct SortingReader<R> {
    input: R,
    schema: SortingSchema,
    raw: Vec<u8>,
    decoded: String,
    position: u64,
    finished: bool,
}

impl<R: BufRead> SortingReader<R> {
    pub fn new(input: R) -> Result<Self, InspectError> {
        Ok(Self {
            input,
            schema: SortingSchema::load()?,
            raw: Vec::new(),
            decoded: String::new(),
            position: 0,
            finished: false,
        })
    }

    /// Returns the next record, or None at end of input. The first failure
    /// terminates the reader, so no rows after an invalid one can escape.
    pub fn next_record(&mut self) -> Result<Option<DirectoryRecord<'_>>, InspectError> {
        if self.finished {
            return Ok(None);
        }
        self.finished = true;
        let record = self
            .position
            .checked_add(1)
            .ok_or_else(|| InspectError::Read {
                record: self.position,
                source: io::Error::other("record counter exhausted"),
            })?;
        self.raw.clear();
        let read = (&mut self.input)
            .take(MAX_RECORD_BYTES as u64 + 1)
            .read_until(b'\n', &mut self.raw)
            .map_err(|source| InspectError::Read { record, source })?;
        if read == 0 {
            let cause = match self.position {
                0 => RecordError::HeaderPosition,
                1 => RecordError::MissingData,
                _ => return Ok(None),
            };
            return Err(InspectError::Invalid { record, cause });
        }
        if read > MAX_RECORD_BYTES {
            return Err(InspectError::Invalid {
                record,
                cause: RecordError::TooLong,
            });
        }
        let row = read_row(&self.raw, &mut self.decoded, record, &self.schema)
            .map_err(|cause| InspectError::Invalid { record, cause })?;
        self.position = record;
        self.finished = false;
        Ok(Some(row))
    }
}

/// Inspect exactly one uncompressed sorting-directory member through EOF.
pub fn inspect(input: impl BufRead) -> Result<Inspection, InspectError> {
    inspect_rows(input, &mut |_| Ok(()))
}

fn inspect_rows(
    input: impl BufRead,
    visit: &mut impl FnMut(&DirectoryRecord<'_>) -> io::Result<()>,
) -> Result<Inspection, InspectError> {
    let mut reader = SortingReader::new(input)?;
    let mut report = Inspection {
        effective_date: String::new(),
        edition_code: String::new(),
        counts: [0; 9],
        observations: EditionObservations::default(),
    };
    while let Some(row) = reader.next_record()? {
        report.counts[row.kind() as usize] += 1;
        visit(&row).map_err(|source| InspectError::Stage {
            record: report.total(),
            source,
        })?;
        report.observations.observe(row.projection());
        if let RecordProjection::Header(header) = row.projection() {
            report.effective_date = header.effective_date.as_str().to_owned();
            report.edition_code = header.edition_code.to_owned();
        }
    }
    Ok(report)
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
