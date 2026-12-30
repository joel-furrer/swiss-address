"""Exercise the installed quality gates using disposable, dependency-free Git repositories."""

import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


# Generate locally so the test source can pass the same secret gate it exercises.
SYNTHETIC_TOKEN = "ghp_" + hashlib.sha256(b"swiss-address local fixture").hexdigest()[:36]


class RepositoryTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.repo = Path(temp.name) / "repo"
        self.repo.mkdir()
        self.env = {
            "PATH": os.environ["PATH"], "HOME": temp.name,
            "GIT_CONFIG_NOSYSTEM": "1", "LC_ALL": "C",
        }
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("config", "user.name", "Fixture")

    def command(self, *args, fails=None, data=None, env=None):
        result = subprocess.run(
            args, cwd=self.repo, input=data, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, env=self.env | (env or {}), text=True,
        )
        if fails is None:
            self.assertEqual(result.returncode, 0, result.stdout)
        else:
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn(fails, result.stdout)
        return result.stdout

    def git(self, *args, **kwargs):
        return self.command("git", *args, **kwargs)

    def stage(self, path, content="fixture\n"):
        file = self.repo / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(content)
        self.git("add", "--force", "--", path)

    def commit(self, message="test(repo): record fixture", **kwargs):
        return self.git("commit", "--allow-empty", "-m", message, **kwargs)

    def history(self, *args, **kwargs):
        return self.command("repository-check", "history", *args, **kwargs)

    def test_real_hooks_on_unborn_and_existing_branch(self):
        self.command("install-repository-hooks")
        self.command("install-repository-hooks")
        self.stage("data/raw/new\nfile.zip")
        self.commit(fails="prohibited tracked path")
        self.git("rm", "--cached", "--", "data/raw/new\nfile.zip")
        self.stage("Post_Adressdaten-20990101.zip")
        self.commit(fails="prohibited tracked path")
        self.git("rm", "--cached", "--", "Post_Adressdaten-20990101.zip")
        self.stage(".env.example")
        self.stage("docs/space in name.md")
        self.commit("missing syntax", fails="nonempty Conventional Commit scope")
        self.commit("# comment\n\ndocs(repo): later subject", fails="nonempty Conventional Commit scope")
        self.commit("docs( ): reject blank scope", fails="nonempty Conventional Commit scope")
        self.commit("unknown(repo): invalid type", fails="Convco rejected")
        self.commit()
        self.history()
        self.stage("target/debug/output")
        self.commit(fails="prohibited tracked path")

    def test_private_directory_files_are_rejected_even_when_forced(self):
        self.command("install-repository-hooks")
        for name in ("delivery.zip", "data.db", "data.sqlite", "data.sqlite3", "data.db-wal",
                     "data.sqlite-shm", "data-journal", "pg.dump", "copy.backup"):
            with self.subTest(name=name):
                path = "private/" + name
                self.stage(path)
                self.commit(fails="prohibited tracked path")
                self.git("rm", "--cached", "--", path)

    def test_secret_and_scanner_failure(self):
        self.command("install-repository-hooks")
        self.stage("settings", "token=" + SYNTHETIC_TOKEN + "\n")
        # The index still contains the secret even though the working file is clean.
        (self.repo / "settings").write_text("example=true\n")
        report = self.commit(fails="leaks found")
        self.assertNotIn(SYNTHETIC_TOKEN, report)
        self.stage("settings", "example=true\n")
        self.commit(env={"GITLEAKS_CONFIG": str(self.repo / "absent.toml")}, fails="absent.toml")
        self.commit()
        self.history()

    def test_history_checks_intermediate_paths_and_revision_errors(self):
        self.commit()
        root = self.git("rev-parse", "HEAD").strip()
        self.stage("docs/upstream/source.pdf")
        self.commit()
        self.git("rm", "--", "docs/upstream/source.pdf")
        self.commit()
        self.history("--base", root, fails="prohibited tracked path")
        self.history("--base", "unknown-revision", fails="revision")
        self.history("--base", "", fails="missing Git revision")

    def test_history_checks_intermediate_secrets(self):
        self.commit()
        self.stage("config", "token=" + SYNTHETIC_TOKEN + "\n")
        self.commit()
        self.git("rm", "--", "config")
        self.commit()
        self.history(fails="leaks found")

    def test_merge_message_and_merge_only_secret(self):
        self.commit()
        self.git("switch", "-c", "topic")
        self.stage("topic.txt")
        self.commit("test(repo): add topic fixture")
        self.git("switch", "main")
        self.stage("main.txt")
        self.commit("test(repo): add main fixture")
        self.git("merge", "--no-ff", "--no-commit", "topic")
        self.stage("resolution", "token=" + SYNTHETIC_TOKEN + "\n")
        self.commit("Merge topic into main")
        self.history(fails="nonempty Conventional Commit scope")
        # Build a second immutable fixture with the same merge tree and a valid subject.
        merge = self.git("commit-tree", "HEAD^{tree}", "-p", "HEAD^1", "-p", "HEAD^2",
                         "-m", "test(repo): resolve fixture").strip()
        self.history("--base", "HEAD^1", "--head", merge, fails="leaks found")

    def test_message_inputs_and_incomplete_history(self):
        self.command("repository-check", "title", data="docs(repo): update scope\n")
        self.command("repository-check", "title", data="docs(repo): update scope\nbody", fails="one line")
        self.command("repository-check", "message", data="feat(cli)!: change output\n\nBREAKING CHANGE: output\n")
        self.command("repository-check", "message", data="chore: missing scope", fails="nonempty")
        self.commit()
        shallow = self.repo.parent / "shallow"
        self.git("clone", "--depth", "1", self.repo.as_uri(), str(shallow))
        self.repo = shallow
        self.history(fails="complete checkout")


if __name__ == "__main__":
    unittest.main(verbosity=2)
