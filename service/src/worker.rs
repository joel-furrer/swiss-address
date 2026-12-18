//! An IBM TLS handshake can outlive SQL_ATTR_LOGIN_TIMEOUT. Never unwind a
//! live driver call or release its permit while it still holds a socket.
use super::{ApiError, Filters, Operation, ReadError, StatusCode, Value, config};
use std::{
    io::{self, BufRead, Write},
    os::unix::{ffi::OsStrExt, io::OwnedFd, net::UnixStream},
    process::{Child, Command, Stdio},
    sync::Mutex,
    time::Duration,
};
use swiss_address_db2::reader::Reader;
use tokio::net::UnixStream as Channel;

pub(super) const CHILD: &str = "SWISS_ADDRESS_READER_CHILD";
type Reply = Result<Value, (u16, String)>;

fn doctor(result: Result<Value, ReadError>) -> Result<Value, String> {
    match result {
        Ok(_) => Ok("Verified reader identity, schema and active edition".into()),
        Err(ReadError::Unavailable) => Ok("Verified reader identity and schema. Import the first edition.".into()),
        Err(ReadError::TextLength) => Err("Unexpected Db2 field length. Verify the DSN uses IBM’s 64-bit ODBC driver-manager adapter (libdb2o.so).".into()),
        Err(error) if error.sqlstate().is_some() => Err(format!("Db2 SQLSTATE {}. Check ODBCINI, the 64-bit IBM driver (libdb2o.so), TLS settings and reader credentials.", error.sqlstate().unwrap_or("unknown"))),
        Err(error) => Err(error.to_string()),
    }
}

pub(super) fn run(config: config::Config) -> Result<(), Box<dyn std::error::Error>> {
    let diagnostic = config.doctor;
    let reader = Reader::new(config)?;
    let mut output = io::stdout().lock();
    for line in io::stdin().lock().lines() {
        let (mut filters, op): (Filters, Operation) = serde_json::from_str(&line?)?;
        filters.validate(op)?;
        let result = reader.query_with_login(&filters, op, || {
            output
                .write_all(b"+")
                .and_then(|()| output.flush())
                .map_err(|_| ReadError::Result)
        });
        let reply: Reply = if diagnostic {
            doctor(result).map_err(|reason| (503, reason))
        } else {
            result.map_err(|error| {
                let error = ApiError::Read(error);
                (error.status().as_u16(), error.to_string())
            })
        };
        serde_json::to_writer(&mut output, &reply)?;
        writeln!(output)?;
        output.flush()?;
    }
    Ok(())
}

struct Worker {
    process: Child,
    channel: Channel,
}

impl Drop for Worker {
    fn drop(&mut self) {
        // Includes cancelled HTTP futures, timed-out logins and lost IPC.
        // Kill only our read-only child. Reap it before returning the slot.
        if let Err(error) = self.process.kill() {
            tracing::warn!(kind = ?error.kind(), "Could not stop reader child");
        }
        if let Err(error) = self.process.wait() {
            tracing::error!(kind = ?error.kind(), "Could not reap reader child");
        }
    }
}

impl Worker {
    fn running(&mut self) -> bool {
        match self.process.try_wait() {
            Ok(None) => true,
            Ok(Some(status)) => {
                tracing::warn!(%status, "Reader child exited");
                false
            }
            Err(error) => {
                tracing::warn!(kind = ?error.kind(), "Could not check reader child");
                false
            }
        }
    }

    fn start() -> io::Result<Self> {
        let (local, remote) = UnixStream::pair()?;
        local.set_nonblocking(true)?;
        let channel = Channel::from_std(local)?;
        // Re-execute the same Linux image, including the explicit loader
        // and --library-path used by postdata-role inside the Db2 image.
        let args = std::fs::read("/proc/self/cmdline")?;
        let process = Command::new("/proc/self/exe")
            .args(
                args.strip_suffix(&[0])
                    .unwrap_or(&args)
                    .split(|b| *b == 0)
                    .skip(1)
                    .map(std::ffi::OsStr::from_bytes),
            )
            .env(CHILD, "1")
            .stdin(Stdio::from(OwnedFd::from(remote.try_clone()?)))
            .stdout(Stdio::from(OwnedFd::from(remote)))
            .spawn()?;
        Ok(Self { process, channel })
    }

    async fn request(
        &mut self,
        filters: &Filters,
        op: Operation,
        login: Duration,
    ) -> io::Result<Reply> {
        let mut request = serde_json::to_vec(&(filters, op))?;
        request.push(b'\n');
        let mut data = Vec::new();
        tokio::time::timeout(login, async {
            let mut pending = request.as_slice();
            while !pending.is_empty() {
                self.channel.writable().await?;
                match self.channel.try_write(pending) {
                    Ok(0) => return Err(io::ErrorKind::WriteZero.into()),
                    Ok(n) => pending = &pending[n..],
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => continue,
                    Err(e) => return Err(e),
                }
            }
            self.receive(&mut data).await?;
            // Only the explicit login acknowledgement starts the query
            // phase. A failed login returns its complete error instead.
            if !data.starts_with(b"+") {
                while !data.ends_with(b"\n") {
                    self.receive(&mut data).await?;
                }
            }
            Ok::<_, io::Error>(())
        })
        .await??;
        while !data.ends_with(b"\n") {
            self.receive(&mut data).await?;
        }
        Ok(serde_json::from_slice(
            data.strip_prefix(b"+").unwrap_or(&data),
        )?)
    }

    async fn receive(&self, data: &mut Vec<u8>) -> io::Result<()> {
        let mut buffer = [0; 8192];
        loop {
            self.channel.readable().await?;
            match self.channel.try_read(&mut buffer) {
                Ok(0) => return Err(io::ErrorKind::UnexpectedEof.into()),
                Ok(n) => {
                    data.extend_from_slice(&buffer[..n]);
                    return Ok(());
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => continue,
                Err(e) => return Err(e),
            }
        }
    }
}

pub(super) struct Pool {
    idle: Mutex<Vec<Worker>>,
    login: Duration,
}

impl Pool {
    pub(super) fn new(seconds: u32) -> Self {
        Self {
            idle: Mutex::new(Vec::new()),
            // Give the driver's one-second timer granularity a chance to
            // deliver the original SQLSTATE before enforcing the hard limit.
            login: Duration::from_secs(u64::from(seconds) + 1),
        }
    }

    // SIGCHLD notifications can coalesce. Inspect every idle process,
    // never a child owned by a request or by another subsystem.
    pub(super) fn reap(&self) -> io::Result<()> {
        self.idle
            .lock()
            .map_err(|_| io::ErrorKind::Other)?
            .retain_mut(Worker::running);
        Ok(())
    }

    pub(super) async fn close(&self) -> io::Result<()> {
        let mut workers = std::mem::take(&mut *self.idle.lock().map_err(|_| io::ErrorKind::Other)?);
        for worker in &mut workers {
            std::future::poll_fn(|cx| {
                tokio::io::AsyncWrite::poll_shutdown(std::pin::Pin::new(&mut worker.channel), cx)
            })
            .await?;
        }
        // Give healthy sessions a shared grace period for SQLDisconnect.
        // Drop still reaps a driver that hangs during cleanup.
        tokio::time::timeout(Duration::from_secs(1), async {
            for worker in &mut workers {
                while worker.process.try_wait()?.is_none() {
                    tokio::time::sleep(Duration::from_millis(10)).await;
                }
            }
            Ok::<_, io::Error>(())
        })
        .await
        .unwrap_or(Ok(()))
    }

    pub(super) async fn query(&self, filters: &Filters, op: Operation) -> Result<Value, ApiError> {
        let idle = self
            .idle
            .lock()
            .map_err(|_| ApiError::Busy)?
            .pop()
            .and_then(|mut worker| worker.running().then_some(worker));
        let mut worker = match idle {
            Some(worker) => worker,
            None => Worker::start().map_err(|_| ApiError::Busy)?,
        };
        let result = worker
            .request(filters, op, self.login)
            .await
            .map_err(|error| {
                tracing::warn!(kind = ?error.kind(), "Db2 reader worker unavailable");
                ApiError::Worker(
                    StatusCode::SERVICE_UNAVAILABLE,
                    "The directory database could not complete the request.".into(),
                )
            })?;
        // Check while holding the lock in case SIGCHLD arrived during IPC.
        let mut idle = self.idle.lock().map_err(|_| ApiError::Busy)?;
        if worker.running() {
            idle.push(worker);
        }
        result.map_err(|(code, message)| {
            ApiError::Worker(
                StatusCode::from_u16(code).unwrap_or(StatusCode::SERVICE_UNAVAILABLE),
                message,
            )
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn idle_exits_are_reaped_without_another_query() -> io::Result<()> {
        let pool = Pool::new(5);
        let mut exits = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::child())?;
        let mut pids = Vec::new();
        for _ in 0..2 {
            let (local, _remote) = Channel::pair()?;
            let process = Command::new("true").spawn()?;
            pids.push(process.id());
            pool.idle
                .lock()
                .map_err(|_| io::ErrorKind::Other)?
                .push(Worker {
                    process,
                    channel: local,
                });
        }
        tokio::time::timeout(Duration::from_secs(5), async {
            while !pool.idle.lock().is_ok_and(|v| v.is_empty()) {
                exits.recv().await;
                pool.reap()?;
            }
            Ok::<_, io::Error>(())
        })
        .await??;
        for pid in pids {
            assert!(!std::path::Path::new(&format!("/proc/{pid}")).exists());
        }
        Ok(())
    }

    #[tokio::test]
    async fn silent_login_is_reaped_before_reuse() -> io::Result<()> {
        let (local, remote) = UnixStream::pair()?;
        local.set_nonblocking(true)?;
        let process = Command::new("sleep")
            .arg("30")
            .stdin(Stdio::from(OwnedFd::from(remote)))
            .spawn()?;
        let pid = process.id();
        let pool = Pool {
            idle: Mutex::new(vec![Worker {
                process,
                channel: Channel::from_std(local)?,
            }]),
            login: Duration::from_millis(50),
        };
        let result = pool.query(&Filters::default(), Operation::Ready).await;
        assert!(matches!(
            result,
            Err(ApiError::Worker(StatusCode::SERVICE_UNAVAILABLE, _))
        ));
        assert!(pool.idle.lock().is_ok_and(|v| v.is_empty()));
        assert!(!std::path::Path::new(&format!("/proc/{pid}")).exists());
        Ok(())
    }
}
