"""Exercise the dispatcher's data boundary without a runner, network or credentials."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from launch import diagnostic_tail, make_bundle, revisions


class PilotTests(unittest.TestCase):
    def test_readable_bounded_diagnostics(self):
        lines = list(diagnostic_tail(b"\x1b[31merror: check failed\x1b[0m\n:::text ###tag\rliteral\xff"))
        self.assertEqual(lines[0], "| error: check failed")
        self.assertTrue(all(line.isascii() and line.isprintable() for line in lines))
        self.assertNotRegex(lines[1], r"::|##")
        large = list(diagnostic_tail((b'\x01"\\' * 500 + b"\n") * 64))
        self.assertEqual(len(large), 32)
        self.assertTrue(all(line.startswith("| ") and len(line) <= 382 for line in large))
        wire = json.dumps({"code": 1, "log": "Checking " + "f" * 82 + "\n" + "\n".join(large)})
        self.assertLess(len(wire.encode()), 32768)

    def setUp(self):
        self.event = {
            "SWISS_EVENT": "pull_request", "SWISS_TITLE": "test(ci): verify input",
            "SWISS_PR": "17", "SWISS_HEAD": "1" * 40, "SWISS_BASE": "2" * 40,
        }

    def test_pr_and_main(self):
        self.assertEqual(revisions(self.event)[2:], ("refs/pull/17/head", b"test(ci): verify input"))
        self.event.update(SWISS_EVENT="push", SWISS_REF="refs/heads/main")
        self.assertEqual(revisions(self.event)[2:], ("refs/heads/main", None))

    def test_invalid_event_fields(self):
        for key, value in [
            ("SWISS_TITLE", "x\ny"), ("SWISS_TITLE", "x" * 1025), ("SWISS_PR", "../1"),
            ("SWISS_HEAD", "main"), ("SWISS_BASE", "0" * 40), ("SWISS_EVENT", "other"),
        ]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                revisions(self.event | {key: value})
        with self.assertRaises(ValueError):
            revisions(self.event | {"SWISS_EVENT": "push", "SWISS_REF": "refs/tags/main"})

    def test_full_bundle_and_stale_event(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            env = {
                "HOME": work, "PATH": os.environ["PATH"], "GIT_CONFIG_NOSYSTEM": "1",
                "GIT_AUTHOR_NAME": "Fixture", "GIT_COMMITTER_NAME": "Fixture",
                "GIT_AUTHOR_EMAIL": "ci@example.invalid", "GIT_COMMITTER_EMAIL": "ci@example.invalid",
            }
            def git(*args):
                return subprocess.check_output(["git", *args], cwd=root, env=env).decode().strip()

            git("init", "-q", "--template=", "-b", "main")
            git("commit", "-q", "--allow-empty", "-m", "test(ci): seed fixture")
            base = git("rev-parse", "HEAD")
            git("switch", "-qc", "proposal")
            git("commit", "-q", "--allow-empty", "-m", "test(ci): add revision")
            head = git("rev-parse", "HEAD")
            ref = "refs/pull/17/head"
            git("update-ref", ref, head)

            def bundle(directory, expected_head, expected_base, source):
                path = root / directory / "input.bundle"
                path.parent.mkdir()
                make_bundle(root.as_uri(), path, env, expected_head, expected_base, source)
                return git("bundle", "list-heads", str(path))

            refs = bundle("ok", head, base, ref)
            self.assertIn(f"{head} refs/heads/review", refs)
            self.assertIn(f"{base} refs/heads/target", refs)
            self.assertIn(base, bundle("main", base, base, "refs/heads/main"))
            with self.assertRaisesRegex(ValueError, "review ref moved"):
                bundle("stale-head", base, base, ref)
            with self.assertRaisesRegex(ValueError, "target ref moved"):
                bundle("stale-base", head, head, ref)


if __name__ == "__main__":
    unittest.main()
