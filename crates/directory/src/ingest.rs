//! An import uses one compressed snapshot, a separate raw-field pass and a
//! single write transaction. No spool or restart lease can outlive a crash.
use crate::{
    Access, Config, Error, Session, editions,
    schema::{self, COLUMNS},
    transaction,
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{ffi::OsStr, io::Write, path::Path};
use swiss_address::{
    archive::{self, Sha256Digest},
    verification::{self, Comparison},
};

pub fn import(config: &Config, path: &Path, expected: Option<&str>) -> Result<Value, Error> {
    let bytes = archive::snapshot(path)?;
    let name = path.file_name().ok_or(archive::ArchiveError::NotRegular)?;
    let reference = verification::compare_snapshot(name, &bytes)?;
    let source = &reference.archive;
    let digest = source.archive_sha256.to_string();
    if expected.is_some_and(|v| v != digest) {
        return Err(Error::Integrity("archive SHA-256 differs from expected"));
    }
    let date = &source.inspection.effective_date;
    transaction(config, Access::Write, |tx| {
        let active = editions::current(tx)?;
        if let Some([retired]) = tx
            .rows(
                "SELECT CAST(retired AS TEXT) FROM editions WHERE archive_sha256=$1",
                std::slice::from_ref(&digest),
                1,
            )?
            .pop()
        {
            if retired != "0" {
                return Err(Error::Integrity("matching archive has been retired"));
            }
            let id = editions::checked(tx, &digest)?;
            compare_receipt(tx, id, &reference)?;
            return Ok(
                json!({"sha256":digest,"replayed":true,"active":active.is_some_and(|v| v.edition.id==digest)}),
            );
        }
        // Include retained editions in the date check even after a rollback.
        if !tx.rows::<1>(
            "SELECT 'invalid' FROM editions e WHERE retired=0 AND NOT EXISTS
             (SELECT 1 FROM r00 h WHERE h.attempt_id=e.attempt_id AND h.vdat=e.effective_date AND h.zcode=e.edition_code) LIMIT 1",
            &[], 1)?.is_empty() {
            return Err(Error::Integrity("edition header differs from the catalogue"));
        }
        let [next,latest] = tx.rows("SELECT CAST(COALESCE(MAX(attempt_id),0)+1 AS TEXT),COALESCE(MAX(effective_date),'') FROM editions",&[],1)?.pop().ok_or(Error::Invalid)?;
        if *date <= latest {
            return Err(Error::Integrity(
                "automatic publication requires a newer effective date",
            ));
        }
        let id: i64 = next.parse().map_err(|_| Error::Invalid)?;
        tx.execute(
            "INSERT INTO editions(attempt_id,archive_sha256,archive_bytes,source_name,member_name,member_bytes,member_sha256,effective_date,edition_code,expected_rows,importer_version)
             VALUES(CAST($1 AS BIGINT),$2,CAST($3 AS BIGINT),$4,$5,CAST($6 AS BIGINT),$7,$8,$9,CAST($10 AS BIGINT),$11)",
            &[next,digest.clone(),source.archive_bytes.to_string(),name.as_encoded_bytes().escape_ascii().to_string(),source.member_name.clone(),
            source.member_bytes.to_string(),source.member_sha256.to_string(),date.clone(),source.inspection.edition_code.clone(),source.inspection.total().to_string(),env!("CARGO_PKG_VERSION").to_owned()])?;
        load(tx, id, name, &bytes)?;
        let differences = schema::validate_import(tx, id)?;
        verify_stored(tx, id, Some(&reference))?;
        // Compare metadata against the external snapshot before binding this
        // edition's identity. Never mint receipts on replay or reactivation.
        compare_receipt(tx, id, &reference)?;
        if tx.execute(
            "INSERT INTO publication_receipts
             (attempt_id,archive_sha256,archive_bytes,source_name,member_name,member_bytes,
              member_sha256,effective_date,edition_code,expected_rows,importer_version,imported_at,schema_version)
             SELECT attempt_id,archive_sha256,archive_bytes,source_name,member_name,member_bytes,
                    member_sha256,effective_date,edition_code,expected_rows,importer_version,imported_at,
                    (SELECT MAX(version) FROM directory_migrations)
             FROM editions WHERE attempt_id=CAST($1 AS BIGINT)",
            &[id.to_string()],
        )? != 1 {
            return Err(Error::Integrity("failed to record publication receipt"));
        }
        editions::select(tx, id, &digest)?;
        Ok(
            json!({"sha256":digest,"replayed":false,"active":true,"records":source.inspection.total(),"route_aplz_different":differences}),
        )
    })
}

// The external ZIP is authoritative on replay. Comparing only with saved
// fingerprints would trust any consistent change to both rows and receipts.
fn compare_receipt(tx: &mut Session<'_>, id: i64, reference: &Comparison) -> Result<(), Error> {
    let source = &reference.archive;
    let key = id.to_string();
    let expected = [
        source.archive_sha256.to_string(),
        source.archive_bytes.to_string(),
        source.member_name.clone(),
        source.member_sha256.to_string(),
        source.member_bytes.to_string(),
        source.inspection.effective_date.clone(),
        source.inspection.edition_code.clone(),
        source.inspection.total().to_string(),
    ];
    let metadata = tx.rows(
        "SELECT archive_sha256,CAST(archive_bytes AS TEXT),member_name,member_sha256,CAST(member_bytes AS TEXT),
                effective_date,edition_code,CAST(expected_rows AS TEXT) FROM editions WHERE attempt_id=CAST($1 AS BIGINT)",
        std::slice::from_ref(&key), 1)?;
    if metadata != [expected] {
        return Err(Error::Integrity(
            "archive provenance differs from the publication receipt",
        ));
    }
    let fingerprints = tx.rows::<2>(
        "SELECT CAST(records AS TEXT),sha256 FROM fingerprints WHERE attempt_id=CAST($1 AS BIGINT) ORDER BY family",
        &[key], 9)?;
    if fingerprints.len() != 9
        || fingerprints.iter().enumerate().any(|(tag, [count, hash])| {
            *count != reference.counts[tag].to_string()
                || *hash != Sha256Digest(reference.hashes[tag]).to_string()
        })
    {
        return Err(Error::Integrity(
            "archive fields differ from the publication receipt",
        ));
    }
    Ok(())
}

fn load(tx: &mut Session<'_>, id: i64, name: &OsStr, bytes: &[u8]) -> Result<(), Error> {
    let mut sequence = 0i64;
    match tx {
        #[cfg(feature = "sqlite")]
        Session::Sqlite(db) => {
            use rusqlite::types::ToSql;
            let mut inserts = Vec::with_capacity(9);
            for (tag, columns) in COLUMNS.iter().enumerate() {
                let params = ",?".repeat(columns.split(',').count());
                inserts.push(db.prepare(&format!(
                    "INSERT INTO r{tag:02}(attempt_id,record_no,{columns}) VALUES (?,?{params})"
                ))?);
            }
            archive::inspect_snapshot(name, bytes, &mut |record| {
                sequence += 1;
                let fields: Vec<_> = record.fields()[1..]
                    .iter()
                    .map(|&v| (!v.is_empty()).then_some(v))
                    .collect();
                let args = [&id as &dyn ToSql, &sequence]
                    .into_iter()
                    .chain(fields.iter().map(|v| v as &dyn ToSql));
                inserts[record.kind() as usize]
                    .execute(rusqlite::params_from_iter(args))
                    .map_err(std::io::Error::other)?;
                Ok(())
            })?;
        }
        #[cfg(feature = "postgres")]
        Session::Postgres(db) => {
            // One bounded buffer per family keeps COPY efficient even if the
            // archive interleaves types. CSV distinguishes NULL and quoted text.
            let mut buffers: [Vec<u8>; 9] = std::array::from_fn(|_| Vec::new());
            let mut flush = |tag: usize, buffer: &mut Vec<u8>| -> Result<(), Error> {
                if buffer.is_empty() {
                    return Ok(());
                }
                let sql = format!(
                    "COPY r{tag:02}(attempt_id,record_no,{}) FROM STDIN WITH (FORMAT csv)",
                    COLUMNS[tag]
                );
                let mut copy = db.copy_in(&sql)?;
                copy.write_all(buffer)?;
                copy.finish()?;
                buffer.clear();
                Ok(())
            };
            archive::inspect_snapshot(name, bytes, &mut |record| {
                sequence += 1;
                let tag = record.kind() as usize;
                let buffer = &mut buffers[tag];
                write!(buffer, "{id},{sequence}")?;
                for value in &record.fields()[1..] {
                    buffer.push(b',');
                    if !value.is_empty() {
                        buffer.push(b'"');
                        for &b in value.as_bytes() {
                            if b == b'"' {
                                buffer.push(b);
                            }
                            buffer.push(b);
                        }
                        buffer.push(b'"');
                    }
                }
                buffer.push(b'\n');
                if buffer.len() >= 1024 * 1024 {
                    flush(tag, buffer).map_err(std::io::Error::other)?;
                }
                Ok(())
            })?;
            for (tag, buffer) in buffers.iter_mut().enumerate() {
                flush(tag, buffer)?;
            }
        }
    }
    Ok(())
}

pub(super) fn verify_stored(
    tx: &mut Session<'_>,
    id: i64,
    reference: Option<&Comparison>,
) -> Result<(), Error> {
    let mut encoded = Vec::new();
    for (tag, columns) in COLUMNS.iter().enumerate() {
        let mut hash = Sha256::new();
        let mut count = 0u64;
        let sql = format!(
            "SELECT CAST(record_no AS TEXT),{columns} FROM r{tag:02} AS src WHERE attempt_id=CAST($1 AS BIGINT) ORDER BY src.record_no"
        );
        tx.scan(&sql, &[id.to_string()], |values| {
            let (number, fields) = values.split_first().ok_or(Error::Invalid)?;
            if fields.contains(&Some("")) {
                return Err(Error::Invalid);
            }
            encoded.clear();
            write!(encoded, "{}:", number.ok_or(Error::Invalid)?)?;
            verification::encode_fields(&mut encoded, fields.iter().map(|v| v.unwrap_or_default()));
            encoded.push(b'\n');
            hash.update(&encoded);
            count += 1;
            Ok(())
        })?;
        let result = Sha256Digest(hash.finalize().into());
        let args = [
            id.to_string(),
            tag.to_string(),
            count.to_string(),
            result.to_string(),
        ];
        if let Some(reference)=reference {
            if count!=reference.counts[tag] || result.0!=reference.hashes[tag] {return Err(Error::Integrity("source and stored fields differ"));}
            tx.execute("INSERT INTO fingerprints VALUES(CAST($1 AS BIGINT),CAST($2 AS INTEGER),CAST($3 AS BIGINT),$4)",&args)?;
        } else if tx.rows::<1>("SELECT sha256 FROM fingerprints WHERE attempt_id=CAST($1 AS BIGINT) AND family=CAST($2 AS INTEGER) AND records=CAST($3 AS BIGINT) AND sha256=$4",&args,1)?.is_empty() {
            return Err(Error::Integrity("stored fields differ from the publication receipt"));
        }
    }
    Ok(())
}
