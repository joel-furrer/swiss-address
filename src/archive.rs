//! Inspect the ZIP32 sorting-directory delivery without extracting member files.
use std::ffi::{OsStr, OsString};
use std::fmt;
use std::fs::OpenOptions;
use std::io::{self, BufReader, Cursor, Read};
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;

use flate2::{Crc, Decompress, FlushDecompress, Status};
use sha2::{Digest, Sha256};
use thiserror::Error;
use zip::read::{ArchiveOffset, Config};
use zip::{CompressionMethod, System, ZipArchive, ZipReadOptions};

use crate::{InspectError, Inspection, inspect_rows, record::DirectoryRecord};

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
    #[error("ZIP64 member metadata is outside the supported ZIP32 profile")]
    Zip64,
    #[error("invalid or unsupported ZIP structure")]
    Zip(#[from] zip::result::ZipError),
    #[error("expected a flat Post_AdressdatenYYYYMMDD.csv member")]
    MemberName,
    #[error("expected a regular, unencrypted stored or deflated member")]
    MemberType,
    #[error("member size is outside 1..={MAX_MEMBER_BYTES} bytes")]
    MemberTooLargeOrEmpty,
    #[error("unsupported ZIP member flags")]
    MemberFlags,
    #[error("ZIP data descriptors are unsupported")]
    DataDescriptor,
    #[error("member data does not occupy the declared byte range")]
    MemberLayout,
    #[error("member size differs from the ZIP directory")]
    MemberLength,
    #[error("expanded member CRC-32 differs from the ZIP directory")]
    MemberChecksum,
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
    visit_archive(path, &mut |_| Ok(()))
}

pub(crate) fn visit_archive(
    path: &Path,
    visit: &mut impl FnMut(&DirectoryRecord<'_>) -> io::Result<()>,
) -> Result<ArchiveInspection, ArchiveError> {
    let bytes = snapshot(path)?;
    inspect_snapshot(
        path.file_name().ok_or(ArchiveError::NotRegular)?,
        &bytes,
        visit,
    )
}

pub fn snapshot(path: &Path) -> Result<Vec<u8>, ArchiveError> {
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
    Ok(bytes)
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
    // The library compares flags that affect its own decoder. Our narrower
    // profile must also exclude other formats such as compressed patch data.
    for header in [&bytes[6..10], &directory[8..12]] {
        let flags = u16::from_le_bytes([header[0], header[1]]);
        let method = u16::from_le_bytes([header[2], header[3]]);
        if flags & 0x08 != 0 {
            return Err(ArchiveError::DataDescriptor);
        }
        // A UTF-8 name and DEFLATE's two compression-level bits are supported.
        let allowed = if method == 8 { 0x0806 } else { 0x0800 };
        if flags & !allowed != 0 {
            return Err(ArchiveError::MemberFlags);
        }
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
    check_zip32_extra(&directory[46 + name..46 + name + extra])?;
    let name = &directory[46..46 + name];
    if !matches_member_name(name) {
        return Err(ArchiveError::MemberName);
    }
    Ok((start, name))
}

// A small ZIP64 member can still have a classic end-of-directory record.
fn check_zip32_extra(mut extra: &[u8]) -> Result<(), ArchiveError> {
    while !extra.is_empty() {
        let (header, fields) = extra
            .split_first_chunk::<4>()
            .ok_or(ArchiveError::Directory)?;
        if u16::from_le_bytes([header[0], header[1]]) == 1 {
            return Err(ArchiveError::Zip64);
        }
        let size = usize::from(u16::from_le_bytes([header[2], header[3]]));
        extra = fields.get(size..).ok_or(ArchiveError::Directory)?;
    }
    Ok(())
}

fn matches_member_name(name: &[u8]) -> bool {
    name.strip_prefix(b"Post_Adressdaten")
        .and_then(|tail| tail.strip_suffix(b".csv"))
        .and_then(|date| std::str::from_utf8(date).ok())
        .is_some_and(|date| crate::domain::effective_date(date).is_ok())
}

// The high-level ZIP reader checks expanded data but does not expose whether
// the final DEFLATE block consumed the entire declared compressed range.
struct DeflateMember<'a> {
    input: &'a [u8],
    decoder: Decompress,
    finished: bool,
}

impl Read for DeflateMember<'_> {
    fn read(&mut self, output: &mut [u8]) -> io::Result<usize> {
        if self.finished || output.is_empty() {
            return Ok(0);
        }
        loop {
            let before_in = self.decoder.total_in();
            let before_out = self.decoder.total_out();
            let status = self
                .decoder
                .decompress(self.input, output, FlushDecompress::None)?;
            // The deltas fit the input and output slices passed to this call.
            let consumed = (self.decoder.total_in() - before_in) as usize;
            let produced = (self.decoder.total_out() - before_out) as usize;
            self.input = &self.input[consumed..];
            if status == Status::StreamEnd {
                if !self.input.is_empty() {
                    return Err(io::Error::new(
                        io::ErrorKind::InvalidData,
                        "bytes follow the final DEFLATE block",
                    ));
                }
                self.finished = true;
                return Ok(produced);
            }
            if produced != 0 {
                return Ok(produced);
            }
            if consumed == 0 {
                return Err(io::Error::new(
                    io::ErrorKind::UnexpectedEof,
                    "incomplete DEFLATE stream",
                ));
            }
        }
    }
}

struct DigestReader<R> {
    inner: R,
    digest: Sha256,
    crc: Crc,
    count: u64,
}

impl<R: Read> Read for DigestReader<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        let count = self.inner.read(buf)?;
        self.digest.update(&buf[..count]);
        self.crc.update(&buf[..count]);
        self.count += count as u64;
        Ok(count)
    }
}

/// Visit validated records from the bounded snapshot. Commit no writes until
/// this call has successfully checked the entire member and its checksum.
pub fn inspect_snapshot(
    name: &OsStr,
    bytes: &[u8],
    visit: &mut impl FnMut(&DirectoryRecord<'_>) -> io::Result<()>,
) -> Result<ArchiveInspection, ArchiveError> {
    if bytes.len() as u64 > MAX_ARCHIVE_BYTES {
        return Err(ArchiveError::ArchiveTooLarge);
    }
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
    if !regular || !member.is_file() || member.encrypted() {
        return Err(ArchiveError::MemberType);
    }
    let size = member.size();
    if !(1..=MAX_MEMBER_BYTES).contains(&size) {
        return Err(ArchiveError::MemberTooLargeOrEmpty);
    }
    // Only one local entry, followed immediately by the directory. Reject
    // prefixes, unindexed members, overlaps and trailing descriptors.
    let data_start = member.data_start().ok_or(ArchiveError::MemberLayout)?;
    if member.header_start() != 0
        || data_start.checked_add(member.compressed_size()) != Some(directory)
    {
        return Err(ArchiveError::MemberLayout);
    }
    let data_start = usize::try_from(data_start).map_err(|_| ArchiveError::MemberLayout)?;
    // Header consistency was checked above. Confirm the literal local name too,
    // then inspect its local-only extra fields before interpreting the payload.
    let name_end = 30 + raw_name.len();
    if bytes.get(30..name_end) != Some(raw_name)
        || bytes.get(26..28) != Some(&(raw_name.len() as u16).to_le_bytes())
    {
        return Err(ArchiveError::MemberName);
    }
    check_zip32_extra(
        bytes
            .get(name_end..data_start)
            .ok_or(ArchiveError::MemberLayout)?,
    )?;
    let payload = bytes
        .get(data_start..start)
        .ok_or(ArchiveError::MemberLayout)?;
    let member_name = member.name()?.into_owned();
    let (member_sha256, inspection) = match member.compression() {
        CompressionMethod::Stored if payload.len() as u64 == size => {
            inspect_payload(payload, size, member.crc32(), visit)?
        }
        CompressionMethod::Stored => return Err(ArchiveError::MemberLength),
        CompressionMethod::Deflated => inspect_payload(
            DeflateMember {
                input: payload,
                decoder: Decompress::new(false),
                finished: false,
            },
            size,
            member.crc32(),
            visit,
        )?,
        _ => return Err(ArchiveError::MemberType),
    };
    Ok(ArchiveInspection {
        archive_name: name.to_owned(),
        archive_bytes: bytes.len() as u64,
        archive_sha256: Sha256Digest(Sha256::digest(bytes).into()),
        member_name,
        member_bytes: size,
        member_sha256,
        inspection,
    })
}

fn inspect_payload(
    reader: impl Read,
    size: u64,
    crc32: u32,
    visit: &mut impl FnMut(&DirectoryRecord<'_>) -> io::Result<()>,
) -> Result<(Sha256Digest, Inspection), ArchiveError> {
    let mut reader = DigestReader {
        inner: reader.take(size + 1),
        digest: Sha256::new(),
        crc: Crc::new(),
        count: 0,
    };
    let inspection = inspect_rows(BufReader::new(&mut reader), visit)?;
    if reader.count != size {
        return Err(ArchiveError::MemberLength);
    }
    if reader.crc.sum() != crc32 {
        return Err(ArchiveError::MemberChecksum);
    }
    Ok((Sha256Digest(reader.digest.finalize().into()), inspection))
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
        inspect_snapshot(OsStr::new("test\n.zip"), bytes, &mut |_| Ok(()))
    }

    fn stored() -> Vec<u8> {
        fixture(&[(NAME, BODY)], CompressionMethod::Stored)
    }

    #[test]
    fn independent_comparison_requires_the_exact_archive_and_stage() {
        use crate::verification::compare_source;
        let dir = std::env::temp_dir().join(format!("swiss-verify-{}", std::process::id()));
        std::fs::create_dir(&dir).unwrap();
        let path = dir.join("source.zip");
        let bytes = fixture(&[(NAME, BODY)], CompressionMethod::Deflated);
        std::fs::write(&path, &bytes).unwrap();
        crate::stage::stage_tables(&path, &dir.join("stage")).unwrap();
        let manifest = std::fs::read(dir.join("stage/manifest")).unwrap();
        std::fs::remove_dir_all(dir).unwrap();

        let name = OsStr::new("source.zip");
        let result = compare_source(name, &bytes, &manifest).unwrap();
        assert_eq!(result.counts, [1, 0, 0, 0, 0, 0, 1, 0, 0]);
        // The global position, two NULLs and a final NULL all participate.
        let expected: [u8; 32] = Sha256::digest(b"2:31:32:-:-:4A:4E:-\n").into();
        assert_eq!(result.hashes[6], expected);
        assert_ne!(
            result.hashes[6],
            <[u8; 32]>::from(Sha256::digest(b"1:31:32:-:-:4A:4E:-\n"))
        );
        let altered = fixture(
            &[(NAME, b"00;20440229;000003\r\n06;1;3;;;J;N;\r\n")],
            CompressionMethod::Deflated,
        );
        assert!(compare_source(name, &altered, &manifest).is_err());
        assert!(compare_source(OsStr::new("other.zip"), &bytes, &manifest).is_err());
        let mut wrong = manifest.clone();
        let end = wrong.len() - 2;
        wrong[end] ^= 1;
        assert!(compare_source(name, &bytes, &wrong).is_err());
        assert!(compare_source(name, &bytes, &manifest[..end]).is_err());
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
    fn member_name_has_a_calendar_date_independent_of_the_effective_date() {
        for (name, valid) in [
            ("Post_Adressdaten20000229.csv", true),
            ("Post_Adressdaten19000229.csv", false),
            ("Post_Adressdaten20261302.csv", false),
        ] {
            let bytes = fixture(&[(name, BODY)], CompressionMethod::Stored);
            if valid {
                assert_eq!(check(&bytes).unwrap().inspection.effective_date, "20440229");
            } else {
                assert!(matches!(check(&bytes), Err(ArchiveError::MemberName)));
            }
        }
    }

    #[test]
    fn deflate_eof_requires_a_complete_member_and_accepts_padding_bits() {
        // A single stored DEFLATE block with one literal and unused alignment bits.
        let valid = [0xf9, 1, 0, 0xfe, 0xff, b'x'];
        for (input, expected) in [
            (valid.as_slice(), None),
            (&valid[..5], Some(io::ErrorKind::UnexpectedEof)),
            (
                &[valid.as_slice(), &[0]].concat(),
                Some(io::ErrorKind::InvalidData),
            ),
        ] {
            let mut decoder = DeflateMember {
                input,
                decoder: Decompress::new(false),
                finished: false,
            };
            let mut plain = Vec::new();
            let result = decoder.read_to_end(&mut plain);
            assert_eq!(result.err().map(|err| err.kind()), expected);
            if expected.is_none() {
                assert_eq!(plain, b"x");
                assert_eq!(decoder.read(&mut [0]).unwrap(), 0);
            }
        }
    }

    #[test]
    fn zip32_excludes_per_entry_zip64_even_for_a_small_file() {
        let mut writer = ZipWriter::new(Cursor::new(Vec::new()));
        writer
            .start_file(
                NAME,
                SimpleFileOptions::default()
                    .compression_method(CompressionMethod::Stored)
                    .large_file(true),
            )
            .unwrap();
        writer.write_all(BODY).unwrap();
        let bytes = writer.finish().unwrap().into_inner();
        assert!(matches!(check(&bytes), Err(ArchiveError::Zip64)));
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
    fn no_strict_prefix_of_a_valid_archive_is_a_complete_delivery() {
        for method in [CompressionMethod::Stored, CompressionMethod::Deflated] {
            let bytes = fixture(&[(NAME, BODY)], method);
            assert!(check(&bytes).is_ok());
            for end in 0..bytes.len() {
                assert!(check(&bytes[..end]).is_err(), "{method:?} ended at {end}");
            }
        }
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
    fn checks_general_purpose_flags_in_both_member_headers() {
        for patch_local in [false, true] {
            let mut bytes = stored();
            let (directory, _) = check_directory(&bytes).unwrap();
            bytes[if patch_local { 6 } else { directory + 8 }] |= 0x20;
            assert!(matches!(check(&bytes), Err(ArchiveError::MemberFlags)));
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
        assert!(matches!(check(&bytes), Err(ArchiveError::MemberChecksum)));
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
        for (method, length) in [
            (CompressionMethod::Deflated, BODY.len() - 1),
            (CompressionMethod::Deflated, BODY.len() + 1),
            (CompressionMethod::Stored, BODY.len() + 1),
        ] {
            let mut bytes = fixture(&[(NAME, BODY)], method);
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
