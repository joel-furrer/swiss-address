"""Public regressions for the independent qualification oracle. No Db2 process."""
import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from subprocess import CompletedProcess
import zipfile

from verify_edition import bound_attempt, check_selection, columns, fingerprint, source_fields, storage_fields, verify_stored


class Fidelity(unittest.TestCase):
    def test_original_receipt_and_selection(self):
        with tempfile.TemporaryDirectory() as d:
            run = Path(d)
            (run / "stage").mkdir()
            digest = "a" * 64
            (run / "stage/manifest").write_text(f"archive_sha256={digest}\n")
            manifest = {"archive_sha256": digest}
            for bad in ["CHADDR 5\n", "CHADDRT 0\n", "CHADDRT 5", "CHADDRT 5\n6"]:
                (run / "attempt").write_text(bad)
                with self.assertRaisesRegex(ValueError, "receipt"):
                    bound_attempt(run, "CHADDRT", manifest)
            (run / "attempt").write_text("CHADDRT 5\n")
            with self.assertRaisesRegex(ValueError, "manifest"):
                bound_attempt(run, "CHADDRT", {"archive_sha256": "b" * 64})
            attempt = bound_attempt(run, "CHADDRT", manifest)
            with patch("verify_edition.sql", side_effect=["5 7", "5 9", "6 7", ""]) as query:
                check_selection(attempt, 7, digest)
                self.assertIn(f"published_digest='{digest}'", query.call_args.args[0])
                for _ in range(3):
                    with self.assertRaisesRegex(ValueError, "selection|publication"):
                        check_selection(attempt, 7, digest)

    def test_exact_identity(self):
        def value(fields, position=1):
            h = hashlib.sha256()
            fingerprint(h, "01", position, fields)
            return h.digest()

        original = value([b"Zug", None, b"00"])
        for variant in ([b"Zug", b"", b"00"], [b"Zug", None, b"0"], [b"Zug ", None, b"00"],
                        [b"zug", None, b"00"], [b"Zug", b"00", None]):
            self.assertNotEqual(original, value(variant))
        self.assertNotEqual(original, value([b"Zug", None, b"00"], 2))
        self.assertNotEqual(value(["é".encode()]), value(["e\u0301".encode()]))
        self.assertNotEqual(value([b"ab", b"c"]), value([b"a", b"bc"]))

    def test_database_encoding(self):
        self.assertEqual(storage_fields(b"  7  xC3A9  - x  x2020  ", 4), (7, ["é".encode(), None, b"", b"  "]))
        for invalid in [b"0 xAA", b"1 xA", b"1 a", b"1 - -", b"1 x00g0", b"SQL0911N"]:
            with self.assertRaises(ValueError):
                storage_fields(invalid, 1)

    def test_archive_oracle(self):
        discovery = Path(__file__).resolve().parents[1] / "research/discovery"
        names = columns(discovery / "dictionary.tsv")
        raw = (discovery / "fixtures/sorting.utf8").read_text().replace("\n", "\r\n").encode("cp1252")
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "fixture.zip"
            name = "Post_Adressdaten20440229.csv"
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr(name, raw)
            manifest = {"archive_sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                        "archive_bytes": str(path.stat().st_size), "member_bytes": str(len(raw)),
                        "member_name": name, "member_sha256": hashlib.sha256(raw).hexdigest(),
                        "effective_date": "20440229", "edition_code": "000007", "records": "9",
                        **dict.fromkeys(names, "1")}
            observed = source_fields(path, manifest, names)
            # Feed the independent transport decoder a synthetic result for
            # every source record, then change one byte at equal length.
            for number, row in enumerate(raw.decode("cp1252").splitlines(), 1):
                tag, *fields = row.split(";")
                h = hashlib.sha256()
                fingerprint(h, tag, number, [v.encode() if v else None for v in fields])
                self.assertEqual(observed[tag], h.digest())
                tokens = [("x" + v.encode().hex()) if v else "-" for v in fields]
                line = f"{number} {' '.join(tokens)}\n".encode()

                def feed(command, *, stdout, **kwargs):
                    self.assertIn("ORDER BY record_no", command[-1])
                    stdout.write(line)
                    return CompletedProcess(command, 0)

                with patch("verify_edition.subprocess.run", side_effect=feed):
                    self.assertEqual(verify_stored(tag, names[tag][2:], "1", observed[tag]), len(line))
                    if tag == "01":
                        changed = line.replace(b"4573736169", b"6573736169", 1)
                        self.assertNotEqual(line, changed)
                        line = changed
                        with self.assertRaisesRegex(ValueError, "field or position mismatch"):
                            verify_stored(tag, names[tag][2:], "1", observed[tag])
            for key in manifest:
                with self.assertRaises(ValueError):
                    source_fields(path, dict(manifest, **{key: "bad"}), names)


if __name__ == "__main__":
    unittest.main()
