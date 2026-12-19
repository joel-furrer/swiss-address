use super::{DbError, Owner, diagnostic, scalar};
use odbc_api::{Connection, Cursor, IntoParameter};
use sha2::{Digest, Sha256};

macro_rules! migration {
    ($name:literal) => {
        (
            $name,
            include_str!(concat!("../../../db/migrations/", $name, ".sql")),
        )
    };
}
const FILES: &[(&str, &str)] = &[
    migration!("001_directory"),
    migration!("002_publication"),
    migration!("003_source_validation"),
    migration!("004_input_provenance"),
    migration!("005_edition_lifecycle"),
    migration!("006_routing_observations"),
    migration!("007_reader_manifest"),
    migration!("008_directory_integrity"),
    migration!("009_verified_publication"),
    migration!("010_verified_edition_management"),
];
pub(super) const VERSION: i32 = FILES.len() as i32;

// The reader and migrator compare against the exact same embedded files.
static HASHES: std::sync::LazyLock<Vec<String>> = std::sync::LazyLock::new(|| {
    FILES
        .iter()
        .map(|(_, sql)| {
            Sha256::digest(sql.as_bytes())
                .iter()
                .map(|byte| format!("{byte:02x}"))
                .collect()
        })
        .collect()
});

pub(super) fn matches_manifest(rows: &[[String; 2]], version: usize) -> bool {
    rows.len() == version
        && version <= HASHES.len()
        && rows
            .iter()
            .enumerate()
            .all(|(i, row)| row[0] == (i + 1).to_string() && row[1] == HASHES[i])
}

/// Return the length of a verified contiguous prefix. Read at most one
/// unexpected row, including on a corrupt or future database.
pub(super) fn verified_prefix(
    db: &Connection<'_>,
    projection: bool,
    seconds: usize,
) -> Result<usize, DbError> {
    let table = if projection {
        "reader_manifest"
    } else {
        "schema_migration"
    };
    let sql = format!(
        "SELECT TRIM(CHAR(version)),sha256 FROM chaddr.{table} ORDER BY version FETCH FIRST {} ROWS ONLY WITH RR",
        FILES.len() + 1
    );
    let mut cursor = db
        .execute(&sql, (), Some(seconds))
        .map_err(diagnostic)?
        .ok_or("missing migration ledger cursor")?;
    let mut rows = Vec::new();
    while let Some(mut row) = cursor.next_row().map_err(diagnostic)? {
        let mut fields = [String::new(), String::new()];
        for (column, field) in fields.iter_mut().enumerate() {
            let mut buf = super::text_output::<80>();
            row.get_data(column as u16 + 1, &mut buf)
                .map_err(diagnostic)?;
            if !buf.is_complete() {
                return Err("invalid migration ledger field length".into());
            }
            *field = std::str::from_utf8(buf.as_bytes().ok_or("unexpected NULL migration field")?)
                .map_err(|_| "invalid migration ledger encoding")?
                .to_owned();
        }
        rows.push(fields);
    }
    if !matches_manifest(&rows, rows.len()) {
        return Err(
            "incompatible migration ledger: unexpected version, gap or checksum mismatch".into(),
        );
    }
    Ok(rows.len())
}

// Db2 CLI can report its native undefined-name state or the ODBC table-not-found state.
pub(super) fn missing_ledger(sqlstate: &str, native_error: i32) -> bool {
    native_error == -204 && matches!(sqlstate, "42S02" | "42704")
}

// A deliberately small SQL dialect for reviewed files. Single-line quoted
// strings and -- comments are allowed. Only a bare end-of-line @ terminates.
fn statements(sql: &str) -> Result<Vec<&str>, DbError> {
    let mut result = Vec::new();
    let mut start = 0;
    let mut offset = 0;
    let mut content = false;
    for line in sql.split_inclusive('\n') {
        let mut quote = None;
        let mut chars = line.char_indices().peekable();
        while let Some((index, c)) = chars.next() {
            if c == '@' {
                if !content || quote.is_some() || !line[index + 1..].trim().is_empty() {
                    return Err("invalid migration delimiter".into());
                }
                result.push(sql[start..offset + index].trim());
                start = offset + index + 1;
                content = false;
                break;
            }
            if let Some(q) = quote {
                if c == q && chars.next_if(|&(_, next)| next == q).is_none() {
                    quote = None;
                }
            } else if line[index..].starts_with("--") {
                if line[index..].contains('@') {
                    return Err("migration delimiter inside comment".into());
                }
                break;
            } else if line[index..].starts_with("/*") {
                return Err("use line comments in migration scripts".into());
            } else if !c.is_whitespace() {
                content = true;
                if matches!(c, '\'' | '"') {
                    quote = Some(c);
                }
            }
        }
        if quote.is_some() {
            return Err("unterminated migration string".into());
        }
        offset += line.len();
    }
    if result.is_empty() || content {
        return Err("missing final migration delimiter".into());
    }
    Ok(result)
}

/// Only the owner can write this reference. Check it independently on reapply.
fn verify_seal(db: &Connection<'_>, version: i32) -> Result<(), DbError> {
    if scalar(
        db.execute(
            "SELECT TRIM(CHAR(matched)) FROM chaddr.compatible_schema",
            (),
            Some(30),
        )
        .map_err(diagnostic)?,
    )? != version.to_string()
        || scalar(
            db.execute(
                "SELECT TRIM(CHAR(COUNT(*))) FROM chaddr.publication_status",
                (),
                Some(30),
            )
            .map_err(diagnostic)?,
        )? != "1"
    {
        return Err("check the migration seal and publication control row".into());
    }
    Ok(())
}

impl Owner {
    /// Each migration and its checksum share one transaction. On any error the
    /// connection is discarded after rollback, including uncertain commit outcomes.
    pub fn migrate(self) -> Result<(), DbError> {
        let scripts = FILES
            .iter()
            .map(|(_, sql)| statements(sql))
            .collect::<Result<Vec<_>, _>>()?;
        let db = self.0;
        if scalar(
            db.execute(
                "SELECT OWNER FROM SYSCAT.SCHEMATA WHERE SCHEMANAME='CHADDR'",
                (),
                Some(15),
            )
            .map_err(diagnostic)?,
        )? != "CHADDRM"
        {
            return Err("expected a CHADDR schema owned by CHADDRM".into());
        }
        db.set_autocommit(false).map_err(diagnostic)?;
        let result = (|| {
            let ledger = db.execute("SELECT COUNT(*) FROM chaddr.schema_migration", (), Some(30));
            match ledger {
                Ok(cursor) => drop(cursor),
                Err(odbc_api::Error::Diagnostics { record, .. })
                    if missing_ledger(record.state.as_str(), record.native_error) =>
                {
                    db.execute("CREATE TABLE chaddr.schema_migration (version INTEGER NOT NULL PRIMARY KEY, sha256 CHAR(64) NOT NULL, applied_at TIMESTAMP NOT NULL DEFAULT CURRENT TIMESTAMP)", (), Some(60)).map_err(diagnostic)?;
                }
                Err(e) => return Err(diagnostic(e)),
            }
            loop {
                db.execute(
                    "LOCK TABLE chaddr.schema_migration IN EXCLUSIVE MODE",
                    (),
                    Some(60),
                )
                .map_err(diagnostic)?;
                let index = verified_prefix(&db, false, 30)?;
                let Some((name, _)) = FILES.get(index) else {
                    verify_seal(&db, VERSION)?;
                    db.commit().map_err(diagnostic)?;
                    break;
                };
                if index > 0 {
                    // Even a writer on another host must insert/update an attempt.
                    // Hold this guard through DDL and the ledger commit.
                    db.execute("LOCK TABLE chaddr.attempt IN EXCLUSIVE MODE", (), Some(60))
                        .map_err(diagnostic)?;
                    if scalar(db.execute("SELECT TRIM(CHAR(COUNT_BIG(*))) FROM chaddr.attempt WHERE state='STAGING'", (), Some(30)).map_err(diagnostic)?)? != "0" {
                        return Err("unfinished import: reconcile the writer receipt before migrating".into());
                    }
                }
                if index >= 5
                    && scalar(
                        db.execute(
                            "SELECT TRIM(CHAR(COUNT(*))) FROM chaddr.bulk_lease WITH RR",
                            (),
                            Some(30),
                        )
                        .map_err(diagnostic)?,
                    )? != "0"
                {
                    return Err("reconcile the outstanding import lease before migration".into());
                }
                if index >= 8 {
                    verify_seal(&db, index as i32)?;
                }
                let version = index as i32 + 1;
                for statement in &scripts[index] {
                    db.execute(statement, (), Some(1800)).map_err(diagnostic)?;
                }
                db.execute(
                    "INSERT INTO chaddr.schema_migration(version,sha256) VALUES (?,?)",
                    (&version, &HASHES[index].as_str().into_parameter()),
                    Some(60),
                )
                .map_err(diagnostic)?;
                if version == 8 {
                    for (i, hash) in HASHES[..8].iter().enumerate() {
                        let number = i as i32 + 1;
                        db.execute(
                            "INSERT INTO chaddr.expected_migration(version,sha256) VALUES (?,?)",
                            (&number, &hash.as_str().into_parameter()),
                            Some(30),
                        )
                        .map_err(diagnostic)?;
                    }
                    verify_seal(&db, version)?;
                } else if version >= 9 {
                    let insert = match version {
                        9 => {
                            "INSERT INTO chaddr.verification_migration(version,sha256) VALUES (?,?)"
                        }
                        10 => {
                            "INSERT INTO chaddr.management_migration(version,sha256) VALUES (?,?)"
                        }
                        _ => return Err("missing migration seal statement".into()),
                    };
                    db.execute(
                        insert,
                        (&version, &HASHES[index].as_str().into_parameter()),
                        Some(30),
                    )
                    .map_err(diagnostic)?;
                    verify_seal(&db, version)?;
                }
                db.commit().map_err(|_| DbError::Invalid("migration commit outcome unknown; reconnect and verify the ledger before retrying"))?;
                println!("Verified migration {name}");
            }
            Ok(())
        })();
        if result.is_err() {
            db.rollback().map_err(|_| DbError::Invalid("migration transaction could not be reconciled; verify the ledger on a new connection"))?;
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::{FILES, HASHES, matches_manifest, missing_ledger, statements};

    #[test]
    fn migration_files_are_ordered_and_have_unambiguous_delimiters() {
        for (index, (name, sql)) in FILES.iter().enumerate() {
            assert!(name.starts_with(&format!("{:03}_", index + 1)));
            assert!(statements(sql).is_ok(), "{name}");
        }
        assert_eq!(
            statements("BEGIN ATOMIC\n VALUES 'a'';b';\nEND@\nVALUES 2@")
                .map(|v| v.len())
                .ok(),
            Some(2)
        );
        for invalid in [
            "",
            "VALUES 1",
            "VALUES 1@@",
            "VALUES 1@\n@",
            "-- comment @\nVALUES 2@",
            "VALUES '@'@",
            "VALUES 'a''@'@",
            "VALUES 'abc@",
            "/* @ */ VALUES 1@",
            "VALUES 1@ VALUES 2@",
        ] {
            assert!(statements(invalid).is_err(), "{invalid}");
        }
    }

    #[test]
    fn verifies_every_version_and_hash_for_each_supported_manifest() {
        for version in 6..=FILES.len() {
            let rows: Vec<_> = HASHES
                .iter()
                .take(version)
                .enumerate()
                .map(|(i, h)| [(i + 1).to_string(), h.clone()])
                .collect();
            assert!(matches_manifest(&rows, version));
            assert!(!matches_manifest(&[], version));
            for index in 0..version {
                let mut changed = rows.clone();
                changed[index][1] = "0".repeat(64);
                assert!(!matches_manifest(&changed, version));
                changed.remove(index);
                assert!(!matches_manifest(&changed, version));
            }
            let mut future = rows.clone();
            future.push([(version + 1).to_string(), "0".repeat(64)]);
            assert!(!matches_manifest(&future, version));
            let mut duplicate = rows.clone();
            duplicate[1] = duplicate[0].clone();
            assert!(!matches_manifest(&duplicate, version));
        }
    }

    #[test]
    fn only_an_undefined_ledger_allows_bootstrap() {
        assert!(missing_ledger("42S02", -204));
        assert!(missing_ledger("42704", -204));
        assert!(!missing_ledger("42501", -551));
        assert!(!missing_ledger("42S02", -551));
        assert!(!missing_ledger("08001", -204));
    }
}
