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

const SCHEMA: [&str; 3] = [
    include_str!("001_editions.sql"),
    schema::SOURCE_SCHEMA,
    include_str!("001_available.sql"),
];

fn checksum() -> String {
    let mut hash = Sha256::new();
    for part in SCHEMA {
        hash.update(part.as_bytes());
    }
    swiss_address::archive::Sha256Digest(hash.finalize().into()).to_string()
}

fn manifest(tx: &mut Session<'_>) -> Result<(), Error> {
    let rows = tx.rows::<2>(
        "SELECT CAST(version AS TEXT),sha256 FROM directory_migrations ORDER BY version",
        &[],
        2,
    )?;
    if rows != [["1".to_owned(), checksum()]] {
        return Err(Error::Schema);
    }
    Ok(())
}

pub fn migrate(config: &Config) -> Result<(), Error> {
    let mut db = Connection::open(config, Access::Migrate)?;
    let mut tx = db.begin(Access::Migrate)?;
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
    if tx.rows::<1>(probe, &[], 1)?.is_empty() {
        for part in SCHEMA {
            tx.batch(part)?;
        }
        tx.execute(
            "INSERT INTO directory_migrations VALUES (1,$1)",
            &[checksum()],
        )?;
    }
    manifest(&mut tx)?;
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
        let digest = match &f.version {
            Some(id)
                if self.config.historical_reads
                    || active.as_ref().is_some_and(|v| v.digest == *id) =>
            {
                id
            }
            Some(_) => return Err(Error::Edition),
            None => &active.as_ref().ok_or(Error::Unavailable)?.digest,
        };
        let [id, effective_date, code, records, attempt] = tx.rows(
            "SELECT archive_sha256,effective_date,edition_code,CAST(expected_rows AS TEXT),CAST(attempt_id AS TEXT)
             FROM available_editions WHERE archive_sha256=$1", std::slice::from_ref(digest),1
        )?.pop().ok_or(Error::Edition)?;
        let edition = Edition {
            id,
            effective_date,
            code,
            records: records.parse().map_err(|_| Error::Invalid)?,
        };
        if op == Operation::Edition {
            return Ok(json!(edition));
        }
        queries::lookup(
            tx,
            f,
            op,
            edition,
            attempt.parse().map_err(|_| Error::Invalid)?,
        )
    }
}
