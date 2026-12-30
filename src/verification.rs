//! Independent field stream for first publication. No DEL file is an input.
use crate::{
    MAX_RECORD_BYTES, RecordKind,
    archive::{ArchiveError, ArchiveInspection, MAX_ARCHIVE_BYTES, inspect_snapshot},
};
use sha2::{Digest, Sha256};
use std::{
    ffi::OsStr,
    io::{self, BufRead, BufReader, Cursor, Read, Write},
};

pub struct Comparison {
    pub archive: ArchiveInspection,
    pub counts: [u64; 9],
    pub hashes: [[u8; 32]; 9],
}

fn invalid() -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidData,
        "invalid verification source or staging manifest",
    )
}

pub fn compare_source(
    name: &OsStr,
    bytes: &[u8],
    manifest: &[u8],
) -> Result<Comparison, ArchiveError> {
    if bytes.len() as u64 > MAX_ARCHIVE_BYTES
        || name.is_empty()
        || name.as_encoded_bytes().contains(&b'/')
    {
        return Err(invalid().into());
    }
    // Recompute the entire receipt, including all DEL hashes, from this snapshot.
    let mut del: [Sha256; 9] = std::array::from_fn(|_| Sha256::new());
    let mut row = Vec::new();
    let mut sequence = 0;
    let archive = inspect_snapshot(name, bytes, &mut |record| {
        sequence += 1;
        crate::stage::encode(&mut row, sequence, record)?;
        del[record.kind() as usize].update(&row);
        Ok(())
    })?;
    let mut expected = format!("{archive}").into_bytes();
    for (kind, hash) in RecordKind::ALL.into_iter().zip(del) {
        writeln!(
            expected,
            "del_sha256_{}={}",
            kind.tag(),
            crate::archive::Sha256Digest(hash.finalize().into())
        )?;
    }
    if expected != manifest {
        return Err(invalid().into());
    }

    fingerprint(bytes, archive)
}

/// Verify a delivery without relying on a Db2 staging manifest.
pub fn compare_snapshot(name: &OsStr, bytes: &[u8]) -> Result<Comparison, ArchiveError> {
    let archive = inspect_snapshot(name, bytes, &mut |_| Ok(()))?;
    fingerprint(bytes, archive)
}

fn fingerprint(bytes: &[u8], archive: ArchiveInspection) -> Result<Comparison, ArchiveError> {
    let mut row = Vec::new();
    // Reopen the validated member. Independently split raw source lines without
    // the importer's record projections, field mapping or DEL escaping.
    let mut zip = zip::ZipArchive::new(Cursor::new(bytes))?;
    let stream = zip.by_index_with_options(
        0,
        zip::ZipReadOptions::new().enforce_header_consistency(true),
    )?;
    let mut input = BufReader::new(stream);
    let mut hashes: [Sha256; 9] = std::array::from_fn(|_| Sha256::new());
    let mut counts = [0; 9];
    let mut line = Vec::new();
    let mut member = Sha256::new();
    let mut position = 0u64;
    loop {
        line.clear();
        let size = input
            .by_ref()
            .take(MAX_RECORD_BYTES as u64 + 1)
            .read_until(b'\n', &mut line)?;
        if size == 0 {
            break;
        }
        if size > MAX_RECORD_BYTES {
            return Err(invalid().into());
        }
        member.update(&line);
        position += 1;
        let body = line.strip_suffix(b"\r\n").ok_or_else(invalid)?;
        let text = crate::decode(body).map_err(|_| invalid())?;
        let mut fields = text.split(';');
        let tag = fields
            .next()
            .and_then(RecordKind::from_tag)
            .ok_or_else(invalid)? as usize;
        counts[tag] += 1;
        row.clear();
        write!(row, "{position}:")?;
        encode_fields(&mut row, fields);
        row.push(b'\n');
        hashes[tag].update(&row);
    }
    if member.finalize()[..] != archive.member_sha256.0
        || counts != RecordKind::ALL.map(|kind| archive.inspection.count(kind))
    {
        return Err(invalid().into());
    }
    Ok(Comparison {
        archive,
        counts,
        hashes: hashes.map(|h| h.finalize().into()),
    })
}

pub fn encode_fields<'a>(row: &mut Vec<u8>, fields: impl Iterator<Item = &'a str>) {
    const HEX: &[u8] = b"0123456789ABCDEF";
    for (i, value) in fields.enumerate() {
        if i != 0 {
            row.push(b':');
        }
        if value.is_empty() {
            row.push(b'-');
        }
        for b in value.bytes() {
            row.extend([HEX[(b >> 4) as usize], HEX[(b & 15) as usize]]);
        }
    }
}

#[test]
fn fingerprints_distinguish_null_unicode_delimiters_and_padding() {
    let mut row = Vec::new();
    encode_fields(&mut row, ["", "é", "-", ":", " "].into_iter());
    assert_eq!(row, b"-:C3A9:2D:3A:20");
}
