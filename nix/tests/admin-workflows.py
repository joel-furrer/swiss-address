"""Exercise host policy using synthetic command results, without a Db2 engine."""
import fcntl
import hashlib
import pwd
import os
import shutil
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

scripts, cli, fixture, migrations, native_provision = map(Path, sys.argv[1:])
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
               cid="fixture", resume_command=resume, stop_reader="yes")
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
    command("docker", """if [[ $1 == inspect ]]; then echo "$IDENTITY"; else [[ $* == "exec $cid test -f /run/postdata-identities-ready" ]]; fi""")
    for state in ("healthy", "unhealthy"):
        result = subprocess.run(["bash", "-eu", check], env=dict(env, cid=cid, IDENTITY=f"{cid} /postdata postdb2 fixture {state}"))
        assert (result.returncode == 0) == (state == "healthy")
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
    physical.write_text("expected=(" + " ".join(hashes) + ")\n" + (scripts / "manifest.sh").read_text() + (scripts / "physical.sh").read_text().replace("/backup", str(backup))
                        .replace("/database/postdr", str(drill)).replace("/database/data", str(data)).replace("== db2inst1:", f"== {owner}:"))
    command("id", "echo db2inst1")
    command("hostname", "echo postdb2")
    command("db2ckbkp", """echo "check-image" >> "$CALLS"; test "$CATALOG" != damaged""")
    command("db2", """echo "$*" >> "$CALLS"
case "$*" in
    'list db directory') [ "$CATALOG" != occupied ] || echo 'Database name = POSTDATA' ;;
    *SESSION_USER*) echo POSTDATA:DB2INST1 ;;
    *SYSCAT.SCHEMATA*) echo "$OWNER_RESULT" ;;
    *SYSCAT.TABLES*) echo "$TABLE_COUNT" ;;
    *schema_migration*) printf '%s\n' "$LEDGER" ;;
    *bulk_lease*) echo "$STAGING" ;;
    *mon_get_connection*) echo 2 ;;
    *) exit 0 ;;
esac
""")
    def physical_result(*args, **settings):
        log.write_text("")
        proc = subprocess.run(["bash", physical, *args],
                              env=dict(env, DB2INSTANCE="db2inst1", CATALOG=settings.get("catalog", "empty"),
                                       STAGING=settings.get("staging", "0"), LEDGER=settings.get("ledger", "\n".join(f"{i} {h}" for i,h in enumerate(hashes,1)))), capture_output=True, text=True)
        return proc.returncode, log.read_text()
    classify = root / "classify.sh"
    classify.write_text("expected=(" + " ".join(hashes) + ")\n" + (scripts / "manifest.sh").read_text() + (scripts / "classify.sh").read_text())
    for owner_result, count, records, diagnostic in [
        ("CHADDRM", "1", hashes, ""),
        ("ABSENT", "0", [], "Incomplete provisioning"),
        ("WRONG", "1", hashes, "Incompatible existing project schema owner"),
        ("CHADDRM", "0", [], "already provisioned without a migration ledger"),
        ("CHADDRM", "1", hashes[:-3], "complete supported migration manifest"),
        ("CHADDRM", "1", ["bad"], "differs from the reviewed SQL"),
    ]:
        rc = subprocess.run(["bash", classify, "POSTDATA"], capture_output=True, text=True,
                            env=dict(env, DB2INSTANCE="db2inst1", OWNER_RESULT=owner_result,
                                     TABLE_COUNT=count, LEDGER="\n".join(f"{n} {h}" for n,h in enumerate(records,1))))
        assert (rc.returncode == 0) == (not diagnostic) and diagnostic in rc.stderr, rc.stderr
    assert physical_result("preflight", "999999999999")[0] != 0
    assert physical_result("preflight", "1", staging="1")[0] != 0
    assert physical_result("preflight", "1", ledger="1 incorrect")[0] != 0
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
