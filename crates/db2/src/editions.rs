//! Owner-only maintenance of validated editions. Each cleanup statement commits one batch.
use super::{DbError, diagnostic, scalar};
use odbc_api::{Connection, Cursor, IntoParameter, parameter::VarCharArray};
use serde_json::{Map, Value, json};

fn digest(value: &str) -> Result<&str, DbError> {
    if value.len() == 64
        && value
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    {
        Ok(value)
    } else {
        Err("expected a lowercase archive SHA-256 digest".into())
    }
}

fn list(db: &Connection<'_>, after: i64) -> Result<(), DbError> {
    let sql = "SELECT TRIM(CHAR(a.attempt_id)),a.archive_sha256,a.effective_date,a.state,\
        VARCHAR(a.created_at),VARCHAR(a.published_at),VARCHAR(a.retired_at),s.source_name,\
        a.importer_version,TRIM(CHAR(a.import_schema)),TRIM(CHAR(a.expected_rows)),\
        CASE WHEN p.edition_id=a.attempt_id THEN 'yes' ELSE 'no' END,TRIM(CHAR(obs.occurrences)) \
        FROM chaddr.attempt a CROSS JOIN chaddr.publication p LEFT JOIN chaddr.input_source s \
        ON s.attempt_id=a.attempt_id LEFT JOIN chaddr.audit obs ON obs.attempt_id=a.attempt_id AND obs.rule='ROUTE_APLZ_DIFFERENT' WHERE a.attempt_id>? ORDER BY a.attempt_id FETCH FIRST 101 ROWS ONLY";
    let mut cursor = db
        .execute(sql, &after, Some(15))
        .map_err(diagnostic)?
        .ok_or("missing catalog")?;
    let mut rows = Vec::new();
    while let Some(mut row) = cursor.next_row().map_err(diagnostic)? {
        let mut info = Map::new();
        for (col, name) in [
            "attempt",
            "sha256",
            "effective_date",
            "state",
            "created_at",
            "published_at",
            "retired_at",
            "source_name",
            "importer_version",
            "schema_version",
            "record_count",
            "active",
            "route_aplz_different",
        ]
        .iter()
        .enumerate()
        {
            let mut value = VarCharArray::<2048>::default();
            row.get_data(col as u16 + 1, &mut value)
                .map_err(diagnostic)?;
            if !value.is_complete() {
                return Err("edition metadata exceeded its schema limit".into());
            }
            let text = value
                .as_bytes()
                .map(std::str::from_utf8)
                .transpose()
                .map_err(|_| "invalid UTF-8 metadata")?;
            info.insert(
                name.to_string(),
                text.map(|s| Value::from(s.trim_end()))
                    .unwrap_or(Value::Null),
            );
        }
        rows.push(info);
    }
    let more = rows.len() > 100;
    rows.truncate(100);
    println!("{}", json!({"editions":rows,"more":more}));
    Ok(())
}

fn prune_status(db: &Connection<'_>, target: &str) -> Result<String, DbError> {
    let sql = "SELECT CASE WHEN a.retired_at IS NOT NULL THEN 'RETIRED' \
        WHEN p.edition_id=a.attempt_id THEN 'ACTIVE' WHEN a.attempt_id=(SELECT previous_id \
        FROM chaddr.edition_change ORDER BY change_id DESC FETCH FIRST 1 ROW ONLY) THEN 'PREVIOUS' \
        ELSE 'ELIGIBLE' END FROM chaddr.attempt a CROSS JOIN chaddr.publication p WHERE a.published_digest=?";
    scalar(
        db.execute(sql, &target.into_parameter(), Some(15))
            .map_err(diagnostic)?,
    )
}

fn change(db: &Connection<'_>, action: &str, target: &str, expected: &str) -> Result<(), DbError> {
    db.execute(
        "CALL chaddr.manage_edition(?,?,?)",
        (
            &action.into_parameter(),
            &target.into_parameter(),
            &digest(expected)?.into_parameter(),
        ),
        Some(30),
    )
    .map_err(diagnostic)?;
    Ok(())
}

fn reclaim(db: &Connection<'_>, target: &str) -> Result<(), DbError> {
    // A committed retirement is irreversible. Retries resume against remaining rows.
    // The fixed table list and typed parameter keep operator input out of SQL.
    for tag in (0..9).rev() {
        let sql = format!(
            "DELETE FROM chaddr.r{tag:02} WHERE attempt_id=(SELECT attempt_id FROM chaddr.attempt WHERE published_digest=? AND retired_at IS NOT NULL) FETCH FIRST 5000 ROWS ONLY"
        );
        let mut statement = db.prepare(&sql).map_err(diagnostic)?;
        statement.set_query_timeout_sec(60).map_err(diagnostic)?;
        loop {
            statement
                .execute(&target.into_parameter())
                .map_err(diagnostic)?;
            match statement.row_count().map_err(diagnostic)? {
                Some(0) => break,
                Some(n) if n <= 5000 => (),
                _ => return Err("unexpected batch delete count; inspect and resume pruning".into()),
            }
        }
    }
    Ok(())
}

pub enum EditionAction<'a> {
    List(i64),
    Activate {
        target: &'a str,
        expected: &'a str,
    },
    Prune {
        target: &'a str,
        expected: Option<&'a str>,
    },
}

pub(super) fn run(db: &Connection<'_>, action: EditionAction<'_>) -> Result<(), DbError> {
    match action {
        EditionAction::List(after) if after >= 0 => list(db, after),
        EditionAction::List(_) => Err("invalid pagination cursor".into()),
        EditionAction::Activate { target, expected } => {
            change(db, "ACTIVATE", digest(target)?, expected)?;
            println!(
                "{}",
                json!({"action":"activate","sha256":target,"complete":true})
            );
            Ok(())
        }
        EditionAction::Prune {
            target,
            expected: None,
        } => {
            let status = prune_status(db, digest(target)?)?;
            println!(
                "{}",
                json!({"sha256":target,"status":status,"dry_run":true})
            );
            Ok(())
        }
        EditionAction::Prune {
            target,
            expected: Some(expected),
        } => {
            change(db, "RETIRE", digest(target)?, expected)?;
            reclaim(db, target)?;
            println!(
                "{}",
                json!({"action":"prune","sha256":target,"complete":true})
            );
            Ok(())
        }
    }
}
