"""All source bytes in these tests are generated from an invented directory."""

from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
import warnings
from zipfile import ZIP_STORED, BadZipFile, ZipFile

from profile import LINE_LIMIT, ProfileError, analyze

MEMBER = "Post_Adressdaten20440201.csv"


class ProfileTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.path = Path(temp.name) / "fixture.zip"
        self.lines = Path(__file__).with_name("fixtures").joinpath("sorting.utf8").read_text(
            encoding="utf-8"
        ).splitlines()

    def raw_archive(self, entries):
        with ZipFile(self.path, "w", compression=ZIP_STORED) as archive:
            for name, body in entries:
                archive.writestr(name, body)

    def rows(self, lines):
        self.raw_archive([(MEMBER, ("\r\n".join(lines) + "\r\n").encode("cp1252"))])

    def test_round_trip(self):
        self.rows(self.lines)
        report = analyze(self.path)
        self.assertIn("9 records. CRLF 9, LF 0, unterminated 0.", report)
        self.assertIn("Header effective date `20440229`, edition code `000007`", report)
        self.assertIn("| 08.BBZ-PLZ | 01.POSTLEITZAHL + PLZ_ZZ | 0 | 1 | 0 |", report)
        self.assertIn("| 01.BFSNR | 03.BFSNR | 1 | 0 | 0 |", report)
        self.assertIn('Literal double quote bytes: 2.', report)
        self.assertIn("Buildings without a sorting record: 0.", report)
        self.assertNotIn('Villa', report)

    def test_counts_duplicate_orphan_and_missing_routing(self):
        rows = self.lines + [self.lines[2], "06;52;777;;b;N;N;", "07;61;333;Test;2"]
        self.rows(rows)
        report = analyze(self.path)
        self.assertIn("| 02 | ONRP, LAUFNUMMER | 1 |", report)
        self.assertIn("| 07 | HAUSKEY_ALT | 1 |", report)
        self.assertIn("| 06.STRID | 04.STRID | 2 | 0 | 1 |", report)
        self.assertIn("| 07.HAUSKEY | 06.HAUSKEY | 2 | 0 | 1 |", report)
        self.assertIn("Buildings without a sorting record: 1.", report)

    def test_width_dates_empty_numeric_and_unknown_code(self):
        fields = self.lines[1].split(";")
        fields[1], fields[7], fields[10], fields[11], fields[13] = "3x", "a"*19, "", "8", "20410229"
        self.rows([self.lines[0], ";".join(fields)])
        report = analyze(self.path)
        self.assertIn("| ONRP | N10 | yes | 0 | 2 | 0 | 1 |", report)
        self.assertIn("| ORTBEZ18 | V18 | yes | 0 | 19 | 1 |", report)
        self.assertIn("| SPRACHCODE | N2 | yes | 1 | 0 |", report)
        self.assertIn("| SPRACHCODE_ABW | N2 | no | 0 | 1 | 0 | 0 | 1 |", report)
        self.assertIn("| GILT_AB_DAT | D8 | yes | 0 | 8 | 0 | 1 |", report)

    def test_record_and_encoding_errors(self):
        for body, message in [
            (b"00;20440229;1\r\n07;1;1;\x81;2\r\n", "Windows-1252 byte at row 2"),
            (b"00;20440229;1\r\n99;7\r\n", "record type or field count at row 2"),
            (b"00;20440229;1\r\n06;7\r\n", "record type or field count at row 2"),
            (b"00;20440229;1\r\n" * 2, "version header at row 2"),
            (b"00;20440231;1\r\n", "version header"),
            (b"06;1;1;;;J;N;\r\n", "missing version header"),
            (b"00;20440229;1\r\n\rX\n", "carriage return or NUL at row 2"),
            (b"0"*LINE_LIMIT + b"\n", "size limit at row 1"),
        ]:
            with self.subTest(message=message):
                self.raw_archive([(MEMBER, body)])
                with self.assertRaisesRegex(ProfileError, message):
                    analyze(self.path)

    def test_line_endings_are_measured(self):
        self.raw_archive([(MEMBER, b"00;20440229;1\n07;61;51;Test;2")])
        self.assertIn("CRLF 0, LF 1, unterminated 1.", analyze(self.path))

    def test_unsafe_and_ambiguous_members(self):
        for names in [[], ["../" + MEMBER], ["dir/" + MEMBER], [MEMBER, MEMBER]]:
            with self.subTest(names=names), warnings.catch_warnings():
                warnings.simplefilter("ignore", category=UserWarning)
                self.raw_archive([(name, b"data") for name in names])
                with self.assertRaisesRegex(ProfileError, "ZIP member"):
                    analyze(self.path)

    def test_crc_failure(self):
        body = b"00;20440229;1\r\n"
        self.raw_archive([(MEMBER, body)])
        self.path.write_bytes(self.path.read_bytes().replace(body, body.replace(b"29", b"28")))
        with self.assertRaisesRegex(BadZipFile, "CRC"):
            analyze(self.path)


if __name__ == "__main__":
    unittest.main()
