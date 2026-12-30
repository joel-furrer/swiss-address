"""Local-only qualification for an authorized ZIP. Use private scratch space outside Git."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing, nullcontext
import csv
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import time

from portable import http_reader, installation
from portable_scale import execute

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "ingest"))
import verify_edition as independent


def actual_rows(site, sql):
    if site.backend == "sqlite":
        with closing(sqlite3.connect(site.db.as_uri() + "?mode=ro", uri=True)) as connection:
            yield from connection.execute(sql)
    else:
        # A pipe keeps COPY data and the original delivery out of logs and the store.
        command = f"COPY ({sql}) TO STDOUT WITH (FORMAT CSV, ENCODING 'UTF8', NULL '')"
        with subprocess.Popen(["psql", "-XqAtw", "-v", "ON_ERROR_STOP=1", "-c", command],
                              env=site.env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              encoding="utf-8") as process:
            try:
                for (line,) in csv.reader(process.stdout):
                    yield json.loads(line)
            finally:
                if process.poll() is None and not process.stdout.closed:
                    process.stdout.close()
            if process.wait(timeout=30):
                raise RuntimeError("PostgreSQL field export failed")


def audit(site, archive):
    report = dict(line.split("=", 1) for line in site.run("inspect-archive", archive).splitlines())
    names = independent.columns(ROOT / "research/discovery/dictionary.tsv")
    expected = independent.source_fields(archive, report, names)
    assert site.sql("SELECT archive_sha256,member_sha256,expected_rows FROM editions") == [
        [report["archive_sha256"], report["member_sha256"], int(report["records"])]]
    for tag, columns in names.items():
        projection = ",".join(columns[1:])
        sql = (f"SELECT json_build_array({projection}) FROM swiss_address.r{tag} ORDER BY record_no"
               if site.backend == "postgres" else f"SELECT {projection} FROM r{tag} ORDER BY record_no")
        fingerprint = hashlib.sha256()
        count = 0
        for number, *fields in actual_rows(site, sql):
            independent.fingerprint(fingerprint, tag, number,
                                    [v.encode("utf-8") if v is not None else None for v in fields])
            count += 1
        assert count == int(report[tag]) and fingerprint.digest() == expected[tag], tag
    print(site.backend, "independent source comparison passed", report["records"], flush=True)
    return report["archive_sha256"]


def workload(site, digest, *, db2_port=None):
    # Select examples from the private edition. No query or response leaves this process.
    addresses = site.sql("""
        SELECT l.postleitzahl,l.ortbez27,s.strbezl,coalesce(b.hnr,'')||coalesce(b.hnra,'')
        FROM r01 l JOIN r04 s ON l.attempt_id=s.attempt_id AND l.k_onrp=s.k_onrp
        JOIN r06 b ON b.attempt_id=s.attempt_id AND b.k_strid=s.k_strid
        WHERE b.k_hauskey%997=0 AND b.hnr IS NOT NULL ORDER BY b.k_hauskey LIMIT 200""")
    assert len(addresses) == 200
    results = []
    # Sample identical keys from the reference store. Only send queries to
    # the designated loopback service after checking the active ZIP digest.
    backend = "db2" if db2_port else site.backend
    with (nullcontext(http_reader(f"127.0.0.1:{db2_port}")) if db2_port else site.serve()) as get:
        assert get("edition")["id"] == digest
        for operation in ["search", "validate"]:
            def request(row):
                query = dict(zip(("postcode", "locality", "street", "house"), row))
                if operation == "search":
                    query = {"postcode": row[0]}
                start = time.perf_counter()
                reply = get(operation, **query)
                elapsed = (time.perf_counter() - start) * 1000
                assert reply["edition"]["id"] == digest and reply["outcome"] != "none"
                return elapsed, reply

            request(addresses[0])
            with ThreadPoolExecutor(max_workers=4) as pool:
                start = time.perf_counter()
                responses = list(pool.map(request, addresses))
                elapsed = time.perf_counter() - start
            samples = sorted(t for t, _ in responses)
            results.extend(reply for _, reply in responses)
            print(backend, operation, "p50/p95/p99 ms", *(round(samples[i], 2) for i in [99, 189, 197]),
                  "requests/s", round(len(samples) / elapsed, 1), flush=True)
        for prefix in ("80", "840", "8406", "Winterthur", "Wintertur"):
            reply = get("localities", prefix=prefix)
            assert reply["suggestions"]
            results.append(reply)
        parent = results[-3]["suggestions"][0]
        params = {"version": digest, "locality_id": parent["id"]}
        streets = get("streets", **params)
        params["street_id"] = streets["suggestions"][0]["id"]
        houses = get("houses", **params)
        params["house_id"] = houses["suggestions"][0]["id"]
        chosen = get("selection", **params)
        assert chosen["outcome"] == "unique"
        results.extend([streets, houses, chosen])
    return results


def restore(site, digest, results):
    destination = site.root / "backup"
    destination.touch(mode=0o600)
    begin = time.monotonic()
    if site.backend == "sqlite":
        size = site.db.stat().st_size
        with closing(sqlite3.connect(site.db)) as src, closing(sqlite3.connect(destination)) as dst:
            src.backup(dst)
        copied = time.monotonic()
        restored = site.root / "restored.db"
        restored.touch(mode=0o600)
        with closing(sqlite3.connect(destination)) as src, closing(sqlite3.connect(restored)) as dst:
            src.backup(dst)
        reader = site.reader.read_text().replace(str(site.db), str(restored))
        owner = site.owner.read_text().replace(str(site.db), str(restored))
        site.db = restored
    else:
        size = int(site.psql("SELECT pg_database_size(current_database());"))
        subprocess.run(["pg_dump", "-Fc", "-f", destination], env=site.env, check=True, timeout=1800)
        copied = time.monotonic()
        site.create_database("restored")
        subprocess.run(["pg_restore", "-1", "-e", "-d", "restored", destination],
                       env=site.env, check=True, timeout=1800)
        site.check_restored_reader()
        reader = site.reader.read_text().replace("directory_test", "restored")
        owner = site.owner.read_text().replace("directory_test", "restored")
    print(site.backend, "database and backup bytes", size, destination.stat().st_size,
          "backup and restore seconds", round(copied - begin, 3), round(time.monotonic() - copied, 3), flush=True)
    site.reader = site.root / "restored-reader.toml"
    site.reader.write_text(reader)
    config = site.root / "restored-owner.toml"
    config.write_text(owner)
    site.run("migrate", "--config", config)
    execute(site, "dataset", "verify", digest, "--config", config)
    assert results == workload(site, digest)
    print(site.backend, "restored queries and receipts matched", flush=True)


def run(binary, archive, db2_port=None):
    if shutil.disk_usage(os.environ.get("TMPDIR", "/tmp")).free < 30 * 1024**3:
        raise RuntimeError("keep at least 30 GiB free for the private rehearsal")
    responses = {}
    for backend in (("sqlite",) if db2_port else ("sqlite", "postgres")):
        with installation(binary, backend) as site:
            digest = site.run("inspect-archive", archive).split("archive_sha256=")[1].splitlines()[0]
            if db2_port:
                execute(site, "import", "--archive", archive, "--expected-sha256", digest,
                        "--config", site.owner)
                reference = workload(site, digest)
                actual = workload(site, digest, db2_port=db2_port)
                assert reference == actual, "Db2 and SQLite HTTP responses differ"
                print(len(actual), "matching Db2 and SQLite HTTP responses")
                return
            for step in ("initial", "verify", "replay"):
                args = (["dataset", "verify", digest] if step == "verify" else
                        ["import", "--archive", archive, "--expected-sha256", digest])
                output, timing = execute(site, *args, "--config", site.owner)
                if step != "verify":
                    assert json.loads(output)["replayed"] == (step == "replay")
                print(backend, step, timing, flush=True)
            assert audit(site, archive) == digest
            responses[backend] = workload(site, digest)
            restore(site, digest, responses[backend])
    assert responses["sqlite"] == responses["postgres"], "cross-engine mismatch"
    print(len(responses["sqlite"]), "matching private HTTP responses")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--compare-db2-port", type=int,
                        help="only compare a loopback Db2 API to a fresh SQLite import")
    args = parser.parse_args()
    if not __debug__:
        parser.error("enable assertions")
    if args.compare_db2_port is not None and not 1 <= args.compare_db2_port <= 65535:
        parser.error("invalid Db2 API port")
    os.umask(0o077)
    run(args.binary, args.archive, args.compare_db2_port)
