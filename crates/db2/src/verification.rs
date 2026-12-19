//! CHADDRV is the only non-owner allowed to attest a successful comparison.
use super::{DbError, Source, connect, diagnostic, mutate, text_output};
use odbc_api::{Cursor, IntoParameter};
use sha2::{Digest, Sha256};

pub struct Evidence {
    pub manifest: String,
    pub receipt: String,
    pub counts: [u64; 9],
    pub hashes: [[u8; 32]; 9],
}

pub fn verify_and_publish(
    database: &str,
    id: i64,
    s: Source<'_>,
    expected: Evidence,
) -> Result<(), DbError> {
    let db = connect(database, "CHADDRV")?;
    mutate(&db, true, || {
        let start = std::time::Instant::now();
        db.execute("CALL chaddr.freeze_import()", (), Some(60))
            .map_err(diagnostic)?;
        let mut aggregate = Sha256::new();
        for tag in 0..9 {
            let sql = format!(
                "SELECT TRIM(CHAR(record_no)),encoded FROM chaddr.verify_{tag:02} WHERE attempt_id=? ORDER BY record_no"
            );
            let mut cursor = db
                .execute(&sql, &id, Some(600))
                .map_err(diagnostic)?
                .ok_or("missing verification cursor")?;
            let mut digest = Sha256::new();
            let mut count = 0u64;
            while let Some(mut row) = cursor.next_row().map_err(diagnostic)? {
                let mut position = text_output::<24>();
                let mut fields = text_output::<8192>();
                row.get_data(1, &mut position).map_err(diagnostic)?;
                row.get_data(2, &mut fields).map_err(diagnostic)?;
                if !position.is_complete() || !fields.is_complete() {
                    return Err("truncated verification record".into());
                }
                digest.update(position.as_bytes().ok_or("missing source position")?);
                digest.update(b":");
                digest.update(fields.as_bytes().ok_or("missing stored fields")?);
                digest.update(b"\n");
                count += 1;
            }
            if count != expected.counts[tag] || digest.finalize()[..] != expected.hashes[tag] {
                return Err("independent field reconciliation failed".into());
            }
            aggregate.update(expected.hashes[tag]);
        }
        let fields: String = aggregate
            .finalize()
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        let counts = expected.counts.map(|n| n.to_string()).join(",");
        println!("database_comparison_ms={}", start.elapsed().as_millis());
        let publish = std::time::Instant::now();
        db.execute(
            "CALL chaddr.publish_verified(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            (
                &id,
                &s.archive.into_parameter(),
                &s.member.into_parameter(),
                &s.member_name.into_parameter(),
                &s.date.into_parameter(),
                &s.code.into_parameter(),
                &s.count,
                &s.name.into_parameter(),
                &s.archive_bytes,
                &s.member_bytes,
                &expected.manifest.as_str().into_parameter(),
                &expected.receipt.as_str().into_parameter(),
                &fields.as_str().into_parameter(),
                &counts.as_str().into_parameter(),
            ),
            Some(1800),
        )
        .map_err(diagnostic)?;
        println!("publication_procedure_ms={}", publish.elapsed().as_millis());
        Ok(())
    })
}
