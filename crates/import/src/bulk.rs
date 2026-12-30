use super::{Result, clp::Clp, private_file, small_text};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap,
    fs::File,
    io::{BufRead, BufReader, BufWriter, Read, Write},
    path::Path,
    time::Instant,
};
use swiss_address::{
    RecordKind, archive::Sha256Digest, schema::SortingSchema, stage::StagedArchive,
};

fn prefix(
    source: &Path,
    target: &Path,
    id: i64,
    expected: u64,
    digest: Sha256Digest,
) -> Result<()> {
    let mut reader = BufReader::new(File::open(source)?);
    let mut writer = BufWriter::new(private_file(target)?);
    let mut hash = Sha256::new();
    let mut count = 0u64;
    let prefix = format!("{id},");
    let mut line = Vec::new();
    loop {
        line.clear();
        if (&mut reader).take(16385).read_until(b'\n', &mut line)? == 0 {
            break;
        }
        if line.len() > 16384 || !line.ends_with(b"\n") {
            return Err("invalid staged DEL record".into());
        }
        writer.write_all(prefix.as_bytes())?;
        writer.write_all(&line)?;
        hash.update(&line);
        count += 1;
    }
    writer.flush()?;
    if count != expected || Sha256Digest(hash.finalize().into()) != digest {
        return Err("staged DEL count or digest mismatch".into());
    }
    Ok(())
}

fn check_counts(summary: &str, expected: u64) -> Result<()> {
    let mut found = BTreeMap::new();
    for line in summary
        .lines()
        .filter_map(|l| l.trim().strip_prefix("Number of rows "))
    {
        let (name, value) = line.split_once('=').ok_or("invalid utility summary")?;
        let n = value
            .trim()
            .parse::<u64>()
            .map_err(|_| "invalid utility row count")?;
        if found.insert(name.trim(), n).is_some() {
            return Err("duplicate utility row count".into());
        }
    }
    let required = BTreeMap::from([
        ("read", expected),
        ("inserted", expected),
        ("committed", expected),
        ("updated", 0),
        ("rejected", 0),
        ("skipped", 0),
    ]);
    if required != found {
        return Err("inconsistent utility row counts".into());
    }
    Ok(())
}

fn check_messages(mut input: impl BufRead) -> Result<bool> {
    let mut partition = false;
    let mut line = Vec::new();
    loop {
        line.clear();
        if (&mut input).take(16385).read_until(b'\n', &mut line)? == 0 {
            break;
        }
        if line.len() > 16384 {
            return Err("oversized utility message".into());
        }
        let Some(code) = line
            .split(|b| b.is_ascii_whitespace())
            .find(|s| !s.is_empty())
        else {
            continue;
        };
        if !code.starts_with(b"SQL") || !code.get(3).is_some_and(u8::is_ascii_digit) {
            continue;
        }
        match code {
            b"SQL27981W" => partition = true,
            b"SQL3109N" | b"SQL3110N" | b"SQL3149N" | b"SQL3221W" | b"SQL3222W" => (),
            _ => return Err("unaccepted Db2 diagnostic in the private IMPORT message file".into()),
        }
    }
    Ok(partition)
}

pub(super) fn load(run: &super::ImportRun<'_>, stage: &StagedArchive, id: i64) -> Result<()> {
    let work = run.work;
    let batch_size = run.batch_size;
    let schema = SortingSchema::load().map_err(|_| "invalid embedded dictionary")?;
    let clp = Clp::open(work, run.lock, run.database, "CHADDRW", Some(run.cancel))?;
    for kind in RecordKind::ALL {
        run.cancel.check()?;
        let tag = kind.tag();
        let count = stage.archive.inspection.count(kind);
        let payload = work.join("batch.del");
        prefix(
            &work.join("stage").join(format!("{tag}.del")),
            &payload,
            id,
            count,
            stage.del_digests[kind as usize],
        )?;
        if count > 0 {
            let mut columns = String::from("\"ATTEMPT_ID\",\"RECORD_NO\"");
            for field in schema.field_names(kind).skip(1) {
                let name = field.replace('-', "_");
                if !name
                    .bytes()
                    .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_')
                {
                    return Err("invalid dictionary column name".into());
                }
                columns.push_str(&format!(",\"{name}\""));
            }
            let start = Instant::now();
            let sql = format!(
                "IMPORT FROM batch.del OF DEL MODIFIED BY codepage=1208 ALLOW WRITE ACCESS COMMITCOUNT {batch_size} WARNINGCOUNT 1 MESSAGES R{tag}.msg INSERT INTO CHADDR.R{tag} ({columns})"
            );
            let log = clp.run(&sql, &format!("R{tag}.log"), 7200)?;
            check_counts(&small_text(&log, 16384)?, count)?;
            if check_messages(BufReader::new(File::open(
                work.join(format!("R{tag}.msg")),
            )?))? {
                let sql = format!(
                    "SELECT CASE WHEN COUNT(*)=1 AND MAX(CASE WHEN DATAPARTITIONID=0 AND SEQNO=0 AND LENGTH(TRIM(STATUS))=0 THEN 1 ELSE 0 END)=1 THEN 'NORMAL' ELSE 'UNEXPECTED' END FROM SYSCAT.DATAPARTITIONS WHERE TABSCHEMA='CHADDR' AND TABNAME='R{tag}'"
                );
                let log = clp.run(&sql, &format!("R{tag}-partition.log"), 60)?;
                if !small_text(&log, 4096)?
                    .split_whitespace()
                    .any(|s| s == "NORMAL")
                {
                    return Err("unverified partition state".into());
                }
            }
            tracing::info!(
                table = tag,
                committed = count,
                seconds = start.elapsed().as_secs_f64(),
                "Db2 bulk import complete"
            );
        }
        std::fs::remove_file(payload)?;
    }
    clp.finish()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rejects_missing_duplicate_or_mismatched_counts() {
        let valid = "Number of rows read = 1\nNumber of rows inserted = 1\nNumber of rows committed = 1\nNumber of rows updated = 0\nNumber of rows skipped = 0\nNumber of rows rejected = 0\n";
        assert!(check_counts(valid, 1).is_ok());
        assert!(check_counts(valid, 2).is_err());
        assert!(check_counts("", 0).is_err());
        assert!(check_counts(&format!("{valid}Number of rows read = 1"), 1).is_err());
    }
    #[test]
    fn classifies_partition_and_rejects_unexpected_warnings() {
        assert!(check_messages(&b" SQL27981W catalog\nSQL3149N finished"[..]).unwrap());
        assert!(!check_messages(&b"SQL3109N start\nSQL3222W commit"[..]).unwrap());
        assert!(check_messages(&b" SQL3148W invalid row"[..]).is_err());
    }
    #[test]
    fn reject_truncated_or_oversized_del_rows_even_if_the_hash_matches() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("source");
        for (n, mut row) in [b"unclosed".to_vec(), vec![b'x'; 16384], vec![b'x'; 16385]]
            .into_iter()
            .enumerate()
        {
            if n > 0 {
                *row.last_mut().unwrap() = b'\n';
            }
            std::fs::write(&source, &row).unwrap();
            let result = prefix(
                &source,
                &dir.path().join(n.to_string()),
                1,
                1,
                Sha256Digest(Sha256::digest(&row).into()),
            );
            assert_eq!(result.is_ok(), row.len() == 16384);
        }
        assert!(check_messages(&vec![b'x'; 16385][..]).is_err());
    }

    #[test]
    fn prefix_preserves_bytes_and_checks_digest() {
        let dir = tempfile::tempdir().unwrap();
        let source = dir.path().join("source");
        let data = b"2,\"002\",,\"a,b\",\"quo\"\"te\"\n";
        std::fs::write(&source, data).unwrap();
        let output = dir.path().join("output");
        prefix(
            &source,
            &output,
            72,
            1,
            Sha256Digest(Sha256::digest(data).into()),
        )
        .unwrap();
        assert_eq!(std::fs::read(output).unwrap(), [&b"72,"[..], data].concat());
        assert!(
            prefix(
                &source,
                &dir.path().join("other"),
                73,
                1,
                Sha256Digest([0; 32])
            )
            .is_err()
        );
    }
}
