use super::{DbError, Owner, diagnostic, scalar};
use odbc_api::IntoParameter;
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
];
pub(super) const VERSION: i32 = FILES.len() as i32;

impl Owner {
    /// Each migration and its checksum share one transaction. On any error the
    /// connection is discarded after rollback, including uncertain commit outcomes.
    pub fn migrate(self) -> Result<(), DbError> {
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
                    if record.state.as_str() == "42704" && record.native_error == -204 =>
                {
                    db.execute("CREATE TABLE chaddr.schema_migration (version INTEGER NOT NULL PRIMARY KEY, sha256 CHAR(64) NOT NULL, applied_at TIMESTAMP NOT NULL DEFAULT CURRENT TIMESTAMP)", (), Some(60)).map_err(diagnostic)?;
                }
                Err(e) => return Err(diagnostic(e)),
            }
            db.commit().map_err(diagnostic)?;
            for (index, (name, sql)) in FILES.iter().enumerate() {
                db.execute(
                    "LOCK TABLE chaddr.schema_migration IN EXCLUSIVE MODE",
                    (),
                    Some(60),
                )
                .map_err(diagnostic)?;
                let version = index as i32 + 1;
                let expected: String = Sha256::digest(sql.as_bytes())
                    .iter()
                    .map(|byte| format!("{byte:02x}"))
                    .collect();
                let unknown = scalar(db.execute("SELECT TRIM(CHAR(COUNT(*))) FROM chaddr.schema_migration WHERE version<1 OR version>?", &VERSION, Some(15)).map_err(diagnostic)?)?;
                if unknown != "0" {
                    return Err("database contains an unsupported schema migration".into());
                }
                let applied = scalar(db.execute("SELECT COALESCE(MAX(sha256),'ABSENT') FROM chaddr.schema_migration WHERE version=?", &version, Some(15)).map_err(diagnostic)?)?;
                match applied.as_str() {
                    "ABSENT" => {
                        for statement in sql
                            .split_terminator('@')
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                        {
                            db.execute(statement, (), Some(1800)).map_err(diagnostic)?;
                        }
                        db.execute(
                            "INSERT INTO chaddr.schema_migration(version,sha256) VALUES (?,?)",
                            (&version, &expected.as_str().into_parameter()),
                            Some(60),
                        )
                        .map_err(diagnostic)?;
                    }
                    checksum if checksum == expected => (),
                    _ => return Err("migration checksum mismatch".into()),
                }
                db.commit().map_err(diagnostic)?;
                println!("Verified migration {name}");
            }
            Ok(())
        })();
        if result.is_err() {
            db.rollback().map_err(diagnostic)?;
        }
        result
    }
}
