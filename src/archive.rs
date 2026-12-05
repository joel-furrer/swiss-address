//! Inspect the ZIP32 sorting-directory delivery without extracting member files.
use std::ffi::{OsStr, OsString};
use std::fmt;
use std::fs::OpenOptions;
use std::io::{self, BufReader, Cursor, Read};
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;

use sha2::{Digest, Sha256};
use thiserror::Error;
use zip::read::{ArchiveOffset, Config};
use zip::{CompressionMethod, System, ZipArchive, ZipReadOptions};

use crate::{InspectError, Inspection, inspect};

pub const MAX_ARCHIVE_BYTES: u64 = 64 * 1024 * 1024;
pub const MAX_MEMBER_BYTES: u64 = 512 * 1024 * 1024;
const MAX_DIRECTORY_BYTES: usize = 4096;

#[derive(Debug, Error)]
pub enum ArchiveError {
    #[error("could not read archive: {0}")]
    Io(#[from] io::Error),
    #[error("a regular archive file is required")]
    NotRegular,
    #[error("archive exceeds the {MAX_ARCHIVE_BYTES}-byte limit")]
    ArchiveTooLarge,
    #[error("archive length changed while reading")]
    LengthChanged,
    #[error("expected a single-entry ZIP32 directory with no archive comment")]
    Directory,
    #[error("invalid ZIP structure")]
    Zip(#[from] zip::result::ZipError),
    #[error("expected a flat Post_AdressdatenYYYYMMDD.csv member")]
    MemberName,
    #[error("expected a regular, unencrypted stored or deflated member")]
    MemberType,
    #[error("member size is outside 1..={MAX_MEMBER_BYTES} bytes")]
    MemberTooLargeOrEmpty,
    #[error("ZIP data descriptors are unsupported")]
    DataDescriptor,
    #[error("member data does not occupy the declared byte range")]
    MemberLayout,
    #[error("member size differs from the ZIP directory")]
    MemberLength,
    #[error(transparent)]
    Record(#[from] InspectError),
}

#[derive(Debug, Clone, Copy, Eq, PartialEq)]
pub struct Sha256Digest(pub [u8; 32]);

impl fmt::Display for Sha256Digest {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        for byte in self.0 {
            write!(f, "{byte:02x}")?;
        }
        Ok(())
    }
}

#[derive(Debug)]
pub struct ArchiveInspection {
    pub archive_name: OsString,
    pub archive_bytes: u64,
    pub archive_sha256: Sha256Digest,
    pub member_name: String,
    pub member_bytes: u64,
    pub member_sha256: Sha256Digest,
    pub inspection: Inspection,
}

impl fmt::Display for ArchiveInspection {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        writeln!(
            f,
            "archive_name={}",
            self.archive_name.as_encoded_bytes().escape_ascii()
        )?;
        writeln!(f, "archive_bytes={}", self.archive_bytes)?;
        writeln!(f, "archive_sha256={}", self.archive_sha256)?;
        writeln!(f, "member_name={}", self.member_name)?;
        writeln!(f, "member_bytes={}", self.member_bytes)?;
        writeln!(f, "member_sha256={}", self.member_sha256)?;
        self.inspection.fmt(f)
    }
}

/// Hash and parse the same bounded copy of the compressed bytes. The expanded
/// member can be considerably larger and is read through a fixed-size buffer.
pub fn inspect_archive(path: &Path) -> Result<ArchiveInspection, ArchiveError> {
    // A FIFO can block inside open(), before the handle's type can be checked.
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(path)?;
    let metadata = file.metadata()?;
    if !metadata.is_file() {
        return Err(ArchiveError::NotRegular);
    }
    let size = metadata.len();
    if size > MAX_ARCHIVE_BYTES {
        return Err(ArchiveError::ArchiveTooLarge);
    }
    let mut bytes = Vec::with_capacity(size as usize + 1);
    file.take(size + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 != size {
        return Err(ArchiveError::LengthChanged);
    }
    inspect_snapshot(path.file_name().ok_or(ArchiveError::NotRegular)?, &bytes)
}

// Check the classic end record before letting the ZIP library allocate its
// directory index. Directory lengths include all name, extra and comment bytes.
fn check_directory(bytes: &[u8]) -> Result<(usize, &[u8]), ArchiveError> {
    let end = bytes.last_chunk::<22>().ok_or(ArchiveError::Directory)?;
    if &end[..12] != b"PK\x05\x06\0\0\0\0\x01\0\x01\0" || end[20..] != [0, 0] {
        return Err(ArchiveError::Directory);
    }
    let size = u32::from_le_bytes([end[12], end[13], end[14], end[15]]) as usize;
    let start = u32::from_le_bytes([end[16], end[17], end[18], end[19]]) as usize;
    let directory = bytes
        .get(start..bytes.len() - end.len())
        .ok_or(ArchiveError::Directory)?;
    if !(46..=MAX_DIRECTORY_BYTES).contains(&size)
        || directory.len() != size
        || !directory.starts_with(b"PK\x01\x02")
    {
        return Err(ArchiveError::Directory);
    }
    // General-purpose flag bit 3 declares a descriptor after the compressed data.
    if directory[8] & 0x08 != 0 {
        return Err(ArchiveError::DataDescriptor);
    }
    let length = |at| usize::from(u16::from_le_bytes([directory[at], directory[at + 1]]));
    let name = length(28);
    let extra = length(30);
    let comment = length(32);
    if 46 + name + extra + comment != size
        || length(34) != 0
        || directory.get(size - 20..size - 16) == Some(b"PK\x06\x07")
    {
        return Err(ArchiveError::Directory);
    }
    let name = &directory[46..46 + name];
    if !matches_member_name(name) {
        return Err(ArchiveError::MemberName);
    }
    Ok((start, name))
}

fn matches_member_name(name: &[u8]) -> bool {
    name.strip_prefix(b"Post_Adressdaten")
        .and_then(|tail| tail.strip_suffix(b".csv"))
        .is_some_and(|date| date.len() == 8 && date.iter().all(u8::is_ascii_digit))
}

struct DigestReader<R> {
    inner: R,
    digest: Sha256,
    count: u64,
}

impl<R: Read> Read for DigestReader<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        let count = self.inner.read(buf)?;
        self.digest.update(&buf[..count]);
        self.count += count as u64;
        Ok(count)
    }
}

fn inspect_snapshot(name: &OsStr, bytes: &[u8]) -> Result<ArchiveInspection, ArchiveError> {
    let (start, raw_name) = check_directory(bytes)?;
    let directory = start as u64;
    let mut archive = ZipArchive::with_config(
        Config {
            archive_offset: ArchiveOffset::Known(0),
        },
        Cursor::new(bytes),
    )?;
    if archive.len() != 1 || archive.central_directory_start() != directory {
        return Err(ArchiveError::Directory);
    }
    let member =
        archive.by_index_with_options(0, ZipReadOptions::new().enforce_header_consistency(true))?;
    if member.name_raw() != raw_name || member.name()?.as_bytes() != raw_name {
        return Err(ArchiveError::MemberName);
    }
    let regular = match member.system() {
        // Only read-only, hidden, system and archive bits apply to a DOS data file.
        System::Dos => member.external_attributes() & !0x27 == 0,
        System::Unix => member
            .unix_mode()
            .is_some_and(|mode| matches!(mode & 0o170000, 0 | 0o100000)),
        _ => false,
    };
    if !regular
        || !member.is_file()
        || member.encrypted()
        || !matches!(
            member.compression(),
            CompressionMethod::Stored | CompressionMethod::Deflated
        )
    {
        return Err(ArchiveError::MemberType);
    }
    let size = member.size();
    if !(1..=MAX_MEMBER_BYTES).contains(&size) {
        return Err(ArchiveError::MemberTooLargeOrEmpty);
    }
    // Only one local entry, followed immediately by the directory. Reject
    // prefixes, unindexed members, overlaps and trailing descriptors.
    if member.header_start() != 0
        || member
            .data_start()
            .and_then(|s| s.checked_add(member.compressed_size()))
            != Some(directory)
    {
        return Err(ArchiveError::MemberLayout);
    }
    let member_name = member.name()?.into_owned();
    let mut reader = DigestReader {
        inner: member.take(size + 1),
        digest: Sha256::new(),
        count: 0,
    };
    // inspect reads through EOF on success, triggering the ZIP reader's CRC check.
    let inspection = inspect(BufReader::new(&mut reader))?;
    if reader.count != size {
        return Err(ArchiveError::MemberLength);
    }
    Ok(ArchiveInspection {
        archive_name: name.to_owned(),
        archive_bytes: bytes.len() as u64,
        archive_sha256: Sha256Digest(Sha256::digest(bytes).into()),
        member_name,
        member_bytes: reader.count,
        member_sha256: Sha256Digest(reader.digest.finalize().into()),
        inspection,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use zip::ZipWriter;
    use zip::write::SimpleFileOptions;

    const NAME: &str = "Post_Adressdaten20440201.csv";
    const BODY: &[u8] = b"00;20440229;000003\r\n06;1;2;;;J;N;\r\n";

    fn fixture(entries: &[(&str, &[u8])], method: CompressionMethod) -> Vec<u8> {
        let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
        for &(name, data) in entries {
            zip.start_file(
                name,
                SimpleFileOptions::default().compression_method(method),
            )
            .unwrap();
            zip.write_all(data).unwrap();
        }
        zip.finish().unwrap().into_inner()
    }

    fn check(bytes: &[u8]) -> Result<ArchiveInspection, ArchiveError> {
        inspect_snapshot(OsStr::new("test\n.zip"), bytes)
    }

    fn stored() -> Vec<u8> {
        fixture(&[(NAME, BODY)], CompressionMethod::Stored)
    }

    #[test]
    fn reads_stored_and_deflated_members_to_eof() {
        for method in [CompressionMethod::Stored, CompressionMethod::Deflated] {
            let bytes = fixture(&[(NAME, BODY)], method);
            let report = check(&bytes).unwrap();
            assert_eq!(report.archive_bytes, bytes.len() as u64);
            assert_eq!(report.member_bytes, BODY.len() as u64);
            assert_eq!(report.member_name, NAME);
            assert_eq!(report.inspection.total(), 2);
            assert_eq!(report.inspection.effective_date, "20440229");
            assert_eq!(
                report.member_sha256.to_string(),
                "f3f05398b4baefa96858e59071b80373cf7ae416883512c367ff066bbed36682"
            );
            assert!(report.to_string().starts_with("archive_name=test\\n.zip\n"));
        }
    }

    #[test]
    fn file_entry_point_preserves_input_and_checks_limits_before_reading() {
        let dir = std::env::temp_dir();
        assert!(matches!(
            inspect_archive(&dir),
            Err(ArchiveError::NotRegular)
        ));
        let path = dir.join(format!(
            "swiss-address-archive-test-{}.zip",
            std::process::id()
        ));
        let file = std::fs::File::create_new(&path).unwrap();
        let bytes = stored();
        (&file).write_all(&bytes).unwrap();
        let result = inspect_archive(&path);
        let preserved = std::fs::read(&path).unwrap();
        file.set_len(MAX_ARCHIVE_BYTES + 1).unwrap();
        let oversized = inspect_archive(&path);
        std::fs::remove_file(&path).unwrap();
        assert_eq!(result.unwrap().member_bytes, BODY.len() as u64);
        assert_eq!(preserved, bytes);
        assert!(matches!(oversized, Err(ArchiveError::ArchiveTooLarge)));
    }

    #[test]
    fn rejects_ambiguous_or_unrecognized_directory() {
        for bytes in [
            fixture(&[], CompressionMethod::Stored),
            fixture(
                &[(NAME, BODY), ("Post_Adressdaten20440202.csv", BODY)],
                CompressionMethod::Stored,
            ),
            fixture(
                &[("../Post_Adressdaten20440201.csv", BODY)],
                CompressionMethod::Stored,
            ),
            fixture(
                &[("Post_Adressdaten20440X01.csv", BODY)],
                CompressionMethod::Stored,
            ),
            b"unrecognized bytes".to_vec(),
        ] {
            assert!(check(&bytes).is_err());
        }
        let mut bytes = stored();
        bytes.pop();
        assert!(check(&bytes).is_err());
        let mut bytes = stored();
        let end = bytes.len() - 22;
        bytes[end + 12..end + 16].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(matches!(check(&bytes), Err(ArchiveError::Directory)));
    }

    #[test]
    fn rejects_nonregular_and_unsupported_members() {
        let mut bytes = stored();
        let (dir, _) = check_directory(&bytes).unwrap();
        // Unix FIFO mode in the central directory.
        bytes[dir + 5] = System::Unix as u8;
        bytes[dir + 38..dir + 42].copy_from_slice(&(0o010600_u32 << 16).to_le_bytes());
        assert!(matches!(check(&bytes), Err(ArchiveError::MemberType)));
        for (local_offset, central_offset, value) in [(6, 8, 1_u16), (8, 10, 12_u16)] {
            let mut bytes = stored();
            bytes[local_offset..local_offset + 2].copy_from_slice(&value.to_le_bytes());
            bytes[dir + central_offset..dir + central_offset + 2]
                .copy_from_slice(&value.to_le_bytes());
            assert!(check(&bytes).is_err());
        }
    }

    #[test]
    fn rejects_descriptor_flag_even_when_the_payload_and_directory_are_valid() {
        let mut bytes = stored();
        assert_eq!(check(&bytes).unwrap().member_bytes, BODY.len() as u64);
        let (directory, _) = check_directory(&bytes).unwrap();
        // Mark both headers as streamed. The payload, central CRC and central
        // sizes remain correct, but the directory follows without a descriptor.
        bytes[6] |= 0x08;
        bytes[directory + 8] |= 0x08;
        bytes[14..26].fill(0);
        assert!(matches!(check(&bytes), Err(ArchiveError::DataDescriptor)));
    }

    #[test]
    fn rejects_corruption_and_inconsistent_headers() {
        let mut bytes = stored();
        let body_offset = bytes.windows(BODY.len()).position(|w| w == BODY).unwrap();
        bytes[body_offset + 15] = b'9'; // The modified header still parses.
        assert!(matches!(
            check(&bytes),
            Err(ArchiveError::Record(InspectError::Read { .. }))
        ));
        let mut bytes = stored();
        bytes[30] = b'X'; // Local file name disagrees with the directory.
        assert!(matches!(check(&bytes), Err(ArchiveError::Zip(_))));
        let oversized = (MAX_MEMBER_BYTES as u32 + 1).to_le_bytes();
        let mut bytes = stored();
        let (dir, _) = check_directory(&bytes).unwrap();
        bytes[22..26].copy_from_slice(&oversized);
        bytes[dir + 24..dir + 28].copy_from_slice(&oversized);
        assert!(matches!(
            check(&bytes),
            Err(ArchiveError::MemberTooLargeOrEmpty)
        ));
    }

    #[test]
    fn enforces_declared_expanded_lengths_and_member_validation() {
        for length in [BODY.len() - 1, BODY.len() + 1] {
            let mut bytes = fixture(&[(NAME, BODY)], CompressionMethod::Deflated);
            let (dir, _) = check_directory(&bytes).unwrap();
            let size = (length as u32).to_le_bytes();
            bytes[22..26].copy_from_slice(&size);
            bytes[dir + 24..dir + 28].copy_from_slice(&size);
            assert!(check(&bytes).is_err());
        }
        let malformed = fixture(&[(NAME, b"00;bad;0\r\n")], CompressionMethod::Deflated);
        assert!(matches!(
            check(&malformed),
            Err(ArchiveError::Record(InspectError::Invalid {
                record: 1,
                ..
            }))
        ));
    }
}
