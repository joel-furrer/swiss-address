use std::io::{self, BufReader, Cursor, Read};
use std::process::{Command, Stdio};
use swiss_address::schema::SchemaError;
use swiss_address::{InspectError, MAX_RECORD_BYTES, RecordError, RecordKind, inspect};

const HEADER: &[u8] = b"00;20440229;000007\r\n";
const ROUTE: &[u8] = b"08;1;123400;123400;0;0;0;\r\n";

fn invalid(input: &[u8]) -> (u64, RecordError) {
    match inspect(input).unwrap_err() {
        InspectError::Invalid { record, cause } => (record, cause),
        other => panic!("unexpected error: {other}"),
    }
}

#[test]
fn counts_are_independent_of_input_chunk_boundaries() {
    let fixture = [
        HEADER,
        b"01;1;2;10;1234;00;1234;Cit\xe9;Cit\xe9;VD;2;;;20440229;123400;J\r\n",
        b"02;1;001;2;2;Nom;Nom\r\n",
        b"03;2;Cit\xe9;VD;0\r\n",
        b"04;3;1;Rue;Rue;Rue;Rue;1;2;J;;\r\n",
        b"05;4;3;4;Nom;Nom;Nom;Nom;1;2\r\n",
        b"06;5;3;;a;J;N;\r\n",
        b"07;6;5;L\x92\x9cuvre \"A\";2\r\n",
        ROUTE,
    ]
    .concat();
    for capacity in 1..=fixture.len() {
        let result = inspect(BufReader::with_capacity(capacity, fixture.as_slice())).unwrap();
        assert_eq!(result.effective_date, "20440229");
        assert_eq!(result.edition_code, "000007");
        assert_eq!(result.total(), 9);
        for kind in RecordKind::ALL {
            assert_eq!(result.count(kind), 1);
        }
    }
}

#[test]
fn rejects_missing_misplaced_and_repeated_headers() {
    assert!(matches!(invalid(b""), (1, RecordError::HeaderPosition)));
    assert!(matches!(invalid(HEADER), (2, RecordError::MissingData)));
    assert!(matches!(invalid(ROUTE), (1, RecordError::HeaderPosition)));
    assert!(matches!(
        invalid(&[HEADER, HEADER].concat()),
        (2, RecordError::HeaderPosition)
    ));
}

#[test]
fn rejects_malformed_records_without_printing_fields() {
    assert!(matches!(
        invalid(&[HEADER, b"03;1;priv\0ate;VD;0\r\n"].concat()),
        (2, RecordError::NullByte { column: 10 })
    ));
    for row in [
        b"03;1;private;VD;0\n".as_slice(),
        b"03;1;private;VD;0",
        b"03;1;pri\rvate;VD;0\r\n",
    ] {
        assert!(matches!(
            invalid(&[HEADER, row].concat()),
            (2, RecordError::LineEnding)
        ));
    }
    for row in [
        b"07;1;2;private\r\n".as_slice(),
        b"07;1;2;private;2;extra\r\n",
    ] {
        let (_, cause) = invalid(&[HEADER, row].concat());
        assert!(matches!(
            cause,
            RecordError::Field(SchemaError::FieldCount {
                kind: RecordKind::BuildingAlias,
                ..
            })
        ));
        assert!(!cause.to_string().contains("private"));
    }
    assert!(matches!(
        invalid(&[HEADER, b"10;private\r\n"].concat()),
        (2, RecordError::UnsupportedTag)
    ));
    assert!(matches!(
        invalid(&[HEADER, b"07;1;2;\x81;2\r\n"].concat()),
        (2, RecordError::Encoding { column: 8 })
    ));
    assert!(matches!(
        invalid(&[HEADER, b"06;1;2;1;;X;N;\r\n"].concat()),
        (2, RecordError::Domain(_))
    ));
}

#[test]
fn record_size_limit_includes_crlf_and_bounds_reads_without_a_delimiter() {
    let mut exact = b"03;1;".to_vec();
    exact.resize(MAX_RECORD_BYTES - b";VD;0\r\n".len(), b'a');
    exact.extend_from_slice(b";VD;0\r\n");
    assert!(matches!(
        invalid(&[HEADER, &exact].concat()),
        (
            2,
            RecordError::Field(SchemaError::Width {
                field: "GEMEINDENAME",
                ..
            })
        )
    ));
    exact.insert(5, b'a');
    assert!(matches!(
        invalid(&[HEADER, &exact].concat()),
        (2, RecordError::TooLong)
    ));
    let oversized = vec![b'x'; MAX_RECORD_BYTES * 8];
    let mut cursor = Cursor::new(oversized);
    assert!(matches!(
        inspect(&mut cursor),
        Err(InspectError::Invalid {
            record: 1,
            cause: RecordError::TooLong
        })
    ));
    assert_eq!(cursor.position(), MAX_RECORD_BYTES as u64 + 1);
}

struct FailingInput;

impl Read for FailingInput {
    fn read(&mut self, _: &mut [u8]) -> io::Result<usize> {
        Err(io::Error::other("synthetic failure"))
    }
}

#[test]
fn reports_an_io_failure_after_a_valid_record() {
    let error = inspect(BufReader::new(HEADER.chain(FailingInput))).unwrap_err();
    assert!(
        matches!(&error, InspectError::Read { record: 2, source } if source.kind() == io::ErrorKind::Other)
    );
}

#[test]
fn cli_reports_only_complete_results() {
    use std::io::Write;
    let run = |input: &[u8]| {
        let mut child = Command::new(env!("CARGO_BIN_EXE_swiss-address"))
            .args(["inspect", "-"])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        child.stdin.take().unwrap().write_all(input).unwrap();
        child.wait_with_output().unwrap()
    };
    let good = run(&[HEADER, ROUTE].concat());
    assert!(good.status.success());
    assert!(
        String::from_utf8(good.stdout)
            .unwrap()
            .contains("records=2\n")
    );
    let bad = run(&[HEADER, ROUTE, b"07;private\r\n"].concat());
    assert!(!bad.status.success());
    assert!(bad.stdout.is_empty());
    let diagnostic = String::from_utf8(bad.stderr).unwrap();
    assert!(diagnostic.contains("record 3"));
    assert!(!diagnostic.contains("private"));
}

#[test]
fn lending_reader_preserves_lexical_fields_and_ends_after_a_failure() {
    use swiss_address::{SortingReader, record::RecordProjection};
    let bytes = [
        HEADER,
        b"03;002;Cit\xe9;VD;0\r\n",
        b"03;;bad;VD;0\r\n",
        ROUTE,
    ]
    .concat();
    let mut reader = SortingReader::new(bytes.as_slice()).unwrap();
    assert!(matches!(
        reader.next_record().unwrap().unwrap().projection(),
        RecordProjection::Header(_)
    ));
    let row = reader.next_record().unwrap().unwrap();
    assert_eq!(row.fields(), ["03", "002", "Cité", "VD", "0"]);
    assert!(matches!(row.projection(), RecordProjection::Municipality { id, .. } if id.get() == 2));
    assert!(matches!(
        reader.next_record(),
        Err(InspectError::Invalid { record: 3, .. })
    ));
    assert!(reader.next_record().unwrap().is_none());
}

#[test]
fn lending_reader_reaches_eof_only_after_the_complete_delivery() {
    use swiss_address::SortingReader;
    let bytes = [HEADER, ROUTE].concat();
    let mut reader = SortingReader::new(bytes.as_slice()).unwrap();
    for expected in [RecordKind::Header, RecordKind::DeliveryRoute] {
        assert_eq!(reader.next_record().unwrap().unwrap().kind(), expected);
    }
    assert!(reader.next_record().unwrap().is_none());
    assert!(reader.next_record().unwrap().is_none());
}

#[test]
fn postal_office_width_and_official_flags_follow_the_sorting_guide() {
    let locality = "01;1;2;10;1234;00;1234;Test;Test;VD;2;;;20440229;123400;J";
    let street = "04;3;1;Rue;Rue;Rue;Rue;1;2;J;;";
    for (record, field) in [
        (locality.replace(";123400;", ";1;"), "PLZ_BRIEFZUST"),
        (locality.replace(";J", ";X"), "PLZ_COFF"),
        (locality.replace(";10;", ";80;"), "PLZ_COFF"),
        (street.replace(";J;;", ";X;;"), "STRBEZ_COFF"),
        (street.replace(";J;;", ";J;N;"), "STR_GANZFACH"),
        (street.replace(";1;2;J;;", ";2;2;J;X;"), "STR_GANZFACH"),
    ] {
        let (number, error) = invalid(&[HEADER, record.as_bytes(), b"\r\n"].concat());
        assert_eq!(number, 2);
        assert!(
            matches!(error, RecordError::Domain(swiss_address::domain::DomainError::InvalidField { field: actual, .. }) if actual == field)
        );
    }
    for record in [
        locality
            .replace(";10;", ";80;")
            .trim_end_matches('J')
            .to_owned(),
        street.replace(";1;2;J;;", ";2;2;N;J;"),
    ] {
        assert_eq!(
            inspect([HEADER, record.as_bytes(), b"\r\n"].concat().as_slice())
                .unwrap()
                .total(),
            2
        );
    }
}
