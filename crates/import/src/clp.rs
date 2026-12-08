//! Run IBM's bulk utility directly. The same parent process owns its CLP session.
use super::{ImportError, Result, private_file};
use std::{
    fs::File,
    path::{Path, PathBuf},
    process::Command,
    time::{Duration, Instant},
};

pub(super) fn execute(
    mut cmd: Command,
    work: &Path,
    lock: &File,
    log: &str,
    seconds: u64,
    cancel: Option<&super::cancel::Cancellation>,
) -> Result<PathBuf> {
    let path = work.join(log);
    let file = private_file(&path)?;
    let mut child = cmd
        .current_dir(work)
        .stdin(lock.try_clone()?)
        .stdout(file.try_clone()?)
        .stderr(file)
        .spawn()?;
    let start = Instant::now();
    loop {
        if let Some(status) = child.try_wait()? {
            return if status.success() {
                Ok(path)
            } else {
                Err(ImportError::Utility {
                    log: log.to_owned(),
                    status: status.to_string(),
                })
            };
        }
        let interrupted = cancel.is_some_and(|c| c.requested());
        if interrupted || start.elapsed() >= Duration::from_secs(seconds) {
            child.kill()?;
            child.wait()?;
            return Err(ImportError::Utility {
                log: log.to_owned(),
                status: if interrupted {
                    "interrupted"
                } else {
                    "timeout"
                }
                .into(),
            });
        }
        std::thread::sleep(Duration::from_millis(40));
    }
}

struct Session<'a> {
    binary: PathBuf,
    work: &'a Path,
    lock: &'a File,
    cancel: Option<&'a super::cancel::Cancellation>,
}
impl Session<'_> {
    fn run(&self, statement: &str, log: &str, seconds: u64) -> Result<PathBuf> {
        let mut cmd = Command::new(&self.binary);
        cmd.env("LC_ALL", "C")
            .env("DB2CODEPAGE", "1208")
            .env_remove("DB2OPTIONS")
            .env_remove("DB2DBDFT");
        if std::env::var_os("DB2INSTANCE").is_none()
            && self.binary == Path::new("/opt/ibm/db2/V12.1/bin/db2")
        {
            cmd.env("DB2INSTANCE", "db2inst1");
        }
        cmd.arg(statement);
        execute(
            cmd,
            self.work,
            self.lock,
            log,
            seconds,
            if statement == "terminate" {
                None
            } else {
                self.cancel
            },
        )
    }
}
pub(super) struct Clp<'a>(Session<'a>);
impl<'a> Clp<'a> {
    pub fn open(
        work: &'a Path,
        lock: &'a File,
        database: &str,
        role: &str,
        cancel: Option<&'a super::cancel::Cancellation>,
    ) -> Result<Self> {
        swiss_address_db2::verify_target(database)?;
        let rocky = Path::new("/opt/ibm/db2/V12.1/bin/db2");
        let binary =
            if std::env::var_os("SWISS_ADDRESS_ADMIN_DATABASE").is_none() && rocky.is_file() {
                rocky
            } else {
                Path::new("db2")
            };
        let session = Session {
            binary: binary.to_owned(),
            work,
            lock,
            cancel,
        };
        session.run(&format!("connect to {database}"), "connect.log", 30)?;
        let clp = Self(session);
        let identity = clp.run(
            "values rtrim(current server) || ':' || rtrim(session_user)",
            "identity.log",
            30,
        )?;
        if !super::small_text(&identity, 4096)?
            .split_whitespace()
            .any(|s| s == format!("{database}:{role}"))
        {
            return Err("unexpected CLP database or authorization identity".into());
        }
        Ok(clp)
    }
    pub fn run(&self, statement: &str, log: &str, seconds: u64) -> Result<PathBuf> {
        self.0.run(statement, log, seconds)
    }
    pub fn finish(self) -> Result<()> {
        self.run("terminate", "terminate.log", 30)?;
        Ok(())
    }
}
impl Drop for Clp<'_> {
    fn drop(&mut self) {
        if !self.0.work.join("terminate.log").exists() {
            let _ = self.0.run("terminate", "terminate-error.log", 30);
        }
    }
}
