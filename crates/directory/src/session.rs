//! Driver lifetimes are confined to one transaction. Readers hold one snapshot
//! from manifest verification through result construction.
use crate::Error;
use std::time::Duration;
use swiss_address_config::{Backend, Config};

pub(crate) enum Connection {
    #[cfg(feature = "sqlite")]
    Sqlite(rusqlite::Connection),
    #[cfg(feature = "postgres")]
    Postgres(postgres::Client),
}

pub(crate) enum Session<'a> {
    #[cfg(feature = "sqlite")]
    Sqlite(rusqlite::Transaction<'a>),
    #[cfg(feature = "postgres")]
    Postgres(postgres::Transaction<'a>),
}

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Access {
    Read,
    Verify,
    Write,
    Migrate,
}

impl Connection {
    pub fn open(config: &Config, access: Access) -> Result<Self, Error> {
        match &config.backend {
            #[cfg(feature = "sqlite")]
            Backend::Sqlite(path) => {
                use rusqlite::{OpenFlags as Flags, functions::FunctionFlags};
                use std::fs;
                use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
                let parent = path.parent().ok_or(Error::Permissions)?;
                let directory = fs::symlink_metadata(parent)?;
                if !directory.is_dir()
                    || directory.mode() & 0o022 != 0
                    || fs::canonicalize(parent)? != parent
                {
                    return Err(Error::Permissions);
                }
                if access == Access::Migrate {
                    match fs::OpenOptions::new()
                        .write(true)
                        .create_new(true)
                        .mode(0o600)
                        .open(path)
                    {
                        Ok(_) => (),
                        Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => (),
                        Err(error) => return Err(error.into()),
                    }
                }
                let metadata = fs::symlink_metadata(path)?;
                if !metadata.is_file() || metadata.nlink() != 1 || metadata.mode() & 0o077 != 0 {
                    return Err(Error::Permissions);
                }
                let flags = if matches!(access, Access::Read | Access::Verify) {
                    Flags::SQLITE_OPEN_READ_ONLY
                } else {
                    Flags::SQLITE_OPEN_READ_WRITE
                };
                let mut db = rusqlite::Connection::open_with_flags(
                    path,
                    flags | Flags::SQLITE_OPEN_NOFOLLOW,
                )?;
                db.busy_timeout(Duration::from_secs(config.query_seconds as u64))?;
                db.execute_batch(
                    "PRAGMA trusted_schema=OFF; PRAGMA foreign_keys=ON; PRAGMA synchronous=FULL;",
                )?;
                if access == Access::Migrate {
                    // WAL persists even if a subsequent migration rolls back.
                    // A table name alone does not establish store ownership.
                    let occupied: bool = db.query_row(
                        "SELECT EXISTS (SELECT 1 FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*')",
                        [],
                        |row| row.get(0),
                    )?;
                    if occupied {
                        let mut probe = Session::Sqlite(db.transaction()?);
                        super::checked_prefix(&mut probe)?;
                    }
                }
                let pragma = if access == Access::Migrate {
                    "PRAGMA journal_mode=WAL"
                } else {
                    "PRAGMA journal_mode"
                };
                let journal: String = db.query_row(pragma, [], |row| row.get(0))?;
                if journal != "wal" {
                    return Err(Error::Schema);
                }
                db.create_scalar_function(
                    "upper",
                    1,
                    FunctionFlags::SQLITE_UTF8 | FunctionFlags::SQLITE_DETERMINISTIC,
                    |ctx| Ok(ctx.get::<Option<String>>(0)?.map(|s| s.to_uppercase())),
                )?;
                Ok(Self::Sqlite(db))
            }
            #[cfg(feature = "postgres")]
            Backend::Postgres { host, port } => {
                use postgres::config::SslMode;
                let mut options = postgres::Config::new();
                options
                    .host(host)
                    .port(*port)
                    .user(&config.reader)
                    .dbname(&config.database)
                    .connect_timeout(Duration::from_secs(config.login_seconds.into()))
                    .application_name("swiss-address");
                if let Some(password) = &config.password {
                    options.password(password);
                }
                let mut db = if host.starts_with('/') {
                    options
                        .ssl_mode(SslMode::Disable)
                        .connect(postgres::NoTls)?
                } else {
                    let connector = native_tls::TlsConnector::new().map_err(Error::Tls)?;
                    options
                        .ssl_mode(SslMode::Require)
                        .connect(postgres_native_tls::MakeTlsConnector::new(connector))?
                };
                // Never resolve functions or relations in a user-controlled public schema.
                db.batch_execute(
                    "SET search_path=swiss_address,pg_temp; SET synchronous_commit=on;",
                )?;
                let row = db.query_one("SELECT current_database()::text, session_user::text, pg_encoding_to_char(encoding)::text,datcollate,datctype,datlocprovider::text, current_user::text FROM pg_catalog.pg_database WHERE datname=current_database()", &[])?;
                if row.try_get::<_, &str>(0)? != config.database
                    || row.try_get::<_, &str>(1)? != config.reader
                    || row.try_get::<_, &str>(6)? != config.reader
                    || row.try_get::<_, &str>(2)? != "UTF8"
                    || row.try_get::<_, &str>(5)? != "c"
                    || ![row.try_get::<_, &str>(3)?, row.try_get::<_, &str>(4)?]
                        .iter()
                        .all(|name| matches!(*name, "C.UTF-8" | "C.utf8"))
                {
                    return Err(Error::Integrity(
                        "PostgreSQL requires the configured identity, UTF8 encoding and libc C.UTF-8 locale",
                    ));
                }
                let seconds = if access == Access::Read {
                    config.query_seconds
                } else {
                    1800
                };
                db.batch_execute(&format!(
                    "SET statement_timeout='{seconds}s'; SET lock_timeout='{}s'",
                    config.query_seconds
                ))?;
                Ok(Self::Postgres(db))
            }
            _ => Err(Error::Unsupported),
        }
    }

    pub fn begin(&mut self, access: Access) -> Result<Session<'_>, Error> {
        match self {
            #[cfg(feature = "sqlite")]
            Self::Sqlite(db) => {
                use rusqlite::TransactionBehavior;
                Ok(Session::Sqlite(db.transaction_with_behavior(
                    if matches!(access, Access::Read | Access::Verify) {
                        TransactionBehavior::Deferred
                    } else {
                        TransactionBehavior::Immediate
                    },
                )?))
            }
            #[cfg(feature = "postgres")]
            Self::Postgres(db) => {
                if matches!(access, Access::Read | Access::Verify) {
                    let tx = db
                        .build_transaction()
                        .isolation_level(postgres::IsolationLevel::RepeatableRead)
                        .read_only(true)
                        .start()?;
                    Ok(Session::Postgres(tx))
                } else {
                    // READ COMMITTED takes its next snapshot *after* waiting for
                    // the preceding publisher. No row changes before this lock.
                    let mut tx = db
                        .build_transaction()
                        .isolation_level(postgres::IsolationLevel::ReadCommitted)
                        .start()?;
                    tx.batch_execute("SELECT pg_advisory_xact_lock(1937205619, 1)")?;
                    if access == Access::Migrate {
                        tx.batch_execute("CREATE SCHEMA IF NOT EXISTS swiss_address")?;
                    }
                    Ok(Session::Postgres(tx))
                }
            }
        }
    }
}

impl Session<'_> {
    pub fn commit(self) -> Result<(), Error> {
        match self {
            #[cfg(feature = "sqlite")]
            Self::Sqlite(tx) => tx.commit()?,
            #[cfg(feature = "postgres")]
            Self::Postgres(tx) => tx.commit()?,
        }
        Ok(())
    }

    pub fn batch(&mut self, sql: &str) -> Result<(), Error> {
        match self {
            #[cfg(feature = "sqlite")]
            Self::Sqlite(tx) => tx.execute_batch(sql)?,
            #[cfg(feature = "postgres")]
            Self::Postgres(tx) => tx.batch_execute(sql)?,
        }
        Ok(())
    }

    pub fn execute(&mut self, sql: &str, args: &[String]) -> Result<u64, Error> {
        match self {
            #[cfg(feature = "sqlite")]
            Self::Sqlite(tx) => Ok(tx.execute(sql, rusqlite::params_from_iter(args))? as u64),
            #[cfg(feature = "postgres")]
            Self::Postgres(tx) => {
                let stmt = tx.prepare_typed(sql, &vec![postgres::types::Type::TEXT; args.len()])?;
                let values: Vec<&(dyn postgres::types::ToSql + Sync)> =
                    args.iter().map(|v| v as _).collect();
                Ok(tx.execute(&stmt, &values)?)
            }
        }
    }

    // All directory projections explicitly cast numbers to lexical fields.
    // Iterate on the wire so verification never buffers an edition in memory.
    pub fn scan(
        &mut self,
        sql: &str,
        args: &[String],
        mut visit: impl FnMut(&[Option<&str>]) -> Result<(), Error>,
    ) -> Result<(), Error> {
        match self {
            #[cfg(feature = "sqlite")]
            Self::Sqlite(tx) => {
                let mut statement = tx.prepare(sql)?;
                let width = statement.column_count();
                let mut rows = statement.query(rusqlite::params_from_iter(args))?;
                while let Some(row) = rows.next()? {
                    let values = (0..width)
                        .map(|i| match row.get_ref(i)? {
                            rusqlite::types::ValueRef::Null => Ok(None),
                            rusqlite::types::ValueRef::Text(bytes) => Ok(Some(
                                std::str::from_utf8(bytes).map_err(|_| Error::Invalid)?,
                            )),
                            _ => Err(Error::Invalid),
                        })
                        .collect::<Result<Vec<_>, Error>>()?;
                    visit(&values)?;
                }
            }
            #[cfg(feature = "postgres")]
            Self::Postgres(tx) => {
                use postgres::fallible_iterator::FallibleIterator;
                let stmt = tx.prepare_typed(sql, &vec![postgres::types::Type::TEXT; args.len()])?;
                let mut rows = tx.query_raw(&stmt, args.iter())?;
                while let Some(row) = rows.next()? {
                    let values = (0..row.len())
                        .map(|i| row.try_get(i))
                        .collect::<Result<Vec<Option<&str>>, _>>()?;
                    visit(&values)?;
                }
            }
        }
        Ok(())
    }

    pub fn rows<const N: usize>(
        &mut self,
        sql: &str,
        args: &[String],
        limit: usize,
    ) -> Result<Vec<[String; N]>, Error> {
        let mut rows = Vec::new();
        self.scan(sql, args, |values| {
            if rows.len() == limit || values.len() != N {
                return Err(Error::Invalid);
            }
            let mut row = std::array::from_fn(|_| String::new());
            for (field, value) in row.iter_mut().zip(values) {
                *field = value.ok_or(Error::Invalid)?.to_owned();
            }
            rows.push(row);
            Ok(())
        })?;
        Ok(rows)
    }
}
