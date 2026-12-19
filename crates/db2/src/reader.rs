//! Each lookup locks the selected edition through the end of the read transaction.
mod cascade;
mod db;
use odbc_api::{Connection, ConnectionOptions, environment};
use serde_json::{Value, json};
use swiss_address_protocol::{Filters, Operation};

#[derive(Debug, thiserror::Error)]
pub enum ReadError {
    #[error("This edition is unavailable.")]
    Edition,
    #[error(
        "Incompatible migration manifest. Verify the ordered ledger, reader SELECT grant and database availability."
    )]
    Schema,
    #[error("No published directory is available.")]
    Unavailable,
    #[error("The directory database could not complete the request.")]
    Db(#[from] odbc_api::Error),
    #[error("The directory database returned an invalid field length.")]
    TextLength,
    #[error("Unexpected directory result.")]
    Result,
}

impl ReadError {
    pub fn sqlstate(&self) -> Option<&str> {
        match self {
            Self::Db(odbc_api::Error::Diagnostics { record, .. }) => Some(record.state.as_str()),
            _ => None,
        }
    }
}

struct ReadSession<'a> {
    connection: &'a Connection<'static>,
    query_seconds: usize,
}

pub struct Reader {
    idle: std::sync::Mutex<Vec<Connection<'static>>>,
    config: swiss_address_config::Config,
}

impl Reader {
    pub fn new(config: swiss_address_config::Config) -> Result<Self, ReadError> {
        environment()?;
        Ok(Self {
            config,
            idle: std::sync::Mutex::new(Vec::new()),
        })
    }

    fn connect(&self) -> Result<Connection<'static>, ReadError> {
        if let Some(conn) = self.idle.lock().map_err(|_| ReadError::Result)?.pop() {
            return Ok(conn);
        }
        let conn = environment()?.connect(
            &self.config.dsn,
            if self.config.password.is_some() {
                &self.config.reader
            } else {
                ""
            },
            self.config.password.as_deref().unwrap_or(""),
            ConnectionOptions {
                login_timeout_sec: Some(self.config.login_seconds),
                ..Default::default()
            },
        )?;
        conn.set_autocommit(false)?;
        Ok(conn)
    }
}

impl Reader {
    pub fn query(&self, f: &Filters, op: Operation) -> Result<Value, ReadError> {
        self.query_with_login(f, op, || Ok(()))
    }

    pub fn query_with_login(
        &self,
        f: &Filters,
        op: Operation,
        connected: impl FnOnce() -> Result<(), ReadError>,
    ) -> Result<Value, ReadError> {
        let conn = self.connect()?;
        connected()?;
        let session = ReadSession {
            connection: &conn,
            query_seconds: self.config.query_seconds,
        };
        let data: Result<Value, ReadError> = (|| {
            db::verify_server(&session, &self.config.database, &self.config.reader)?;
            db::verify_manifest(&session)?;
            let edition = db::edition(&session, f.version.as_deref(), self.config.historical_reads);
            match op {
                Operation::Ready => match edition {
                    Ok(_) => {
                        Ok(json!({"database":self.config.database,"ready":true,"published":true}))
                    }
                    Err(ReadError::Unavailable) => {
                        Ok(json!({"database":self.config.database,"ready":true,"published":false}))
                    }
                    Err(error) => Err(error),
                },
                Operation::Edition => edition.map(|v| json!(v)),
                Operation::Suggest => db::suggest(&session, f, edition?).map(|v| json!(v)),
                Operation::Localities => cascade::localities(&session, f, edition?),
                Operation::Streets => cascade::streets(&session, f, edition?),
                Operation::Houses => cascade::houses(&session, f, edition?),
                Operation::Selection => cascade::addresses(&session, f, edition?).map(|v| json!(v)),
                Operation::Search if f.locality_id.is_some() => {
                    cascade::addresses(&session, f, edition?).map(|v| json!(v))
                }
                Operation::Search | Operation::Validate => {
                    db::lookup(&session, f, op == Operation::Validate, edition?).map(|v| json!(v))
                }
            }
        })();
        if data.is_ok() {
            conn.commit()?;
        } else {
            conn.rollback()?;
        }
        // Only a verified, healthy connection can return to another request.
        if matches!(
            data,
            Ok(_) | Err(ReadError::Edition | ReadError::Unavailable)
        ) {
            self.idle.lock().map_err(|_| ReadError::Result)?.push(conn);
        }
        data
    }
}
