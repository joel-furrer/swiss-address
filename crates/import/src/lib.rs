//! Recoverable loading of complete editions. Db2 owns the single bulk lease.
mod bulk;
mod cancel;
mod clp;
mod verify;
pub use verify::verify_publish;

use std::{
    fs::{self, File, OpenOptions},
    io::{Read, Write},
    os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
    process::Command,
};
use swiss_address::{
    RecordKind,
    stage::{StageError, StagedArchive, stage_tables_until_cancelled},
};
use swiss_address_db2::{DbError, Disposition, Source, State, Writer, verify_target};
use thiserror::Error;

#[derive(Debug, Error)]
pub enum ImportError {
    #[error("import I/O failed: {0}")]
    Io(#[from] std::io::Error),
    #[error(transparent)]
    Stage(#[from] StageError),
    #[error(transparent)]
    Database(#[from] DbError),
    #[error("{0}")]
    Invalid(&'static str),
    #[error("Db2 utility failed ({status}), see private {log}")]
    Utility { log: String, status: String },
    #[error(
        "Utility stop unconfirmed ({source}). Reconcile sessions and the private {log} before recovery."
    )]
    UnconfirmedUtility { log: String, source: std::io::Error },
}
type Result<T> = std::result::Result<T, ImportError>;
impl From<&'static str> for ImportError {
    fn from(s: &'static str) -> Self {
        Self::Invalid(s)
    }
}

fn private_file(path: &Path) -> std::io::Result<File> {
    OpenOptions::new()
        .create_new(true)
        .write(true)
        .read(true)
        .mode(0o600)
        .open(path)
}
fn persist_receipt(work: &Path, database: &str, id: i64) -> std::io::Result<()> {
    // A partial numeric ID could designate an unrelated attempt during recovery.
    let mut receipt = tempfile::NamedTempFile::new_in(work)?;
    writeln!(receipt, "{database} {id}")?;
    receipt.as_file().sync_all()?;
    receipt.persist_noclobber(work.join("attempt"))?;
    File::open(work)?.sync_all()?;
    File::open(work.join(".."))?.sync_all()
}

fn small_text(path: &Path, limit: u64) -> Result<String> {
    let mut text = String::new();
    File::open(path)?
        .take(limit + 1)
        .read_to_string(&mut text)?;
    if text.len() as u64 > limit {
        return Err("oversized utility response or receipt".into());
    }
    Ok(text)
}
fn locked(file: &File) -> Result<()> {
    file.try_lock()
        .map_err(|_| ImportError::Invalid("run is locked or locking is unavailable"))
}

struct ImportRun<'a> {
    database: &'a str,
    work: &'a Path,
    lock: &'a File,
    batch_size: u16,
    cancel: &'a cancel::Cancellation,
}

fn finish_load(
    path: &Path,
    run: &ImportRun<'_>,
    staged: &StagedArchive,
    writer: &Writer,
    id: i64,
) -> Result<()> {
    run.cancel.check()?;
    let archive = &staged.archive;
    bulk::load(run, staged, id)?;
    run.cancel.check()?;
    for kind in [
        RecordKind::Locality,
        RecordKind::Municipality,
        RecordKind::Street,
        RecordKind::Building,
        RecordKind::DeliveryRoute,
    ] {
        if archive.inspection.count(kind) == 0 {
            return Err("sorting snapshot lacks mandatory record families".into());
        }
    }
    let stats = statistics_command(
        run.database,
        std::env::var_os("SWISS_ADDRESS_STATS_HELPER")
            .map(PathBuf::from)
            .as_deref(),
    )?;
    clp::execute(
        stats,
        run.work,
        run.lock,
        "stats.log",
        600,
        Some(run.cancel),
        // Let the owner helper stop its own CLP group and terminate its session.
        std::time::Duration::from_secs(35),
    )?;
    run.cancel.check()?;
    verify::submit(run, id, path)?;
    if !matches!(
        writer.state(id, &archive.archive_sha256.to_string())?,
        State::Published
    ) {
        return Err("database did not confirm publication".into());
    }
    Ok(())
}

fn statistics_command(database: &str, helper: Option<&Path>) -> Result<Command> {
    match helper {
        Some(path) if path.is_absolute() => {
            let mut cmd = Command::new(path);
            cmd.arg(database);
            Ok(cmd)
        }
        Some(_) => Err("statistics helper path must be absolute".into()),
        None if matches!(database, "CHADDR" | "CHADDRT") => {
            let mut cmd = Command::new("/usr/bin/sudo");
            cmd.args([
                "-n",
                "-Hu",
                "chaddrm",
                "--",
                "/opt/swiss-address/libexec/swiss-address",
                "refresh-stats",
                database,
            ]);
            Ok(cmd)
        }
        None => Err("configure the table-owner statistics helper for this database".into()),
    }
}

/// Runs as the table owner. Only the nine fixed project tables are eligible.
pub fn refresh_statistics(database: &str) -> Result<()> {
    verify_target(database)?;
    let dir = tempfile::Builder::new()
        .prefix("swiss-stats-")
        .permissions(fs::Permissions::from_mode(0o700))
        .tempdir()?;
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .ok_or("owner home is unavailable")?;
    let meta = home.metadata()?;
    if !home.is_absolute()
        || !meta.is_dir()
        || meta.uid() != rustix::process::geteuid().as_raw()
        || meta.mode() & 0o022 != 0
    {
        return Err("statistics lock requires a protected table-owner home".into());
    }
    let lock = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .custom_flags(rustix::fs::OFlags::NOFOLLOW.bits() as i32)
        .open(home.join(format!(".stats-{database}.lock")))?;
    locked(&lock)?;
    let start = std::time::Instant::now();
    let cancel = cancel::Cancellation::with_marker(None)?;
    let clp = clp::Clp::open(dir.path(), &lock, database, "CHADDRM", Some(&cancel))?;
    clp.run("SET CURRENT LOCK TIMEOUT 15", "timeout.log", 20)?;
    for kind in RecordKind::ALL {
        if cancel.requested() {
            return Err("statistics interrupted".into());
        }
        let tag = kind.tag();
        let remaining = 480u64
            .checked_sub(start.elapsed().as_secs())
            .filter(|t| *t > 0)
            .ok_or("statistics deadline expired")?;
        clp.run(
            &format!("RUNSTATS ON TABLE CHADDR.R{tag} AND INDEXES ALL ALLOW WRITE ACCESS"),
            &format!("R{tag}.log"),
            120.min(remaining),
        )?;
        println!("{database} refreshed CHADDR.R{tag}");
    }
    clp.finish()
}

pub fn import(database: &str, archive: &Path, parent: &Path, batch_size: u16) -> Result<()> {
    import_verified(database, archive, parent, batch_size, None)
}

pub fn import_verified(
    database: &str,
    archive: &Path,
    parent: &Path,
    batch_size: u16,
    expected: Option<&str>,
) -> Result<()> {
    if batch_size == 0 {
        return Err("batch size must be positive".into());
    }
    verify_target(database)?;
    statistics_command(
        database,
        std::env::var_os("SWISS_ADDRESS_STATS_HELPER")
            .map(PathBuf::from)
            .as_deref(),
    )?;
    let temporary = tempfile::Builder::new()
        .prefix("import-")
        .permissions(fs::Permissions::from_mode(0o700))
        .tempdir_in(parent.canonicalize()?)?;
    let work = temporary.path().to_owned();
    // Keep the historical manual workflow. A rejected scheduled delivery
    // must not fill the work volume with a fresh staging copy every window.
    let pending = if expected.is_some() {
        Some(temporary)
    } else {
        let _ = temporary.keep();
        None
    };
    println!("private_import_directory={}", work.display());
    let lock = private_file(&work.join("lock"))?;
    locked(&lock)?;
    let cancel = cancel::Cancellation::listen()?;
    let run = ImportRun {
        database,
        work: &work,
        lock: &lock,
        batch_size,
        cancel: &cancel,
    };
    let stage = stage_tables_until_cancelled(archive, &work.join("stage"), || cancel.requested())?;
    cancel.check()?;
    let src = &stage.archive;
    let digest = src.archive_sha256.to_string();
    if expected.is_some_and(|value| value != digest) {
        return Err("staged archive SHA-256 differs from the approved edition".into());
    }
    let writer = Writer::connect(database)?;
    if let Some(directory) = pending {
        let _ = directory.keep();
    }
    let source = Source {
        name: &src
            .archive_name
            .as_encoded_bytes()
            .escape_ascii()
            .to_string(),
        archive_bytes: src.archive_bytes as i64,
        member_bytes: src.member_bytes as i64,
        archive: &digest,
        member: &src.member_sha256.to_string(),
        member_name: &src.member_name,
        date: &src.inspection.effective_date,
        code: &src.inspection.edition_code,
        count: src.inspection.total() as i64,
    };
    let (mut writer, id, disposition) =
        writer.begin_with_receipt(source, |id| persist_receipt(&work, database, id))?;
    match disposition {
        Disposition::Published => {
            println!("database={database} attempt={id} disposition=PUBLISHED")
        }
        Disposition::New => {
            println!("database={database} attempt={id} disposition=NEW");
            if let Err(e) = finish_load(archive, &run, &stage, &writer, id) {
                if matches!(e, ImportError::UnconfirmedUtility { .. }) {
                    // A surviving CLP can still write. Preserve the lease and durable receipt.
                    return Err(e);
                }
                // Reconnect after an uncertain commit before issuing any state change.
                drop(writer);
                writer = Writer::connect(database)?;
                match writer.state(id, &digest)? {
                    State::Staging => {
                        writer.fail(
                            id,
                            "Native import failed; inspect the private run directory",
                        )?;
                        return Err(e);
                    }
                    State::Failed => return Err(e),
                    State::Published => (),
                }
            }
            println!(
                "attempt={id} state=PUBLISHED records={}",
                src.inspection.total()
            );
        }
    }
    let count = writer.routing_count(id)?;
    let report = format!("attempt={id} route_aplz_different={count}");
    writeln!(private_file(&work.join("validation.txt"))?, "{report}")?;
    println!("{report}");
    for kind in RecordKind::ALL {
        fs::remove_file(work.join("stage").join(format!("{}.del", kind.tag())))?;
    }
    Ok(())
}

fn receipt_digest(manifest: &str) -> Result<&str> {
    let mut digests = manifest
        .lines()
        .filter_map(|line| line.strip_prefix("archive_sha256="));
    match (digests.next(), digests.next()) {
        (Some(digest), None)
            if digest.len() == 64
                && digest
                    .bytes()
                    .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase()) =>
        {
            Ok(digest)
        }
        _ => Err(
            "recovery requires the original archive digest from the private staging manifest"
                .into(),
        ),
    }
}

pub fn recover(database: &str, run: &Path) -> Result<()> {
    verify_target(database)?;
    let work = run.canonicalize()?;
    let info = work.metadata()?;
    if !info.is_dir()
        || info.uid() != rustix::process::geteuid().as_raw()
        || info.mode() & 0o077 != 0
    {
        return Err("recovery requires an importer-owned private directory".into());
    }
    let lock = OpenOptions::new()
        .read(true)
        .write(true)
        .open(work.join("lock"))?;
    locked(&lock)?;
    let receipt = small_text(&work.join("attempt"), 128)?;
    let mut parts = receipt.split_ascii_whitespace();
    if parts.next() != Some(database) {
        return Err("attempt receipt identifies a different database".into());
    }
    let id = parts
        .next()
        .and_then(|s| s.parse::<i64>().ok())
        .filter(|&n| n > 0)
        .ok_or("invalid attempt receipt")?;
    if parts.next().is_some() {
        return Err("invalid attempt receipt".into());
    }
    let manifest = small_text(&work.join("stage/manifest"), 16384)?;
    let digest = receipt_digest(&manifest)?;
    let writer = Writer::connect(database)?;
    if matches!(writer.state(id, digest)?, State::Staging) {
        writer.fail(id, "Recovered after importer termination")?;
    }
    let state = match writer.state(id, digest)? {
        State::Failed => "FAILED",
        State::Published => "PUBLISHED",
        State::Staging => return Err("could not reconcile interrupted attempt".into()),
    };
    println!("database={database} attempt={id} state={state}");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn recovery_rejects_missing_malformed_and_duplicate_digests() {
        let line = format!("archive_sha256={}\n", "a".repeat(64));
        assert!(receipt_digest(&line).is_ok());
        for bad in ["", "archive_sha256=00", &line.repeat(2)] {
            assert!(receipt_digest(bad).is_err());
        }
    }

    #[test]
    fn receipt_is_private_complete_and_never_replaces_an_attempt() -> std::io::Result<()> {
        let work = tempfile::tempdir()?;
        persist_receipt(work.path(), "CHADDRT", 12345)?;
        assert!(persist_receipt(work.path(), "CHADDRT", 123).is_err());
        let path = work.path().join("attempt");
        assert_eq!(path.metadata()?.mode() & 0o777, 0o600);
        assert_eq!(fs::read_to_string(path)?, "CHADDRT 12345\n");
        assert_eq!(fs::read_dir(work.path())?.count(), 1);
        Ok(())
    }

    #[test]
    fn statistics_privilege_boundary_has_only_fixed_arguments() {
        assert!(statistics_command("POSTDATA", None).is_err());
        assert!(statistics_command("POSTDATA", Some(Path::new("relative"))).is_err());
        let external = statistics_command("POSTDATA", Some(Path::new("/test/refresh"))).unwrap();
        assert_eq!(external.get_args().collect::<Vec<_>>(), ["POSTDATA"]);
        let rocky = statistics_command("CHADDRT", None).unwrap();
        assert_eq!(
            rocky.get_args().collect::<Vec<_>>(),
            [
                "-n",
                "-Hu",
                "chaddrm",
                "--",
                "/opt/swiss-address/libexec/swiss-address",
                "refresh-stats",
                "CHADDRT"
            ]
        );
    }
}
