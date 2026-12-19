"""Public structural checks. SQL behavior requires the separate CHADDRT campaign."""
import csv
import hashlib
from pathlib import Path
import re
import sys

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
files = sorted((root / "db/migrations").glob("*.sql"))
pinned = [
    "1da8e125aac71f819fb99e537566ec57d3b2de6d26d87caa8f2c32946730a020",
    "eae9d8a62e7fb46effadb85fe74315a1d0c1b6c7ade554f7a4374ee812c03081",
    "5da1b04eeb150a5bc7c58119f98afa1d5c6969488480ba56fbd2d4ed8e042043",
    "d2663fc052ec03f225b61025dabe13d49de77048b89654f2d52414ffb5a9aad3",
    "b7117d2ec891af0f01045862d7bc193ab43ea3440ff7f641700c13a92abd5ea8",
    "35eae5e332619540c52ef9b7b3e1ea6f1214ab06f95b2d55d0f7937c807292aa",
    "6d7f0a987c9f647f6f5a7dddecbcfe99dde685b81bb9654458ebb65d66314376",
    "33185f41b0cea3abd47f03f755eefd10ef5a27942d692954f33deeab1101b524",
    "78c7c51296b551e9ff9fc1a13ee2522fbb6f75acfa687f4206a5aa5528e47b44",
]
assert [hashlib.sha256(p.read_bytes()).hexdigest() for p in files[:9]] == pinned
assert len(files) == 10, "review the complete migration set"
embedded = re.findall(r'migration!\("([^"]+)"\)', (root / "crates/db2/src/migrations.rs").read_text())
assert embedded == [p.stem for p in files]
sql = files[7].read_text().lower()
old = files[0].read_text().lower()
for name in ("begin_import", "record_import_build", "register_input", "publish", "fail_import", "manage_edition_at"):
    body = sql.split("procedure chaddr." + name, 1)[1].split("end@", 1)[0]
    assert "begin atomic" in body and "call chaddr.lock_directory" in body, name
    assert "commit;" not in body and "rollback;" not in body
assert "grant select on chaddr.schema_migration" not in sql
assert "grant select on chaddr.expected_migration" not in sql
publish = sql.split("procedure chaddr.publish", 1)[1].split("end@", 1)[0]
assert publish.index("call chaddr.lock_directory") < publish.index("lock table chaddr.r00") < publish.index("lock table chaddr.r08") < publish.index("select state, previous_id")
assert publish.index("admitted_generation") < publish.index("insert into chaddr.audit")
assert "on p.generation=a.admitted_generation" in publish
assert "p.edition_id is not distinct from expected_previous" in publish
assert "n.generation<>o.generation+1" in sql
assert sql.count("generation=generation+1 where slot=1") == 2
assert "p_generation is not null and p_generation<>(select generation from chaddr.publication)" in sql
assert "call chaddr.manage_edition_at(p_action,p_target,p_expected,null)" in sql
assert "effective_date>=header_date" in publish
assert "chaddr.admitted_import" in publish
assert "p.generation=coalesce((select max(generation) from chaddr.edition_change),0)" in sql
assert "get diagnostics changed = row_count" in publish
for tag in ("01", "03", "04", "06", "08"):
    assert f"not exists (select 1 from chaddr.r{tag} where attempt_id=p_id)" in publish
for i in range(9):
    tag = f"{i:02}"
    assert f"trigger chaddr.open_{tag}" in sql
    definition = old.split(f"create table chaddr.r{tag} (")[1].split(")@")[0]
    columns = re.findall(r"^    (\w+) (?:bigint|varchar|smallint)", definition, re.M)
    for kind in "hv":
        view = sql.split(f"view chaddr.{kind}{tag} as", 1)[1].split("@", 1)[0]
        assert re.findall(r"r\.(\w+)", view.split("from")[0]) == columns
        assert "retired_at is null" in view and "state='published'" in view
with (root / "research/discovery/dictionary.tsv").open() as f:
    for spec in csv.DictReader(f, delimiter="\t"):
        if spec["field"] == "REC_ART":
            continue
        name = spec["field"].lower().replace("-", "_")
        gate = publish.split("from chaddr.r" + spec["tag"] + " where attempt_id=p_id and (\n", 1)[1].split("then", 1)[0]
        assert re.search(r"\b" + name + r"\b", gate), name

# Db2 SQL0542N rejects nullable primary key columns even in the fault fixture.
drill = (root / "acceptance/directory_faults.py").read_text()
assert "CREATE TABLE chaddr.p8_barrier (k INTEGER NOT NULL PRIMARY KEY," in drill
assert "LOCK TABLE chaddr.p8_barrier IN EXCLUSIVE MODE" in drill
assert "chaddr.expected_migration ORDER BY version" in drill
print("008 source guards, view shapes, admission ordering and immutable history checked")

# These shape checks complement the separate native lock-wait regression.
verification = files[8].read_text().lower()
assert "having count(*)=9 and (select count(*) from chaddr.schema_migration)=9" in verification
assert "trigger chaddr.require_verification no cascade before update of state" in verification
assert "trigger chaddr.check_selection no cascade before update of edition_id" in verification
assert "grant execute on procedure chaddr.publish_verified to user chaddrv@" in verification
assert not re.search(r"grant .* on chaddr.verification\b", verification)
assert not re.search(r"grant .*publish_verified .*chaddr[wr]\b", verification)
guard = verification.split("procedure chaddr.publish_verified (")[1].split("end@")[0]
assert "begin atomic" in guard and "commit;" not in guard and "rollback;" not in guard
assert guard.index("call chaddr.lock_directory") < guard.index("call chaddr.freeze_import") < guard.index(
    "insert into chaddr.verification") < guard.index("call chaddr.publish(p_id)")
with (root / "research/discovery/dictionary.tsv").open() as f:
    dictionary = list(csv.DictReader(f, delimiter="\t"))
for i in range(9):
    tag = f"{i:02}"
    confirm = verification.split(f"trigger chaddr.confirm_{tag} after insert on chaddr.r{tag}")[1].split("@")[0]
    assert "from chaddr.admitted_import where attempt_id=n.attempt_id" in confirm
    assert "signal sqlstate '75003'" in confirm
    assert f"lock table chaddr.r{tag} in share mode;" in verification
    view = verification.split(f"view chaddr.verify_{tag} ")[1].split("@")[0]
    assert f"from chaddr.r{tag} r join chaddr.admitted_import a on a.attempt_id=r.attempt_id" in view
    names = [spec["field"].lower().replace("-", "_") for spec in dictionary
             if spec["tag"] == tag and spec["field"] != "REC_ART"]
    assert re.findall(r"coalesce\(hex\(r\.(\w+)\),'-'\)", view) == names
    assert f"from chaddr.r{tag} where attempt_id=p_id)" in guard
print("009 attestation, source field order, post-insert gates and publication ordering checked")

# 008 accepted historical editions but rejected every later verified target.
management = files[9].read_text().lower()
assert "having count(*)=10 and (select count(*) from chaddr.schema_migration)=10" in management
assert "p_schema<>10" in management and "a.import_schema=10" in management
assert "n.import_schema is distinct from 10" in management
assert "a.import_schema in (9,10) and not exists" in management
assert "a.import_schema in (9,10) and exists" in management
body = management.split("procedure chaddr.manage_edition_at", 1)[1].split("end@")[0]
assert "begin atomic" in body and "call chaddr.lock_directory()" in body
assert "import_schema is null or import_schema between 1 and 8" in body
assert "import_schema in (9,10) and exists" in body
assert "from chaddr.completed_import c where c.attempt_id=a.attempt_id" in body
assert "target_id=active_id or target_id=previous" in body
assert "p_generation is not null" in body and "generation=generation+1" in body
print("010 historical and verified edition management guards checked")
