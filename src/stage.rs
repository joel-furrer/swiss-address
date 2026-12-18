//! Write the verified sorting member to private, UTF-8 Db2 DEL files.
use std::fs::{DirBuilder, File, OpenOptions};
use std::io::{self, BufWriter, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::Path;

use sha2::{Digest, Sha256};
use thiserror::Error;

use crate::RecordKind;
use crate::archive::{ArchiveError, ArchiveInspection, Sha256Digest, visit_archive};
use crate::record::DirectoryRecord;

const MAX_DEL_BYTES: u64 = 2 * 1024 * 1024 * 1024;

#[derive(Debug, Error)]
pub enum StageError {
    #[error("could not create the private staging directory: {0}")]
    Directory(#[source] io::Error),
    #[error("could not write private staging files: {0}")]
    Output(#[from] io::Error),
    #[error(transparent)]
    Archive(#[from] ArchiveError),
}

fn private_file(path: &Path) -> io::Result<File> {
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)
}

struct TableFile {
    file: BufWriter<File>,
    sha256: Sha256,
}

struct Staging {
    tables: Vec<TableFile>,
    row: Vec<u8>,
    sequence: u64,
    bytes: u64,
}

impl Staging {
    fn append(&mut self, record: &DirectoryRecord<'_>) -> io::Result<()> {
        self.sequence += 1; // SortingReader bounds the record number.
        encode(&mut self.row, self.sequence, record)?;
        self.bytes += self.row.len() as u64;
        if self.bytes > MAX_DEL_BYTES {
            return Err(io::Error::other("DEL staging exceeds the 2 GiB limit"));
        }
        let table = &mut self.tables[record.kind() as usize];
        table.file.write_all(&self.row)?;
        table.sha256.update(&self.row);
        Ok(())
    }
}

/// The destination must be new. Only a finished manifest makes the files
/// eligible for import. A failed or interrupted stage can be retried in a new directory.
pub fn stage_archive(source: &Path, destination: &Path) -> Result<ArchiveInspection, StageError> {
    Ok(stage_tables(source, destination)?.archive)
}

pub struct StagedArchive {
    pub archive: ArchiveInspection,
    pub del_digests: [Sha256Digest; 9],
}

pub fn stage_tables(source: &Path, destination: &Path) -> Result<StagedArchive, StageError> {
    stage_tables_until_cancelled(source, destination, || false)
}

/// Stop at bounded record intervals before handing a staged edition to a writer.
pub fn stage_tables_until_cancelled(
    source: &Path,
    destination: &Path,
    cancelled: impl Fn() -> bool,
) -> Result<StagedArchive, StageError> {
    let check = || {
        if cancelled() {
            Err(io::Error::new(
                io::ErrorKind::Interrupted,
                "import interrupted",
            ))
        } else {
            Ok(())
        }
    };
    check()?;
    DirBuilder::new()
        .mode(0o700)
        .create(destination)
        .map_err(StageError::Directory)?;
    let mut tables = Vec::with_capacity(RecordKind::ALL.len());
    for kind in RecordKind::ALL {
        tables.push(TableFile {
            file: BufWriter::new(private_file(
                &destination.join(format!("{}.del", kind.tag())),
            )?),
            sha256: Sha256::new(),
        });
    }
    let mut stage = Staging {
        tables,
        row: Vec::new(),
        sequence: 0,
        bytes: 0,
    };
    let report = visit_archive(source, &mut |row| {
        if stage.sequence.is_multiple_of(1024) {
            check()?;
        }
        stage.append(row)
    })?;
    check()?;
    let pending = destination.join("manifest.partial");
    let mut manifest = BufWriter::new(private_file(&pending)?);
    write!(manifest, "{report}")?;
    let mut del_digests = [Sha256Digest([0; 32]); 9];
    for (kind, mut table) in RecordKind::ALL.into_iter().zip(stage.tables) {
        table.file.flush()?;
        table.file.get_ref().sync_all()?;
        let digest = Sha256Digest(table.sha256.finalize().into());
        del_digests[kind as usize] = digest;
        writeln!(manifest, "del_sha256_{}={}", kind.tag(), digest)?;
    }
    manifest.flush()?;
    manifest.get_ref().sync_all()?;
    std::fs::rename(pending, destination.join("manifest"))?;
    File::open(destination)?.sync_all()?;
    Ok(StagedArchive {
        archive: report,
        del_digests,
    })
}

pub(crate) fn encode(
    row: &mut Vec<u8>,
    sequence: u64,
    record: &DirectoryRecord<'_>,
) -> io::Result<()> {
    row.clear();
    write!(row, "{}", sequence)?;
    for &field in &record.fields()[1..] {
        row.push(b',');
        if !field.is_empty() {
            row.push(b'"');
            for &byte in field.as_bytes() {
                if byte == b'"' {
                    row.push(b'"');
                }
                row.push(byte);
            }
            row.push(b'"');
        }
    }
    row.push(b'\n');
    Ok(())
}
