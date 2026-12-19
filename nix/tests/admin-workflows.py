"""Exercise host policy using synthetic command results, without a Db2 engine."""
import csv
import fcntl
import hashlib
import pwd
import re
import os
import shutil
import secrets
import signal
import time
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

scripts, cli, fixture, migrations, native_provision, instance = map(Path, sys.argv[1:])
with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary)
    log = root / "calls"
    def command(name, body):
        path = root / name
        path.write_text("#!" + shutil.which("bash") + "\n" + body)
        path.chmod(0o700)
        return str(path)

    command("systemctl", """echo "$*" >> "$CALLS"
if [ "$1" = show ]; then echo "$READER"; fi
""")
    command("docker", """echo "$*" >> "$CALLS"
case "$*" in
    *preflight*) [ "$FAIL" != preflight ] ;;
    *'-- backup '*) [ "$FAIL" != backup ] && echo set.00abc123 ;;
esac
""")
    resume = command("resume", 'exec bash -eu "$SCRIPTS/resume.sh" "$@"')
    env = dict(os.environ, STATE_DIRECTORY=temporary, CALLS=str(log), SCRIPTS=str(scripts),
               PATH=temporary + ":" + os.environ["PATH"], INVOCATION_ID="fixture",
               physical_script=str(scripts / "physical.sh"), minimum_free="512",
               cid="fixture", with_maintenance_lock="/fixture/flock", resume_command=resume, stop_reader="yes")
    receipt = root / "resume-reader"
    for failure, status in [("preflight", "active"), ("backup", "active"),
                            ("", "active"), ("", "inactive"), ("", "activating")]:
        log.write_text("")
        result = subprocess.run(["bash", "-eu", scripts / "backup.sh"], env=dict(env, FAIL=failure, READER=status))
        assert (result.returncode == 0) == (not failure and status != "activating")
        if failure == "backup":
            assert receipt.read_text().split()[1] == "fixture"
            subprocess.run([resume], env=dict(env, INVOCATION_ID="other"), check=True)
            assert receipt.exists()
            subprocess.run([resume], env=env, check=True)
        calls = log.read_text()
        stopped = status == "active" and failure != "preflight"
        assert ("stop swiss-address.service" in calls) == stopped
        assert ("start swiss-address.service" in calls) == stopped
        assert ("VERIFIED" in calls) == (result.returncode == 0)
        assert not receipt.exists()
    receipt.write_text("prior-boot earlier-invocation\n")
    subprocess.run([resume, "--boot"], env=env, check=True)
    assert not receipt.exists()

    # Admission failures precede any creation. A name alone cannot select another CID.
    env.update(profile_image="fixture", STATE_DIRECTORY=temporary)
    check = root / "check-container.sh"
    check.write_text((scripts / "check-container.sh").read_text()
                     .replace("/var/lib/swiss-address-db2", temporary)
                     .replace("/run/swiss-address-db2", temporary))
    assert subprocess.run(["bash", "-eu", check], env=env).returncode
    (root / "ready").write_text("fixture")
    cid = "a" * 64
    (root / "container-id").write_text(cid)
    command("docker", """if [[ $1 == inspect ]]; then echo "$IDENTITY"; else [[ $* == "exec $cid test -f /run/postdata-identities-ready" || $* == "exec $cid /fixture/flock true" ]]; fi""")
    for state in ("healthy", "unhealthy"):
        result = subprocess.run(["bash", "-eu", check], env=dict(env, cid=cid, IDENTITY=f"{cid} /postdata postdb2 fixture {state}"))
        assert (result.returncode == 0) == (state == "healthy")
    command("docker", """if [[ $1 == inspect ]]; then echo "$IDENTITY"; elif [[ $* == *flock* ]]; then exit 75; fi""")
    blocked = subprocess.run(["bash", "-eu", check], env=dict(env, cid=cid, IDENTITY=f"{cid} /postdata postdb2 fixture healthy"),
                             capture_output=True, text=True)
    assert blocked.returncode and "reconcile its outcome" in blocked.stderr
    provision = root / "provision.sh"
    provision.write_text((scripts / "provision.sh").read_text().replace("/var/lib/postdata-private", str(root / "legacy")))
    # Run the actual admission checks and record which container commands are reached.
    command("docker", """echo "$*" >> "$CALLS"
case "$*" in
    *'list db directory'*) case "$CATALOG" in
        occupied) echo 'Database alias = POSTDATA' ;;
        unreadable) echo 'permission denied'; exit 1 ;;
        empty) echo SQL1031N; exit 1 ;;
    esac ;;
    *'find /database/data'*) test "$STORAGE" = empty || echo existing-file ;;
esac
""")
    for catalog, storage in [("occupied", "empty"), ("unreadable", "empty"), ("empty", "occupied")]:
        log.write_text("")
        rejected = subprocess.run(["bash", "-eu", provision], env=dict(env, CATALOG=catalog, STORAGE=storage))
        assert rejected.returncode and "CREATE DATABASE" not in log.read_text()
        assert not (root / "pending").exists()
    (root / "pending").touch()
    assert subprocess.run(["bash", "-eu", provision], env=env).returncode
    assert not (root / "created").exists()
    # Exercise the Rocky guard before it can create accounts, storage or a
    # database. Rewrite only the fixed storage roots for the disposable check.
    native = root / "native-provision.sh"
    native.write_text(native_provision.read_text().replace("/var/lib/swiss-address", str(root / "native-state"))
                      .replace("/data/dbstorage/swiss-address", str(root / "native-storage")))
    profile = root / "sqllib"
    profile.mkdir()
    (profile / "db2profile").write_text("export DB2INSTANCE=db2inst1\n")
    command("id", 'if [[ "$1" == -u ]]; then echo 0; else echo db2inst1; fi')
    command("hostname", "echo BBW141VB01")
    command("sudo", 'if [[ "$1" == -nu ]]; then exit 0; fi; shift 3; exec "$@"')
    command("db2", """echo "$*" >> "$CALLS"
if [[ "$*" == 'list db directory' ]]; then
    echo 'Database alias = CHADDRT'
else
    exit 88
fi
""")
    log.write_text("")
    rc = subprocess.run(["bash", native, "CHADDRT"], env=dict(env, HOME=temporary), capture_output=True, text=True)
    assert rc.returncode and "already catalogued" in rc.stderr and log.read_text().strip() == "list db directory"
    assert not (root / "native-state").exists() and not (root / "native-storage").exists()

    # Map the two fixed container mounts into this disposable directory. Use
    # real file modes, hash verification and directory checks from the helper.
    backup = root / "backup"
    backup.mkdir(mode=0o700)
    data = root / "data"
    data.mkdir()
    drill = root / "postdr"
    physical = root / "physical.sh"
    owner = pwd.getpwuid(os.getuid()).pw_name
    hashes = [hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(migrations.glob("*.sql"))]
    physical.write_text("expected=(" + " ".join(hashes) + ")\n" + (scripts / "manifest.sh").read_text() + re.sub(r"/backup(?=[/ )])", str(backup), (scripts / "physical.sh").read_text())
                        .replace("/database/postdr", str(drill)).replace("/database/data", str(data)).replace("== db2inst1:", f"== {owner}:"))
    command("id", "echo db2inst1")
    command("hostname", "echo postdb2")
    command("db2ckbkp", """echo "check-image" >> "$CALLS"; test "$CATALOG" != damaged""")
    command("db2", """echo "$*" >> "$CALLS"
case "$*" in
    'list db directory') [ "$CATALOG" != occupied ] || echo 'Database name = POSTDATA' ;;
    *SESSION_USER*) echo POSTDATA:DB2INST1 ;;
    *SYSCAT.SCHEMATA*) echo "$OWNER_RESULT" ;;
    *EXPECTED_MIGRATION*) echo "${MARKER_COUNT:-0}" ;;
    *publication_status*) echo "${GENERATION-0}" ;;
    *reader_manifest*) echo 7 ;;
    *SYSCAT.TABLES*) echo "$TABLE_COUNT" ;;
    *schema_migration*) printf '%s\n' "$LEDGER" ;;
    *bulk_lease*) echo "$STAGING" ;;
    *mon_get_connection*) echo "$SESSIONS" ;;
    "backup database "*) echo "private diagnostic" >&2; exit 4 ;;
    *) exit 0 ;;
esac
""")
    def physical_result(*args, **settings):
        log.write_text("")
        proc = subprocess.run(["bash", physical, *args],
                              env=dict(env, DB2INSTANCE="db2inst1", CATALOG=settings.get("catalog", "empty"),
                                       MARKER_COUNT=settings.get("markers", "0"), GENERATION=settings.get("generation", "0"),
                                       SESSIONS=settings.get("sessions", "2"),
                                       STAGING=settings.get("staging", "0"), LEDGER=settings.get("ledger", "\n".join(f"{i} {h}" for i,h in enumerate(hashes,1)))), capture_output=True, text=True)
        if settings.get("sessions") == "0":
            assert "Db2 backup failed. Preserve " in proc.stderr
            assert "private diagnostic" not in proc.stderr + proc.stdout
        return proc.returncode, log.read_text()
    classify = root / "classify.sh"
    classify.write_text("expected=(" + " ".join(hashes) + ")\n" + (scripts / "manifest.sh").read_text() + (scripts / "classify.sh").read_text())
    for owner_result, count, records, diagnostic in [
        ("CHADDRM", "1", hashes, ""),
        ("CHADDRM", "1", hashes[:6], ""),
        ("CHADDRM", "1", hashes[:7], ""),
        ("CHADDRM", "1", hashes[:8], ""),
        ("CHADDRM", "1", hashes + ["0" * 64], "differs from the reviewed SQL"),
        ("CHADDRM", "1", hashes[:2] + hashes[3:], "differs from the reviewed SQL"),
        ("ABSENT", "0", [], "Incomplete provisioning"),
        ("WRONG", "1", hashes, "Incompatible existing project schema owner"),
        ("CHADDRM", "0", [], "already provisioned without a migration ledger"),
        ("CHADDRM", "1", hashes[:5], "complete supported migration manifest"),
        ("CHADDRM", "1", ["bad"], "differs from the reviewed SQL"),
    ]:
        rc = subprocess.run(["bash", classify, "POSTDATA"], capture_output=True, text=True,
                            env=dict(env, DB2INSTANCE="db2inst1", OWNER_RESULT=owner_result,
                                     TABLE_COUNT=count, LEDGER="\n".join(f"{n} {h}" for n,h in enumerate(records,1))))
        assert (rc.returncode == 0) == (not diagnostic) and diagnostic in rc.stderr, rc.stderr
    assert physical_result("preflight", "999999999999")[0] != 0
    assert physical_result("preflight", "1", staging="1")[0] != 0
    assert physical_result("preflight", "1", ledger="1 incorrect")[0] != 0
    # A damaged 008 with only seven ledger rows is not a legacy 007.
    prefix = "\n".join(f"{i} {h}" for i, h in enumerate(hashes[:7], 1))
    assert physical_result("preflight", "1", ledger=prefix, markers="2")[0] != 0
    for invalid in ["", "NULL", "-1", "1\n2"]:
        assert physical_result("preflight", "1", generation=invalid)[0] != 0
    assert physical_result("preflight", "1")[0] == 0
    rc, calls = physical_result("backup", "1")
    assert rc and "backup database" not in calls
    selected = backup / "set.12345678"
    selected.mkdir(mode=0o700)
    stamp = "20400102030405"
    image = selected / f"POSTDATA.0.db2inst1.DBPART000.{stamp}.001"
    evidence = selected / "source.snapshot"
    manifest = selected / "SHA256SUMS"
    for path in (image, evidence):
        path.write_bytes(path.name.encode())
        path.chmod(0o400)
    manifest.write_text("".join(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n"
                                for path in (image, evidence)))
    manifest.chmod(0o400)
    args = [selected.name, stamp]
    assert physical_result("check-restore", *args)[0] != 0
    (selected / "VERIFIED").touch()
    assert physical_result("check-restore", *args)[0] == 0
    prior = {p.name: p.read_bytes() for p in selected.iterdir()}
    rc, calls = physical_result("backup", "1", sessions="0", generation="  42  ")
    assert rc and calls.count("backup database") == 1 and "check-image" not in calls
    partial, = set(backup.iterdir()) - {selected}
    assert "generation 42" in (partial / "source.snapshot").read_text().splitlines()
    assert (partial / "backup.log").read_text().strip() == "private diagnostic"
    assert not (partial / "VERIFIED").exists() and not (partial / "SHA256SUMS").exists()
    assert physical_result("backup", "999999999999")[0] != 0
    assert {p.name: p.read_bytes() for p in selected.iterdir()} == prior
    manifest.chmod(0o644)
    assert physical_result("check-restore", *args)[0] != 0
    manifest.chmod(0o400)
    (data / "uncatalogued").touch()
    assert physical_result("check-restore", *args)[0] != 0
    (data / "uncatalogued").unlink()
    assert physical_result("check-restore", *args, catalog="occupied")[0] != 0
    assert physical_result("check-restore", *args, catalog="damaged")[0] != 0
    drill.mkdir(mode=0o710)
    drill.chmod(0o710)
    (drill / "existing").touch()
    rc, calls = physical_result("restore", *args)
    assert rc and "restore database" not in calls
    image.chmod(0o600)
    image.write_bytes(b"changed")
    image.chmod(0o400)
    rc, calls = physical_result("check-restore", *args)
    assert rc and "check-image" not in calls

    fd = os.open(root, os.O_RDONLY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        assert subprocess.run(["flock", "-n", temporary, "true"]).returncode == 1
    finally:
        os.close(fd)
    archive = root / "staged.zip"
    with zipfile.ZipFile(archive, "w") as z:
        z.writestr("Post_Adressdaten20440102.csv", fixture.read_text().replace("\n", "\r\n").encode("cp1252"))
    for action in ("activate", "prune"):
        help_text = subprocess.check_output([cli, "dataset", action, "--help"], text=True)
        assert "--expect-active" in help_text and "--expect-generation" in help_text
    for invalid in [
            ["activate", "CHADDRT", "target", "--expect-active", "old", "--expect-generation=-1"],
            ["prune", "CHADDRT", "target", "--expect-generation", "0"],
            ["prune", "CHADDRT", "target", "--apply", "--expect-generation", "1"]]:
        result = subprocess.run([cli, "dataset", *invalid], capture_output=True, timeout=5)
        assert result.returncode == 2 and b"--expect-" in result.stderr

    # Compare the packaged Rust stage against a separate wire decoder. The
    # public sorting fixture contains exactly one row per type, in file order.
    stage = root / "public-stage"
    subprocess.run([cli, "stage", archive, stage], check=True, timeout=10, stdout=subprocess.DEVNULL)
    with zipfile.ZipFile(archive) as z:
        source = z.read(z.namelist()[0]).decode("cp1252").splitlines()
    for i, row in enumerate(source, 1):
        tag, *fields = row.split(";")
        with (stage / (tag + ".del")).open(encoding="utf-8", newline="") as data:
            assert list(csv.reader(data, strict=True)) == [[str(i), *fields]]
    result = subprocess.run([cli, "import", "CHADDRT", "--archive", archive, "--work-parent", root,
                             "--expected-sha256", "0" * 64], capture_output=True, text=True,
                            env=dict(env, SWISS_ADDRESS_ADMIN_DATABASE="CHADDRT"))
    assert result.returncode and "differs from the approved edition" in result.stderr, result.stderr
    # The container and host refer to the same mount. Losing a marker cancels
    # before opening Db2, even when the docker exec client cannot relay SIGTERM.
    marker = root / "unit-marker"
    args = [cli, "import", "CHADDRT", "--archive", archive, "--work-parent", root, "--expected-sha256", "0" * 64]
    for present in (True, False):
        if present:
            marker.mkdir()
        else:
            marker.rmdir()
        result = subprocess.run(args, capture_output=True, text=True, env=dict(env, SWISS_ADDRESS_IMPORT_MARKER=str(marker)))
        expected_error = "differs from the approved edition" if present else "import interrupted"
        assert result.returncode and expected_error in result.stderr
    assert not list(root.glob("import-*")), "A refused scheduled archive retained its staging copy"
    old, new = [next(migrations.glob(prefix + "_*.sql")).read_text() for prefix in ("006", "007")]
    def procedure(text, name):
        return text.split("CREATE OR REPLACE PROCEDURE chaddr." + name, 1)[1].split("END@", 1)[0]
    for name in ("record_import_build", "manage_edition"):
        assert procedure(old, name).replace("<>6", "<>7").replace("AND 6)", "AND 7)") == procedure(new, name)
    assert "SELECT version, sha256 FROM chaddr.schema_migration@" in new
    assert "GRANT SELECT ON chaddr.reader_manifest TO USER chaddrr@" in new
    assert "GRANT SELECT ON chaddr.schema_migration" not in new

    # Exercise the actual ExecStopPost path after cancellation with a failed engine.
    runtime = root / "cancelled-instance"
    runtime.mkdir(mode=0o700)
    (runtime / "invocation").write_text("current")
    (runtime / "container-id").write_text("a" * 64)
    private = secrets.token_hex(32)
    copies = [runtime / name for name in ("bootstrap.env", "reader")]
    for copy in copies:
        with open(copy, "x", opener=lambda path, flags: os.open(path, flags, 0o600)) as out:
            out.write(private)
    command("id", "echo 0")
    command("docker", 'echo "$*" >> "$CALLS"; exit 1')
    cleanup = ["bash", "-eu", "-c", 'dirs=("$run"); source "$1" cleanup', "db2-cleanup", instance]
    log.write_text("")
    for invocation in ("previous", "current"):
        result = subprocess.run(cleanup, env=dict(env, run=str(runtime), INVOCATION_ID=invocation),
                                capture_output=True, text=True)
        assert (result.returncode == 0) == (invocation == "previous")
        assert all(copy.exists() == (invocation == "previous") for copy in copies)
        assert private not in result.stderr + result.stdout + log.read_text()
    assert log.read_text().strip() == "container ls -q --no-trunc"
    assert (runtime / "invocation").read_text() == "current"

    # Signal just the owner CLI while its synthetic first RUNSTATS is blocked.
    owner_home = root / "owner-home"
    owner_home.mkdir(mode=0o700)
    log.write_text("")
    command("db2", """echo "$1" >> "$CALLS"
case "$1" in
    "values rtrim(current server)"*) echo CHADDRT:CHADDRM ;;
    "RUNSTATS ON TABLE CHADDR.R00 "*) touch "$HOME/started"; sleep 60 & wait ;;
esac
""")
    owner_env = dict(env, HOME=str(owner_home), SWISS_ADDRESS_ADMIN_DATABASE="CHADDRT")
    with subprocess.Popen([cli, "refresh-stats", "CHADDRT"], env=owner_env,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as process:
        try:
            deadline = time.monotonic() + 10
            while not (owner_home / "started").exists():
                assert time.monotonic() < deadline and process.poll() is None
                time.sleep(0.04)
            process.send_signal(signal.SIGTERM)
            _, diagnostic = process.communicate(timeout=10)
            assert process.returncode and "interrupted" in diagnostic
        finally:
            if process.poll() is None:
                process.kill()
    calls = log.read_text().splitlines()
    assert calls[-1] == "terminate" and not any("CHADDR.R01" in row for row in calls)
    assert subprocess.run(["flock", "-n", owner_home / ".stats-CHADDRT.lock", "true"]).returncode == 0
