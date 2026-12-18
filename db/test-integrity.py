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
]
assert [hashlib.sha256(p.read_bytes()).hexdigest() for p in files[:7]] == pinned
assert len(files) == 8, "review the complete migration set"
embedded = re.findall(r'migration!\("([^"]+)"\)', (root / "crates/db2/src/migrations.rs").read_text())
assert embedded == [p.stem for p in files]
sql = files[-1].read_text().lower()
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
