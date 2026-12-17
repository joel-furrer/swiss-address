//! Run IBM's bulk utility directly. The same parent process owns its CLP session.
use super::{ImportError, Result, private_file};
use std::{
    fs::File,
    os::unix::process::CommandExt,
    path::{Path, PathBuf},
    process::{Child, Command},
    time::{Duration, Instant},
};

fn stop_group(child: &mut Child, grace: Duration) -> std::io::Result<()> {
    use rustix::process::{Pid, Signal, WaitId, WaitIdOptions, kill_process_group, waitid};

    // Do not reap the leader until both signals are delivered. Its PID pins the group ID.
    let group = Pid::from_child(child);
    let signal = |which| match kill_process_group(group, which) {
        Ok(()) | Err(rustix::io::Errno::SRCH) => Ok(()),
        Err(error) => Err(std::io::Error::from(error)),
    };
    if !grace.is_zero() {
        signal(Signal::TERM)?;
        let started = Instant::now();
        let options = WaitIdOptions::EXITED | WaitIdOptions::NOHANG | WaitIdOptions::NOWAIT;
        while started.elapsed() < grace {
            match waitid(WaitId::Pid(group), options) {
                Ok(Some(_)) => break,
                Ok(None) | Err(rustix::io::Errno::INTR) => (),
                Err(error) => return Err(error.into()),
            }
            std::thread::sleep(Duration::from_millis(40));
        }
    }
    signal(Signal::KILL)?;
    let started = Instant::now();
    loop {
        if child.try_wait()?.is_some() {
            return Ok(());
        }
        if started.elapsed() >= Duration::from_secs(5) {
            return Err(std::io::Error::new(
                std::io::ErrorKind::TimedOut,
                "utility did not exit after the stop signal",
            ));
        }
        std::thread::sleep(Duration::from_millis(40));
    }
}

pub(super) fn execute(
    mut cmd: Command,
    work: &Path,
    lock: &File,
    log: &str,
    seconds: u64,
    cancel: Option<&super::cancel::Cancellation>,
    stop_grace: Duration,
) -> Result<PathBuf> {
    let path = work.join(log);
    let file = private_file(&path)?;
    let mut child = cmd
        .process_group(0)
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
            stop_group(&mut child, stop_grace).map_err(|source| {
                ImportError::UnconfirmedUtility {
                    log: log.to_owned(),
                    source,
                }
            })?;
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
    unconfirmed: std::cell::Cell<bool>,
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
        let result = execute(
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
            Duration::ZERO,
        );
        if matches!(result, Err(ImportError::UnconfirmedUtility { .. })) {
            self.unconfirmed.set(true);
        }
        result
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
            unconfirmed: std::cell::Cell::new(false),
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
        if !self.0.unconfirmed.get() && !self.0.work.join("terminate.log").exists() {
            let _ = self.0.run("terminate", "terminate-error.log", 30);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn utility_timeout_releases_its_descendants_lock() {
        check_utility_cleanup(false, Duration::ZERO);
    }

    #[test]
    fn cancelled_utility_releases_its_descendants_lock() {
        check_utility_cleanup(true, Duration::ZERO);
    }

    #[test]
    fn owner_helper_can_handle_termination_before_escalation() {
        check_utility_cleanup(true, Duration::from_secs(2));
    }

    fn check_utility_cleanup(cancel: bool, grace: Duration) {
        let work = tempfile::tempdir().unwrap();
        let lock = File::create(work.path().join("lock")).unwrap();
        let mut command = Command::new("sh");
        let marker = work.path().join("unit-marker");
        std::fs::create_dir(&marker).unwrap();
        let cancellation = crate::cancel::Cancellation::with_marker(Some(marker)).unwrap();
        command.args([
            "-c",
            "trap 'touch signalled; exit 0' TERM; sleep 30 & rmdir unit-marker; wait",
        ]);
        // The utility and its child inherit the same locked open file description.
        rustix::fs::flock(&lock, rustix::fs::FlockOperation::NonBlockingLockExclusive).unwrap();
        let err = execute(
            command,
            work.path(),
            &lock,
            "utility.log",
            if cancel { 10 } else { 1 },
            cancel.then_some(&cancellation),
            grace,
        )
        .unwrap_err();
        assert!(
            err.to_string()
                .contains(if cancel { "interrupted" } else { "timeout" })
        );
        assert_eq!(work.path().join("signalled").exists(), !grace.is_zero());
        drop(lock);
        let other = File::open(work.path().join("lock")).unwrap();
        for _ in 0..50 {
            if rustix::fs::flock(&other, rustix::fs::FlockOperation::NonBlockingLockExclusive)
                .is_ok()
            {
                return;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        panic!("A utility descendant still holds the private import lock");
    }
}
