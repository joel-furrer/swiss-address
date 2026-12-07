use serde::Deserialize;
use std::env;
use std::ffi::OsString;
use std::fs::File;
use std::io::Read;
use std::net::SocketAddr;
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
    #[error("expected [--config FILE] [--listen IP:PORT] [--demo|--no-demo] [--check|--doctor]")]
    Usage,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
struct Settings {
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
}

pub struct Config {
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
    pub check: bool,
    pub doctor: bool,
}

fn bounded_text(path: &Path, limit: u64) -> Option<String> {
    let file = File::open(path).ok()?;
    if !file.metadata().ok()?.is_file() {
        return None;
    }
    let mut text = String::new();
    file.take(limit + 1).read_to_string(&mut text).ok()?;
    (text.len() as u64 <= limit).then_some(text)
}

pub fn load(
    mut args: impl Iterator<Item = OsString>,
    variable: impl Fn(&str) -> Option<OsString>,
) -> Result<Config, ConfigError> {
    let mut path = variable("SWISS_ADDRESS_CONFIG");
    let mut listen = None;
    let mut demo = None;
    let mut check = false;
    let mut doctor = false;
    while let Some(arg) = args.next() {
        match arg.to_str() {
            Some("--config") => path = Some(args.next().ok_or(ConfigError::Usage)?),
            Some("--listen") => listen = Some(args.next().ok_or(ConfigError::Usage)?),
            Some("--demo") => demo = Some(true),
            Some("--no-demo") => demo = Some(false),
            Some("--check") => check = true,
            Some("--doctor") => doctor = true,
            _ => return Err(ConfigError::Usage),
        }
    }
    let file: Settings = match path {
        Some(path) => {
            toml::from_str(&bounded_text(Path::new(&path), 65536).ok_or(ConfigError::File)?)
                .map_err(|_| ConfigError::Format)?
        }
        None => Settings::default(),
    };
    let string = |name| {
        variable(name)
            .map(|s| s.into_string().map_err(|_| ConfigError::Field(name)))
            .transpose()
    };
    let database = string("SWISS_ADDRESS_DATABASE")?
        .or(file.database)
        .unwrap_or_else(|| "CHADDR".into());
    let reader = string("SWISS_ADDRESS_READER")?
        .or(file.reader)
        .unwrap_or_else(|| "CHADDRR".into());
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
    let dsn = string("SWISS_ADDRESS_DSN")?
        .or(file.dsn)
        .unwrap_or_else(|| database.clone());
    if dsn.is_empty()
        || dsn.len() > 32
        || !dsn
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
    {
        return Err(ConfigError::Field("dsn"));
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
    let password = variable("SWISS_ADDRESS_PASSWORD_FILE")
        .map(PathBuf::from)
        .or(file.password_file)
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
        check,
        doctor,
    })
}

pub fn from_process() -> Result<Config, ConfigError> {
    load(env::args_os().skip(1), |name| env::var_os(name))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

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
        let config = load(std::iter::empty(), variable)?;
        assert_eq!(config.listen.port(), 1102);
        assert_eq!(config.dsn, "POSTENV");
        assert!(config.demo);
        let config = load(
            ["--listen", "[::1]:1103", "--no-demo"]
                .map(Into::into)
                .into_iter(),
            variable,
        )?;
        assert_eq!(config.listen.port(), 1103);
        assert!(!config.demo);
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
            "password='synthetic-secret'",
        ] {
            fs::write(&path, field)?;
            let result = load(std::iter::empty(), |name| {
                (name == "SWISS_ADDRESS_CONFIG").then(|| path.as_os_str().to_owned())
            });
            assert!(result.is_err_and(|e| !e.to_string().contains("synthetic-secret")));
        }
        for bad in ["", "synthetic-secret\nsecond-line", "embedded\0nul"] {
            fs::write(&path, bad)?;
            let result = load(std::iter::empty(), |name| {
                (name == "SWISS_ADDRESS_PASSWORD_FILE").then(|| path.as_os_str().to_owned())
            });
            assert!(matches!(result, Err(ConfigError::Password)));
        }
        fs::write(&path, " synthetic secret  \r\n")?;
        let config = load(std::iter::empty(), |name| {
            (name == "SWISS_ADDRESS_PASSWORD_FILE").then(|| path.as_os_str().to_owned())
        })?;
        assert_eq!(config.password.as_deref(), Some(" synthetic secret  "));
        fs::remove_file(path)?;
        Ok(())
    }
}
