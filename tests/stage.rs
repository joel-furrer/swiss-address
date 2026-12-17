use std::{
    fs,
    io::{Cursor, Write},
    os::unix::fs::PermissionsExt,
};
use swiss_address::stage::stage_archive;
use zip::{CompressionMethod, ZipWriter, write::SimpleFileOptions};

#[test]
fn stages_quoted_utf8_and_nulls_only_after_verifying_eof() {
    let parent = std::env::temp_dir().join(format!("swiss-stage-test-{}", std::process::id()));
    fs::create_dir(&parent).unwrap();
    let archive = parent.join("input.zip");
    let header = b"00;20440229;007\r\n";
    let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
    zip.start_file(
        "Post_Adressdaten20440102.csv",
        SimpleFileOptions::default().compression_method(CompressionMethod::Stored),
    )
    .unwrap();
    zip.write_all(header).unwrap();
    zip.write_all(b"07;001;2;M\xe9, \"Nord\";2\r\n06;03;1;;;J;;\r\n")
        .unwrap();
    let bytes = zip.finish().unwrap().into_inner();
    fs::write(&archive, &bytes).unwrap();
    let cancelled = parent.join("cancelled");
    let calls = std::cell::Cell::new(0);
    let interrupted =
        swiss_address::stage::stage_tables_until_cancelled(&archive, &cancelled, || {
            calls.set(calls.get() + 1);
            calls.get() == 2
        });
    assert!(interrupted.is_err());
    assert!(!cancelled.join("manifest").exists());
    let stage = parent.join("success");
    let report = stage_archive(&archive, &stage).unwrap();
    assert_eq!(report.inspection.total(), 3);
    assert_eq!(
        fs::read_to_string(stage.join("07.del")).unwrap(),
        "2,\"001\",\"2\",\"Mé, \"\"Nord\"\"\",\"2\"\n"
    );
    assert_eq!(
        fs::read_to_string(stage.join("06.del")).unwrap(),
        "3,\"03\",\"1\",,,\"J\",,\n"
    );
    assert!(
        fs::read_to_string(stage.join("manifest"))
            .unwrap()
            .contains("records=3\n")
    );
    assert_eq!(
        fs::metadata(&stage).unwrap().permissions().mode() & 0o077,
        0
    );
    assert!(stage_archive(&archive, &stage).is_err());
    let bad = parent.join("corrupt");
    let mut corrupt = bytes;
    let offset = corrupt
        .windows(header.len())
        .position(|w| w == header)
        .unwrap();
    corrupt[offset + 2 + 1 + 8 + 1] = b'1'; // Still a valid row, CRC differs at EOF.
    fs::write(&archive, corrupt).unwrap();
    assert!(stage_archive(&archive, &bad).is_err());
    assert!(!bad.join("manifest").exists());
    fs::remove_dir_all(parent).unwrap();
}
