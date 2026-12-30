//! Only bounded byte frames cross the privilege boundary. Never ask the
//! verifier to open a writer-controlled path, configuration or library.
use super::{ImportRun, Result, clp, small_text};
use sha2::{Digest, Sha256};
use std::{
    ffi::OsStr,
    io::{Read, Seek, Write},
    os::unix::ffi::OsStrExt,
    path::Path,
    process::Command,
};
use swiss_address::archive::{self, Sha256Digest};
use swiss_address_db2::{Evidence, Source};

const MANIFEST_LIMIT: u64 = 65536;

pub(super) fn submit(run: &ImportRun<'_>, id: i64, path: &Path) -> Result<()> {
    let receipt = small_text(&run.work.join("attempt"), 128)?;
    if receipt != format!("{} {id}\n", run.database) {
        return Err("attempt receipt changed".into());
    }
    let manifest = small_text(&run.work.join("stage/manifest"), MANIFEST_LIMIT)?;
    let name = path.file_name().ok_or("missing archive name")?;
    let mut input = tempfile::tempfile_in(run.work)?;
    for part in [receipt.as_bytes(), manifest.as_bytes(), name.as_bytes()] {
        input.write_all(&(part.len() as u32).to_be_bytes())?;
        input.write_all(part)?;
    }
    input.write_all(&archive::snapshot(path).map_err(super::StageError::from)?)?;
    input.rewind()?;
    run.cancel.check()?;
    // Native NixOS provides the privileged wrapper outside /usr/bin.
    // Keep both paths fixed, independent of the writer's PATH.
    let mut command = Command::new(if Path::new("/usr/bin/sudo").is_file() {
        "/usr/bin/sudo"
    } else {
        "/run/wrappers/bin/sudo"
    });
    command.args(["-n", "-Hu", "chaddrv", "--"]);
    if run.database == "POSTDATA" {
        command.arg("/usr/local/sbin/postdata-verifier");
    } else {
        command.args(["/opt/swiss-address/libexec/verify-publish", run.database]);
    }
    clp::execute(
        command,
        run.work,
        &input,
        "verification.log",
        3600,
        Some(run.cancel),
        std::time::Duration::from_secs(10),
    )?;
    Ok(())
}

fn frame(input: &mut impl Read, limit: u64) -> Result<Vec<u8>> {
    let mut length = [0; 4];
    input.read_exact(&mut length)?;
    let size = u32::from_be_bytes(length);
    if size == 0 || u64::from(size) > limit {
        return Err("invalid verification envelope".into());
    }
    let mut bytes = vec![0; size as usize];
    input.read_exact(&mut bytes)?;
    Ok(bytes)
}

pub(super) fn attempt(database: &str, receipt: &[u8]) -> Result<i64> {
    let id = std::str::from_utf8(receipt)
        .ok()
        .and_then(|s| s.strip_prefix(database))
        .and_then(|s| s.strip_prefix(' '))
        .and_then(|s| s.strip_suffix('\n'))
        .and_then(|s| s.parse::<i64>().ok())
        .filter(|&id| id > 0 && receipt == format!("{database} {id}\n").as_bytes())
        .ok_or("invalid attempt receipt for this database")?;
    Ok(id)
}

pub fn verify_publish(database: &str) -> Result<()> {
    swiss_address_db2::verify_target(database)?;
    let start = std::time::Instant::now();
    let mut input = std::io::stdin().lock();
    let receipt = frame(&mut input, 128)?;
    let id = attempt(database, &receipt)?;
    let manifest = frame(&mut input, MANIFEST_LIMIT)?;
    let name = frame(&mut input, 255)?;
    let mut bytes = Vec::new();
    input
        .take(archive::MAX_ARCHIVE_BYTES + 1)
        .read_to_end(&mut bytes)?;
    let comparison =
        swiss_address::verification::compare_source(OsStr::from_bytes(&name), &bytes, &manifest)
            .map_err(|_| "verification archive or manifest mismatch")?;
    let report = &comparison.archive;
    let source = Source {
        name: &name.escape_ascii().to_string(),
        archive_bytes: report.archive_bytes as i64,
        member_bytes: report.member_bytes as i64,
        archive: &report.archive_sha256.to_string(),
        member: &report.member_sha256.to_string(),
        member_name: &report.member_name,
        date: &report.inspection.effective_date,
        code: &report.inspection.edition_code,
        count: report.inspection.total() as i64,
    };
    let evidence = Evidence {
        manifest: Sha256Digest(Sha256::digest(manifest).into()).to_string(),
        receipt: Sha256Digest(Sha256::digest(receipt).into()).to_string(),
        counts: comparison.counts,
        hashes: comparison.hashes,
    };
    println!("source_verification_ms={}", start.elapsed().as_millis());
    swiss_address_db2::verify_and_publish(database, id, source, evidence)?;
    println!("verified_publication_ms={}", start.elapsed().as_millis());
    Ok(())
}

#[test]
fn requires_exact_positive_local_attempt_and_bounded_frames() {
    assert_eq!(attempt("POSTDATA", b"POSTDATA 217\n").ok(), Some(217));
    for bad in [
        "POSTDR 217\n",
        "POSTDATA 0\n",
        "POSTDATA -1\n",
        "POSTDATA 217",
        "POSTDATA 0217\n",
        "POSTDATA 217\n1",
    ] {
        assert!(attempt("POSTDATA", bad.as_bytes()).is_err());
    }
    for bad in [&b"\xff\xff\xff\xff"[..], b"\0\0\0\0", b"\0\0\0\x02x"] {
        assert!(frame(&mut &bad[..], 128).is_err());
    }
}
