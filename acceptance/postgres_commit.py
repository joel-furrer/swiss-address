"""Interrupt real COMMITs on a disposable, socket-only PostgreSQL cluster."""
from contextlib import contextmanager
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import time

from portable import ROWS, archive, installation

# A deferrable constraint trigger runs inside COMMIT, after the application
# finished all of its own checks. Hold only this synthetic transaction here.
GATE = """
CREATE FUNCTION swiss_address.commit_gate() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(7150, 3);
    RETURN NEW;
END $$;
CREATE CONSTRAINT TRIGGER pause_selection AFTER INSERT ON swiss_address.selections
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION swiss_address.commit_gate();
"""


@contextmanager
def blocked_commit(site, args):
    with subprocess.Popen(
        ["psql", "-XqAtw", "-v", "ON_ERROR_STOP=1"], env=site.env,
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    ) as control:
        control.stdin.write("SELECT pg_backend_pid() FROM pg_advisory_lock(7150, 3);\n")
        control.stdin.flush()
        if not select.select([control.stdout], [], [], 10)[0]:
            control.kill()
            raise TimeoutError("test controller did not acquire its gate")
        holder = int(control.stdout.readline())
        writer = subprocess.Popen([site.binary, *args],
                                  env=site.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline and writer.poll() is None:
                blocked = site.sql(f"""
                    SELECT pid FROM pg_stat_activity WHERE datname=current_database()
                    AND application_name='swiss-address' AND usename='directory_owner'
                    AND query ILIKE 'COMMIT%' AND {holder}=ANY(pg_blocking_pids(pid))
                """)
                if blocked:
                    [[backend]] = blocked
                    yield control, writer, int(backend)
                    return
                time.sleep(0.025)
            raise AssertionError("no writer blocked during COMMIT")
        finally:
            if writer.poll() is None:
                writer.kill()
            writer.communicate(timeout=10)
            if control.poll() is None:
                control.stdin.close()
                control.wait(timeout=10)


def check(binary):
    with installation(binary, "postgres") as site:
        first, update = site.root / "first.zip", site.root / "update.zip"
        old = archive(first)
        new = archive(update, ["00;20440301;000008", *ROWS[1:]])
        site.run("import", "--config", site.owner, "--archive", first)
        site.run("import", "--config", site.owner, "--archive", update)
        # Import explicitly forces constraints before selection. Use the
        # guarded activation path to keep the gate deferred until COMMIT.
        args = ["dataset", "activate", old, "--config", site.owner, "--expect-active", new,
                "--expect-generation", "2"]
        site.psql(GATE)

        def catalogue():
            return json.loads(site.run("dataset", "list", "--config", site.owner))

        before = catalogue()
        with site.serve() as get:
            with blocked_commit(site, args) as (_, writer, pid):
                assert get("edition")["id"] == new
                # Disconnect only the known, blocked backend in our test cluster.
                assert site.psql(f"SELECT pg_terminate_backend({pid}, 5000)").strip() == "t"
                output, error = writer.communicate(timeout=10)
                assert writer.returncode > 0 and error and not output
            assert catalogue() == before
            assert site.sql("SELECT count(*) FROM publication_receipts") == [[2]]
            assert get("edition")["id"] == new
            site.run("dataset", "verify", new, "--config", site.owner)
            with blocked_commit(site, args) as (control, writer, _):
                # Stop the client before releasing COMMIT. Once another session
                # sees the publication, kill the client without reading its reply.
                writer.send_signal(signal.SIGSTOP)
                deadline = time.monotonic() + 5
                while True:
                    stopped, status = os.waitpid(writer.pid, os.WUNTRACED | os.WNOHANG)
                    if stopped:
                        assert os.WIFSTOPPED(status)
                        break
                    if time.monotonic() >= deadline:
                        raise AssertionError("could not suspend the committing process")
                    time.sleep(0.01)
                assert get("edition")["id"] == new
                control.stdin.close()
                assert control.wait(timeout=10) == 0
                deadline = time.monotonic() + 10
                while get("edition")["id"] != old:
                    if time.monotonic() >= deadline:
                        raise AssertionError("publication never became visible")
                    time.sleep(0.025)
                writer.kill()
                stdout, _ = writer.communicate(timeout=10)
                assert writer.returncode == -signal.SIGKILL and not stdout
            after = catalogue()
            assert after["generation"] == 3 and len(after["editions"]) == 2
            assert site.sql("SELECT count(*) FROM publication_receipts") == [[2]]
            site.run(*args, ok=False)
            replay = json.loads(site.run("import", "--config", site.owner, "--archive", update))
            assert replay["replayed"] and catalogue() == after
            assert get("edition")["id"] == old
            site.run("dataset", "verify", old, "--config", site.owner)
            assert get("search", postcode="2500")["edition"]["id"] == old
    print("PostgreSQL rollback during COMMIT and committed publication without client acknowledgement passed")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("assertions required")
    check(Path(sys.argv[1]))
