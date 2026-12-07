import hashlib
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("ingestion", Path(__file__).with_name("import.py"))
ingestion = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ingestion)


class ImportChecks(unittest.TestCase):
    def test_rejects_inconsistent_or_warned_utility_reports(self):
        counts = {"read": 5, "inserted": 5, "committed": 5, "skipped": 0, "updated": 0, "rejected": 0}
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory, "import.log")
            msg = Path(directory, "utility.msg")
            log.write_text("".join(f"Number of rows {key} = {n}\n" for key, n in counts.items()))
            msg.write_text("SQL3148W input could not be inserted\n")
            with self.assertRaises(ingestion.ImportFailure):
                ingestion.check_summary(log, msg, 5)
            msg.write_text("SQL3109N started\nSQL3110N finished\nSQL3221W starting commit\nSQL3222W commit successful\nSQL3149N row summary\n")
            self.assertFalse(ingestion.check_summary(log, msg, 5))
            with msg.open("a") as file:
                file.write("SQL27981W partition metadata unavailable\n")
            self.assertTrue(ingestion.check_summary(log, msg, 5))
            with self.assertRaises(ingestion.ImportFailure):
                ingestion.check_summary(log, msg, 6)
            log.write_text("Number of rows read = 5\n")
            with self.assertRaises(ingestion.ImportFailure):
                ingestion.check_summary(log, msg, 5)

    def test_statistics_failure_is_reported_before_publication(self):
        with tempfile.TemporaryDirectory() as directory:
            with patch.object(ingestion.subprocess, "run") as execute:
                execute.return_value.returncode = 4
                with self.assertRaisesRegex(ingestion.ImportFailure, "statistics failed"):
                    ingestion.refresh_stats("CHADDRT", Path(directory))
                self.assertEqual(execute.call_args.args[0], ["/usr/bin/sudo", "-n", "-u", "chaddrm", "--",
                    "/opt/swiss-address/libexec/refresh-stats.py", "CHADDRT"])

    def test_custom_statistics_helper_takes_only_the_approved_database(self):
        with tempfile.TemporaryDirectory() as directory:
            with patch.dict(ingestion.os.environ, {"SWISS_ADDRESS_STATS_HELPER": "relative"}):
                with self.assertRaisesRegex(ingestion.ImportFailure, "absolute"):
                    ingestion.refresh_stats("POSTDATA", Path(directory))
            with patch.dict(ingestion.os.environ, {"SWISS_ADDRESS_STATS_HELPER": "/test/stats"}):
                with patch.object(ingestion.subprocess, "run") as execute:
                    execute.return_value.returncode = 0
                    ingestion.refresh_stats("POSTDATA", Path(directory))
                    self.assertEqual(execute.call_args.args[0], ["/test/stats", "POSTDATA"])

    def test_prefix_preserves_exact_del_and_hashes_before_use(self):
        with tempfile.TemporaryDirectory() as directory:
            data = b'2,"002",,"a,b","quo""te"\n'
            source = Path(directory, "02.del")
            source.write_bytes(data)
            output = Path(directory, "batch.del")
            ingestion.prefix_file(source, output, "72", 1, hashlib.sha256(data).hexdigest())
            self.assertEqual(b"72," + data, output.read_bytes())
            with self.assertRaises(ingestion.ImportFailure):
                ingestion.prefix_file(source, Path(directory, "other"), "73", 1, "0" * 64)


if __name__ == "__main__":
    unittest.main()
