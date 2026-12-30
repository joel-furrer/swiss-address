//! Native storage for open-source deployments. The public surface consists
//! of snapshot reads, schema installation, import and guarded maintenance.
#![cfg(any(feature = "sqlite", feature = "postgres"))]

mod editions;
mod ingest;
mod queries;
mod schema;
mod session;

pub use editions::{activate, list, prune, verify};
pub use ingest::import;
use serde_json::{Value, json};
use session::{Access, Connection, Session};
use sha2::{Digest, Sha256};
use swiss_address_config::Config;
use swiss_address_protocol::{Filters, Operation, response::Edition};

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("selected backend is not included in this package")]
    Unsupported,
    #[error(
        "SQLite requires a private regular file (0600) in a directory without group or other write access"
    )]
    Permissions,
    #[error("invalid or missing directory migration ledger, schema or journal mode")]
    Schema,
    #[error(
        "this development store predates publication receipts. Rebuild a fresh store from the authorized original ZIPs and verify it before switching readers"
    )]
    Unsealed,
    #[error("unexpected directory result")]
    Invalid,
    #[error("no published directory is available")]
    Unavailable,
    #[error("this edition is unavailable")]
    Edition,
    #[error("directory check failed: {0}")]
    Integrity(&'static str),
    #[error("active edition or generation changed, inspect the catalogue again")]
    Conflict,
    #[error("could not access the directory or its input: {0}")]
    Io(#[from] std::io::Error),
    #[error(transparent)]
    Archive(#[from] swiss_address::archive::ArchiveError),
    #[cfg(feature = "sqlite")]
    #[error("SQLite operation failed: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[cfg(feature = "postgres")]
    #[error(
        "PostgreSQL operation failed ({0}). Check connectivity, grants, schema and input integrity."
    )]
    Postgres(#[from] postgres::Error),
    #[cfg(feature = "postgres")]
    #[error("could not initialize PostgreSQL TLS")]
    Tls(#[source] native_tls::Error),
}

const MIGRATIONS: &[&[&str]] = &[
    &[
        include_str!("001_editions.sql"),
        schema::SOURCE_SCHEMA,
        include_str!("001_available.sql"),
    ],
    &[include_str!("002_directory_index.sql")],
    &[include_str!("003_publication_receipts.sql")],
];

fn checksum(parts: &[&str]) -> String {
    let mut hash = Sha256::new();
    for part in parts {
        hash.update(part.as_bytes());
    }
    swiss_address::archive::Sha256Digest(hash.finalize().into()).to_string()
}

fn installed(tx: &mut Session<'_>) -> Result<usize, Error> {
    let rows = tx.rows::<2>(
        "SELECT CAST(version AS TEXT),sha256 FROM directory_migrations m ORDER BY m.version",
        &[],
        MIGRATIONS.len() + 1,
    )?;
    if rows.is_empty()
        || rows.len() > MIGRATIONS.len()
        || rows
            .iter()
            .zip(MIGRATIONS)
            .enumerate()
            .any(|(i, ([version, hash], parts))| {
                *version != (i + 1).to_string() || *hash != checksum(parts)
            })
    {
        return Err(Error::Schema);
    }
    Ok(rows.len())
}

fn manifest(tx: &mut Session<'_>) -> Result<(), Error> {
    if installed(tx)? != MIGRATIONS.len() {
        return Err(Error::Schema);
    }
    Ok(())
}

pub fn migrate(config: &Config) -> Result<(), Error> {
    let mut db = Connection::open(config, Access::Migrate)?;
    apply_migrations(db.begin(Access::Migrate)?)
}

fn checked_prefix(tx: &mut Session<'_>) -> Result<usize, Error> {
    let prefix = installed(tx)?;
    // No released version used the experimental 001/002 schemas. Backfilling
    // provenance from mutable metadata alone would certify unverified bytes.
    if (1..3).contains(&prefix)
        && !tx
            .rows::<1>("SELECT 'legacy' FROM editions LIMIT 1", &[], 1)?
            .is_empty()
    {
        return Err(Error::Unsealed);
    }
    Ok(prefix)
}

fn apply_migrations(mut tx: Session<'_>) -> Result<(), Error> {
    let probe = match tx {
        #[cfg(feature = "sqlite")]
        Session::Sqlite(_) => {
            "SELECT name FROM sqlite_schema WHERE name='directory_migrations' AND type='table'"
        }
        #[cfg(feature = "postgres")]
        Session::Postgres(_) => {
            "SELECT tablename::text FROM pg_catalog.pg_tables WHERE schemaname='swiss_address' AND tablename='directory_migrations'"
        }
    };
    let prefix = if tx.rows::<1>(probe, &[], 1)?.is_empty() {
        #[cfg(feature = "postgres")]
        if matches!(tx, Session::Postgres(_))
            && !tx.rows::<1>(
                "SELECT 'occupied' FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
                 WHERE n.nspname='swiss_address' LIMIT 1",
                &[],
                1,
            )?.is_empty()
        {
            return Err(Error::Schema);
        }
        0
    } else {
        checked_prefix(&mut tx)?
    };
    for (i, parts) in MIGRATIONS.iter().enumerate().skip(prefix) {
        for sql in *parts {
            tx.batch(sql)?;
        }
        tx.execute(
            "INSERT INTO directory_migrations VALUES (CAST($1 AS INTEGER),$2)",
            &[(i + 1).to_string(), checksum(parts)],
        )?;
    }
    manifest(&mut tx)?;
    editions::check_receipts(&mut tx)?;
    tx.commit()
}

fn transaction<T>(
    config: &Config,
    access: Access,
    action: impl FnOnce(&mut Session<'_>) -> Result<T, Error>,
) -> Result<T, Error> {
    let mut db = Connection::open(config, access)?;
    let mut tx = db.begin(access)?;
    manifest(&mut tx)?;
    editions::check_receipts(&mut tx)?;
    let value = action(&mut tx)?;
    tx.commit()?;
    Ok(value)
}

pub struct Reader {
    config: Config,
    connection: Option<Connection>,
}

impl Reader {
    pub fn new(config: Config) -> Self {
        Self {
            config,
            connection: None,
        }
    }

    pub fn query(
        &mut self,
        f: &Filters,
        op: Operation,
        connected: impl FnOnce() -> std::io::Result<()>,
    ) -> Result<Value, Error> {
        let mut db = match self.connection.take() {
            Some(db) => db,
            None => Connection::open(&self.config, Access::Read)?,
        };
        connected()?;
        let mut tx = db.begin(Access::Read)?;
        manifest(&mut tx)?;
        let result = self.resolve(&mut tx, f, op);
        tx.commit()?;
        self.connection = Some(db);
        result
    }

    fn resolve(&self, tx: &mut Session<'_>, f: &Filters, op: Operation) -> Result<Value, Error> {
        let active = editions::current(tx)?;
        if op == Operation::Ready {
            return Ok(
                json!({"database":self.config.database, "ready":true, "published":active.is_some()}),
            );
        }
        // Most requests use the current edition. Reuse its checked projection
        // instead of planning and executing the same catalogue joins twice.
        let (edition, attempt) = match (&f.version, active) {
            (None, None) => return Err(Error::Unavailable),
            (version, Some(selected))
                if version.as_ref().is_none_or(|id| *id == selected.edition.id) =>
            {
                (selected.edition, selected.attempt)
            }
            (Some(digest), _) if self.config.historical_reads => {
                let [id, effective_date, code, records, attempt] = tx.rows(
                    "SELECT archive_sha256,effective_date,edition_code,CAST(expected_rows AS TEXT),CAST(attempt_id AS TEXT)
                     FROM directory_index WHERE archive_sha256=$1", std::slice::from_ref(digest),1
                )?.pop().ok_or(Error::Edition)?;
                let edition = Edition {
                    id,
                    effective_date,
                    code,
                    records: records.parse().map_err(|_| Error::Invalid)?,
                };
                (edition, attempt.parse().map_err(|_| Error::Invalid)?)
            }
            _ => return Err(Error::Edition),
        };
        if op == Operation::Edition {
            return Ok(json!(edition));
        }
        queries::lookup(tx, f, op, edition, attempt)
    }
}

#[cfg(all(test, feature = "sqlite"))]
mod migration_tests {
    use super::*;

    #[test]
    fn upgrade_empty_development_stores_but_never_invent_provenance() -> Result<(), Error> {
        for prefix in [1, 2] {
            let mut db = rusqlite::Connection::open_in_memory()?;
            db.execute_batch("PRAGMA foreign_keys=ON")?;
            for (i, parts) in MIGRATIONS.iter().take(prefix).enumerate() {
                for sql in *parts {
                    db.execute_batch(sql)?;
                }
                db.execute(
                    "INSERT INTO directory_migrations VALUES (?,?)",
                    ((i + 1).to_string(), checksum(parts)),
                )?;
            }
            db.execute(
                "INSERT INTO editions(attempt_id,archive_sha256,archive_bytes,source_name,
                 member_name,member_bytes,member_sha256,effective_date,edition_code,expected_rows,importer_version)
                 VALUES (1,?1,32,'archive.zip','member.csv',128,?2,'20440229','1',9,'dev')",
                ("a".repeat(64), "b".repeat(64)),
            )?;
            assert!(matches!(
                apply_migrations(Session::Sqlite(db.transaction()?)),
                Err(Error::Unsealed)
            ));
            assert_eq!(installed(&mut Session::Sqlite(db.transaction()?))?, prefix);
            assert_eq!(
                db.execute("DELETE FROM editions WHERE attempt_id=1", [])?,
                1
            );
            apply_migrations(Session::Sqlite(db.transaction()?))?;
            apply_migrations(Session::Sqlite(db.transaction()?))?;
            manifest(&mut Session::Sqlite(db.transaction()?))?;
        }
        Ok(())
    }
}
