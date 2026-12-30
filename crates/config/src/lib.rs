use serde::Deserialize;
use std::ffi::OsString;
use std::fs::OpenOptions;
use std::io::Read;
use std::net::SocketAddr;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use thiserror::Error;

#[derive(Debug, Error)]
pub enum ConfigError {
    #[error("configuration file is unreadable or exceeds 64 KiB")]
    File,
    #[error("invalid configuration field, type or TOML syntax")]
    Format,
    #[error("invalid {0}")]
    Field(&'static str),
    #[error("password_file must contain one nonempty UTF-8 line of at most 4096 bytes")]
    Password,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
struct Settings {
    backend: Option<String>,
    sqlite_path: Option<PathBuf>,
    postgres_host: Option<String>,
    postgres_port: Option<u16>,
    listen: Option<SocketAddr>,
    demo: Option<bool>,
    historical_reads: Option<bool>,
    database: Option<String>,
    dsn: Option<String>,
    reader: Option<String>,
    password_file: Option<PathBuf>,
    workers: Option<usize>,
    connections: Option<u32>,
    request_seconds: Option<u64>,
    login_seconds: Option<u32>,
    query_seconds: Option<usize>,
    import: ImportSettings,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Backend {
    Db2,
    Sqlite(PathBuf),
    Postgres { host: String, port: u16 },
}

pub struct Config {
    pub backend: Backend,
    pub listen: SocketAddr,
    pub demo: bool,
    pub historical_reads: bool,
    pub database: String,
    pub dsn: String,
    pub reader: String,
    pub password: Option<String>,
    pub workers: usize,
    pub connections: u32,
    pub request_seconds: u64,
    pub login_seconds: u32,
    pub query_seconds: usize,
    pub check: bool,
    pub doctor: bool,
}

fn bounded_text(path: &Path, limit: u64) -> Option<String> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(path)
        .ok()?;
    if !file.metadata().ok()?.is_file() {
        return None;
    }
    let mut text = String::new();
    file.take(limit + 1).read_to_string(&mut text).ok()?;
    (text.len() as u64 <= limit).then_some(text)
}

#[derive(Clone, Copy, Eq, PartialEq)]
pub enum Mode {
    Serve,
    Doctor,
    Check,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct ImportSettings {
    pub work_parent: Option<PathBuf>,
    pub batch_size: Option<std::num::NonZeroU16>,
}

fn read_settings(path: Option<OsString>) -> Result<Settings, ConfigError> {
    match path {
        Some(path) => {
            toml::from_str(&bounded_text(Path::new(&path), 65536).ok_or(ConfigError::File)?)
                .map_err(|_| ConfigError::Format)
        }
        None => Ok(Settings::default()),
    }
}

pub fn import_settings(path: Option<OsString>) -> Result<ImportSettings, ConfigError> {
    let file = read_settings(path)?;
    if file.backend.as_deref().is_some_and(|v| v != "db2")
        || file.sqlite_path.is_some()
        || file.postgres_host.is_some()
        || file.postgres_port.is_some()
    {
        return Err(ConfigError::Field(
            "backend for positional Db2 import or recovery",
        ));
    }
    Ok(file.import)
}

pub fn settings(
    path: Option<OsString>,
    listen: Option<OsString>,
    demo: Option<bool>,
    mode: Mode,
    variable: impl Fn(&str) -> Option<OsString>,
) -> Result<Config, ConfigError> {
    let file = read_settings(path.or_else(|| variable("SWISS_ADDRESS_CONFIG")))?;
    let string = |name| {
        variable(name)
            .map(|s| s.into_string().map_err(|_| ConfigError::Field(name)))
            .transpose()
    };
    let database = string("SWISS_ADDRESS_DATABASE")?.or(file.database);
    let reader = string("SWISS_ADDRESS_READER")?.or(file.reader);
    let dsn = string("SWISS_ADDRESS_DSN")?.or(file.dsn);
    let password_path = variable("SWISS_ADDRESS_PASSWORD_FILE")
        .map(PathBuf::from)
        .or(file.password_file);
    let pg = file.postgres_host.is_some() || file.postgres_port.is_some();
    let (backend, database, reader, dsn) = match file.backend.as_deref().unwrap_or("db2") {
        "db2" if file.sqlite_path.is_none() && !pg => {
            let database = database.unwrap_or_else(|| "CHADDR".into());
            let reader = reader.unwrap_or_else(|| "CHADDRR".into());
            for (name, value, limit) in [("database", &database, 8), ("reader", &reader, 128)] {
                if value.is_empty()
                    || value.len() > limit
                    || !value.starts_with(|c: char| c.is_ascii_uppercase())
                    || !value
                        .bytes()
                        .all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == b'_')
                {
                    return Err(ConfigError::Field(name));
                }
            }
            let dsn = dsn.unwrap_or_else(|| database.clone());
            if dsn.is_empty()
                || dsn.len() > 32
                || !dsn
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
            {
                return Err(ConfigError::Field("dsn"));
            }
            (Backend::Db2, database, reader, dsn)
        }
        "sqlite"
            if !pg
                && dsn.is_none()
                && reader.is_none()
                && database.is_none()
                && password_path.is_none() =>
        {
            let path = file
                .sqlite_path
                .filter(|p| {
                    p.is_absolute()
                        && p.file_name().is_some()
                        && !p.as_os_str().as_encoded_bytes().contains(&0)
                })
                .ok_or(ConfigError::Field(
                    "sqlite_path (use an absolute file path)",
                ))?;
            (
                Backend::Sqlite(path),
                "sqlite".into(),
                String::new(),
                String::new(),
            )
        }
        "postgres" if file.sqlite_path.is_none() && dsn.is_none() => {
            let host = file
                .postgres_host
                .filter(|h| {
                    !h.is_empty()
                        && h.len() <= 255
                        && !h.chars().any(char::is_control)
                        && (h.starts_with('/')
                            || h.bytes()
                                .all(|b| b.is_ascii_alphanumeric() || b".:-".contains(&b)))
                })
                .ok_or(ConfigError::Field(
                    "postgres_host (socket directory or TLS hostname)",
                ))?;
            let port = file.postgres_port.unwrap_or(5432);
            if port == 0 {
                return Err(ConfigError::Field("postgres_port"));
            }
            if !host.starts_with('/') && password_path.is_none() {
                return Err(ConfigError::Field(
                    "password_file (required for PostgreSQL over TLS)",
                ));
            }
            let identifier = |v: &String| {
                !v.is_empty()
                    && v.len() <= 63
                    && v.bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b"_-".contains(&b))
            };
            let database = database
                .filter(identifier)
                .ok_or(ConfigError::Field("database"))?;
            let reader = reader
                .filter(identifier)
                .ok_or(ConfigError::Field("reader"))?;
            (
                Backend::Postgres { host, port },
                database,
                reader,
                String::new(),
            )
        }
        _ => {
            return Err(ConfigError::Field(
                "backend or conflicting backend settings",
            ));
        }
    };
    if backend != Backend::Db2
        && (file.import.work_parent.is_some() || file.import.batch_size.is_some())
    {
        return Err(ConfigError::Field(
            "import.work_parent and import.batch_size are Db2-only",
        ));
    }
    let address = listen.or_else(|| variable("SWISS_ADDRESS_LISTEN"));
    let listen = match address {
        Some(s) => s
            .to_str()
            .and_then(|s| s.parse().ok())
            .ok_or(ConfigError::Field("listen"))?,
        None => file
            .listen
            .unwrap_or(SocketAddr::from(([127, 0, 0, 1], 8786))),
    };
    let demo = match demo {
        Some(v) => v,
        None => string("SWISS_ADDRESS_DEMO")?
            .map(|s| s.parse().map_err(|_| ConfigError::Field("demo")))
            .transpose()?
            .or(file.demo)
            .unwrap_or(false),
    };
    let workers = file.workers.unwrap_or(8);
    let connections = file.connections.unwrap_or(32);
    let request_seconds = file.request_seconds.unwrap_or(30);
    if !(1..=64).contains(&workers)
        || !(1..=512).contains(&connections)
        || !(1..=120).contains(&request_seconds)
    {
        return Err(ConfigError::Field(
            "workers, connections or request_seconds",
        ));
    }
    let login_seconds = file.login_seconds.unwrap_or(5);
    let query_seconds = file.query_seconds.unwrap_or(12);
    if !(1..=120).contains(&login_seconds) || !(1..=120).contains(&query_seconds) {
        return Err(ConfigError::Field("login_seconds or query_seconds"));
    }
    let password = password_path
        .map(|path| {
            let text = bounded_text(&path, 4098).ok_or(ConfigError::Password)?;
            let value = text
                .strip_suffix("\r\n")
                .or_else(|| text.strip_suffix('\n'))
                .unwrap_or(&text);
            if value.is_empty() || value.len() > 4096 || value.contains(['\r', '\n', '\0']) {
                return Err(ConfigError::Password);
            }
            Ok(value.to_owned())
        })
        .transpose()?;
    Ok(Config {
        backend,
        listen,
        demo,
        historical_reads: string("SWISS_ADDRESS_HISTORICAL_READS")?
            .map(|v| {
                v.parse()
                    .map_err(|_| ConfigError::Field("historical_reads"))
            })
            .transpose()?
            .or(file.historical_reads)
            .unwrap_or(false),
        database,
        dsn,
        reader,
        password,
        workers,
        connections,
        request_seconds,
        login_seconds,
        query_seconds,
        check: mode == Mode::Check,
        doctor: mode == Mode::Doctor,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{env, fs};

    #[test]
    fn explicit_values_override_the_environment_then_the_file()
    -> Result<(), Box<dyn std::error::Error>> {
        let path = env::temp_dir().join(format!("settings-{}.toml", std::process::id()));
        fs::write(
            &path,
            "listen='127.0.0.1:1101'\ndemo=true\ndatabase='POSTFILE'",
        )?;
        let variable = |name: &str| match name {
            "SWISS_ADDRESS_CONFIG" => Some(path.as_os_str().to_owned()),
            "SWISS_ADDRESS_LISTEN" => Some("127.0.0.1:1102".into()),
            "SWISS_ADDRESS_DATABASE" => Some("POSTENV".into()),
            _ => None,
        };
        let config = settings(None, None, None, Mode::Serve, variable)?;
        assert_eq!(config.listen.port(), 1102);
        assert_eq!(config.dsn, "POSTENV");
        assert!(config.demo);
        let config = settings(
            None,
            Some("[::1]:1103".into()),
            Some(false),
            Mode::Serve,
            variable,
        )?;
        assert_eq!(config.listen.port(), 1103);
        assert!(!config.demo);
        fs::remove_file(path)?;
        Ok(())
    }

    #[test]
    fn backend_selection_is_explicit_and_rejects_mixed_targets()
    -> Result<(), Box<dyn std::error::Error>> {
        let path = env::temp_dir().join(format!("backend-{}.toml", std::process::id()));
        let read = |s: &str| {
            fs::write(&path, s).unwrap();
            settings(Some(path.clone().into()), None, None, Mode::Check, |_| None)
        };
        for bad in [
            "backend='other'",
            "sqlite_path='/db'",
            "backend='sqlite'\nsqlite_path='relative'",
            "backend='sqlite'\nsqlite_path='/db'\ndsn='dsn'",
            "backend='postgres'\npostgres_host='example.org'\nreader='r'\ndatabase='db'",
            "backend='postgres'\npostgres_host='/run/postgresql'\npostgres_port=0\nreader='r'\ndatabase='db'",
        ] {
            assert!(read(bad).is_err());
        }
        assert_eq!(
            read("backend='sqlite'\nsqlite_path='/db'")?.backend,
            Backend::Sqlite("/db".into())
        );
        assert!(matches!(read("backend='postgres'\npostgres_host='/run/postgresql'\nreader='swiss-address'\ndatabase='db'")?.backend, Backend::Postgres{port:5432,..}));
        fs::remove_file(path)?;
        Ok(())
    }

    #[test]
    fn rejects_typos_and_redacts_malformed_secrets() -> Result<(), Box<dyn std::error::Error>> {
        let path = env::temp_dir().join(format!("bad-settings-{}.toml", std::process::id()));
        for field in [
            "max_workes=8",
            "connections=0",
            "workers=65",
            "request_seconds=121",
            "query_seconds=0",
            "login_seconds=121",
            "[import]\nbatch_size=0",
            "[import]\nmisspelled=1",
            "password='synthetic-secret'",
        ] {
            fs::write(&path, field)?;
            let result = settings(None, None, None, Mode::Serve, |name| {
                (name == "SWISS_ADDRESS_CONFIG").then(|| path.as_os_str().to_owned())
            });
            assert!(result.is_err_and(|e| !e.to_string().contains("synthetic-secret")));
        }
        for bad in ["", "synthetic-secret\nsecond-line", "embedded\0nul"] {
            fs::write(&path, bad)?;
            let result = settings(None, None, None, Mode::Serve, |name| {
                (name == "SWISS_ADDRESS_PASSWORD_FILE").then(|| path.as_os_str().to_owned())
            });
            assert!(matches!(result, Err(ConfigError::Password)));
        }
        fs::write(&path, " synthetic secret  \r\n")?;
        let config = settings(None, None, None, Mode::Serve, |name| {
            (name == "SWISS_ADDRESS_PASSWORD_FILE").then(|| path.as_os_str().to_owned())
        })?;
        assert_eq!(config.password.as_deref(), Some(" synthetic secret  "));
        fs::remove_file(path)?;
        Ok(())
    }
}
