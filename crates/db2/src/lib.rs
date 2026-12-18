//! Owner and writer operations on a single explicitly selected project database.
mod editions;
mod migrations;
pub mod reader;

pub use editions::EditionAction;
use odbc_api::{
    Connection, ConnectionOptions, Cursor, IntoParameter, environment,
    parameter::{Out, VarCharArray},
};
use thiserror::Error;

#[derive(Debug, Error)]
pub enum DbError {
    #[error("could not persist import receipt: {0}")]
    Receipt(#[source] std::io::Error),
    #[error("{function}: SQLSTATE {state} (native {native})")]
    Diagnostic {
        function: &'static str,
        state: String,
        native: i32,
    },
    #[error("ODBC operation failed")]
    Driver(#[source] Box<odbc_api::Error>),
    #[error("{0}")]
    Invalid(&'static str),
}

impl From<&'static str> for DbError {
    fn from(value: &'static str) -> Self {
        Self::Invalid(value)
    }
}

fn diagnostic(error: odbc_api::Error) -> DbError {
    match error {
        odbc_api::Error::Diagnostics { record, function } => DbError::Diagnostic {
            function,
            state: record.state.as_str().to_owned(),
            native: record.native_error,
        },
        e => DbError::Driver(Box::new(e)),
    }
}

// A driver built for 32-bit SQLLEN can leave the upper half of the ODBC
// length indicator untouched. A positive sentinel makes that result oversized
// and rejectable before odbc-api interprets the bytes as a nullable value.
fn text_output<const N: usize>() -> VarCharArray<N> {
    VarCharArray::from_buffer(
        [0; N],
        odbc_api::buffers::Indicator::Length(isize::MAX as usize),
    )
}

fn scalar(result: Option<impl Cursor>) -> Result<String, DbError> {
    let mut cursor = result.ok_or("missing result set")?;
    let mut value = text_output::<256>();
    cursor
        .next_row()
        .map_err(diagnostic)?
        .ok_or("expected one result row")?
        .get_data(1, &mut value)
        .map_err(diagnostic)?;
    if !value.is_complete() || cursor.next_row().map_err(diagnostic)?.is_some() {
        return Err("unexpected scalar result".into());
    }
    Ok(
        std::str::from_utf8(value.as_bytes().ok_or("unexpected NULL result")?)
            .map_err(|_| "invalid UTF-8 result")?
            .trim_end()
            .to_owned(),
    )
}

pub fn verify_target(name: &str) -> Result<(), DbError> {
    let selected = std::env::var_os("SWISS_ADDRESS_ADMIN_DATABASE");
    if name.is_empty()
        || name.len() > 8
        || !name.starts_with(|c: char| c.is_ascii_uppercase())
        || !name
            .bytes()
            .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_')
        || !selected
            .as_deref()
            .map_or(matches!(name, "CHADDR" | "CHADDRT"), |v| v == name)
    {
        return Err("expected an explicitly selected SwissAddress database".into());
    }
    Ok(())
}

fn connect(target: &str, identity: &str) -> Result<Connection<'static>, DbError> {
    verify_target(target)?;
    let db = environment()
        .map_err(diagnostic)?
        .connect(
            target,
            "",
            "",
            ConnectionOptions {
                login_timeout_sec: Some(10),
                ..Default::default()
            },
        )
        .map_err(diagnostic)?;
    if scalar(
        db.execute("VALUES CURRENT SERVER", (), Some(10))
            .map_err(diagnostic)?,
    )? != target
        || scalar(
            db.execute("VALUES SESSION_USER", (), Some(10))
                .map_err(diagnostic)?,
        )? != identity
    {
        return Err("unexpected database or authorization identity".into());
    }
    Ok(db)
}

// Never switch a failed transaction back to autocommit. All callers discard
// the connection on error and reconcile uncertain outcomes on a fresh one.
fn mutate<T>(
    db: &Connection<'_>,
    writer: bool,
    action: impl FnOnce() -> Result<T, DbError>,
) -> Result<T, DbError> {
    db.set_autocommit(false).map_err(diagnostic)?;
    let result = (|| {
        if migrations::verified_prefix(db, writer, 30)? != migrations::VERSION as usize {
            return Err("mutation requires the complete current migration manifest".into());
        }
        action()
    })();
    match result {
        Ok(value) => {
            db.commit().map_err(|_| {
                DbError::Invalid("commit outcome unknown; reconnect and verify before retrying")
            })?;
            db.set_autocommit(true).map_err(diagnostic)?;
            Ok(value)
        }
        Err(error) => {
            db.rollback().map_err(|_| {
                DbError::Invalid("rollback unconfirmed; reconcile on a fresh connection")
            })?;
            Err(error)
        }
    }
}

pub struct Owner(Connection<'static>);
impl Owner {
    pub fn connect(database: &str) -> Result<Self, DbError> {
        Ok(Self(connect(database, "CHADDRM")?))
    }
    pub fn edition(&self, action: EditionAction<'_>) -> Result<(), DbError> {
        editions::run(&self.0, action)
    }
}

pub struct Writer(Connection<'static>);

#[derive(Clone, Copy)]
pub struct Source<'a> {
    pub name: &'a str,
    pub archive_bytes: i64,
    pub member_bytes: i64,
    pub archive: &'a str,
    pub member: &'a str,
    pub member_name: &'a str,
    pub date: &'a str,
    pub code: &'a str,
    pub count: i64,
}

pub enum Disposition {
    New,
    Published,
}
pub enum State {
    Staging,
    Failed,
    Published,
}

impl Writer {
    pub fn connect(database: &str) -> Result<Self, DbError> {
        Ok(Self(connect(database, "CHADDRW")?))
    }

    /// Never expose a staging row before its recovery identity is durable.
    /// Consume the session so an uncertain commit cannot return it to the caller.
    pub fn begin_with_receipt(
        self,
        source: Source<'_>,
        persist: impl FnOnce(i64) -> std::io::Result<()>,
    ) -> Result<(Self, i64, Disposition), DbError> {
        let (id, disposition) = mutate(&self.0, true, || {
            let (id, disposition) = self.begin(source)?;
            if matches!(disposition, Disposition::New) {
                self.record_source(
                    id,
                    source.archive,
                    source.member,
                    source.name,
                    source.archive_bytes,
                    source.member_bytes,
                )?;
            }
            persist(id).map_err(DbError::Receipt)?;
            Ok((id, disposition))
        })?;
        Ok((self, id, disposition))
    }

    fn begin(&self, source: Source<'_>) -> Result<(i64, Disposition), DbError> {
        let mut id = 0;
        let mut disposition = VarCharArray::<32>::default();
        let mut stmt = self
            .0
            .prepare("CALL CHADDR.BEGIN_IMPORT(?,?,?,?,?,?,?,?)")
            .map_err(diagnostic)?;
        stmt.set_query_timeout_sec(60).map_err(diagnostic)?;
        stmt.execute((
            &source.archive.into_parameter(),
            &source.member.into_parameter(),
            &source.member_name.into_parameter(),
            &source.date.into_parameter(),
            &source.code.into_parameter(),
            &source.count,
            Out(&mut id),
            Out(&mut disposition),
        ))
        .map_err(diagnostic)?;
        if id <= 0 || !disposition.is_complete() {
            return Err("unexpected attempt creation result".into());
        }
        let value = match disposition
            .as_bytes()
            .and_then(|b| std::str::from_utf8(b).ok())
            .map(str::trim_end)
        {
            Some("NEW") => Disposition::New,
            Some("PUBLISHED") => Disposition::Published,
            _ => return Err("unknown import disposition".into()),
        };
        Ok((id, value))
    }

    fn record_source(
        &self,
        id: i64,
        archive: &str,
        member: &str,
        name: &str,
        archive_bytes: i64,
        member_bytes: i64,
    ) -> Result<(), DbError> {
        self.0
            .execute(
                "CALL chaddr.record_import_build(?,?,?)",
                (
                    &id,
                    &env!("CARGO_PKG_VERSION").into_parameter(),
                    &migrations::VERSION,
                ),
                Some(15),
            )
            .map_err(diagnostic)?;
        self.0
            .execute(
                "CALL CHADDR.REGISTER_INPUT(?,?,?,?,?,?)",
                (
                    &id,
                    &archive.into_parameter(),
                    &member.into_parameter(),
                    &name.into_parameter(),
                    &archive_bytes,
                    &member_bytes,
                ),
                Some(30),
            )
            .map_err(diagnostic)?;
        Ok(())
    }

    pub fn fail(&self, id: i64, reason: &str) -> Result<(), DbError> {
        if reason.is_empty()
            || reason.len() > 512
            || !reason.bytes().all(|c| c == b' ' || c.is_ascii_graphic())
        {
            return Err("invalid failure diagnostic".into());
        }
        mutate(&self.0, true, || {
            self.0
                .execute(
                    "CALL CHADDR.FAIL_IMPORT(?,?)",
                    (&id, &reason.into_parameter()),
                    Some(30),
                )
                .map_err(diagnostic)?;
            Ok(())
        })
    }

    pub fn publish(&self, id: i64) -> Result<(), DbError> {
        mutate(&self.0, true, || {
            self.0
                .execute("CALL CHADDR.PUBLISH(?)", &id, Some(1800))
                .map_err(diagnostic)?;
            Ok(())
        })
    }

    pub fn state(&self, id: i64, digest: &str) -> Result<State, DbError> {
        match scalar(
            self.0
                .execute(
                    "SELECT CASE WHEN a.state='STAGING' AND NOT EXISTS \
                    (SELECT 1 FROM chaddr.admitted_import i WHERE i.attempt_id=a.attempt_id) THEN 'INCONSISTENT' \
                    WHEN a.state='PUBLISHED' AND a.admitted_generation IS NOT NULL AND NOT EXISTS \
                    (SELECT 1 FROM chaddr.completed_import c WHERE c.attempt_id=a.attempt_id) THEN 'INCONSISTENT' ELSE a.state END \
                    FROM chaddr.attempt a WHERE a.attempt_id=? AND a.archive_sha256=?",
                    (&id, &digest.into_parameter()),
                    Some(15),
                )
                .map_err(diagnostic)?,
        )?
        .as_str()
        {
            "STAGING" => Ok(State::Staging),
            "PUBLISHED" => Ok(State::Published),
            "FAILED" => Ok(State::Failed),
            "INCONSISTENT" => Err("inspect the attempt, lease and publication evidence before recovery".into()),
            _ => Err("unknown import state".into()),
        }
    }

    pub fn routing_count(&self, id: i64) -> Result<u64, DbError> {
        scalar(self.0.execute("SELECT TRIM(CHAR(occurrences)) FROM chaddr.audit WHERE attempt_id=? AND rule='ROUTE_APLZ_DIFFERENT'", &id,Some(15)).map_err(diagnostic)?)?.parse().map_err(|_| "invalid routing observation count".into())
    }
}
