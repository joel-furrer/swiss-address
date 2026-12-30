"""Local, synthetic scale rehearsal. No external input or existing database is accepted."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
import hashlib
import io
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import time
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

from portable import installation


def generate(path, places):
    """Each postcode has 100 streets, each street has 20 routed entrances."""
    info = ZipInfo("Post_Adressdaten20440229.csv", (2020, 1, 1, 0, 0, 0))
    info.compress_type = ZIP_DEFLATED
    with ZipFile(path, "x") as archive, archive.open(info, "w") as member:
        with io.TextIOWrapper(member, encoding="cp1252", newline="\r\n") as out:
            out.write("00;20440229;000007\n03;371;Test;BE;0\n")
            for number in range(1, places + 1):
                code = 2000 + number
                out.write(f"01;{number};371;10;{code};00;{code};Ort{number};Ort{number};BE;1;;;20440101;{code}00;J\n")
                out.write(f"02;{number};001;2;2;Test{number};Test{number}\n")
                for index in range(100):
                    street = number * 100 + index
                    label = f"École {index}"
                    out.write(f"04;{street};{number};{label};{label};{label};{label};1;1;J;;\n")
                    if index == 0:
                        out.write(f"05;{street};{street};2;Rue;Rue;Rue;Rue;1;2\n")
                    for n in range(1, 21):
                        key = street * 100 + n
                        out.write(f"06;{key};{street};{n};;J;N;\n")
                        if n == 1 and index == 0:
                            out.write(f"07;{key};{key};Villa;2\n")
                        out.write(f"08;{key};{code}00;{code}00;000001;002;000001;\n")
    return hashlib.sha256(path.read_bytes()).hexdigest()


def execute(site, *args):
    start = time.perf_counter()
    with subprocess.Popen([site.binary, *args], env=site.env, stdout=subprocess.PIPE, text=True) as process:
        peak = 0
        while process.poll() is None:
            if time.perf_counter() - start > 3600:
                process.kill()
                raise TimeoutError(args[0])
            try:
                status = Path(f"/proc/{process.pid}/status").read_text()
            except (FileNotFoundError, ProcessLookupError):
                continue
            for line in status.splitlines():
                if line.startswith("VmHWM:"):
                    peak = max(peak, int(line.split()[1]))
            time.sleep(0.02)
        output = process.stdout.read()
        assert process.returncode == 0, args[0]
    return output, {"seconds": round(time.perf_counter() - start, 3), "cli_peak_kib_sampled": peak}


def latency(get, places, operation):
    def lookup(n):
        place = 1 + (n * 137) % places
        filters = {"postcode": str(2000 + place)}
        if operation == "validate":
            filters.update(locality=f"Ort{place}", street=f"école {n % 100}", house="17")
        start = time.perf_counter()
        result = get(operation, **filters)
        assert result["outcome"] == ("unique" if operation == "validate" else "multiple")
        assert result["addresses"][0]["postcode"] == filters["postcode"]
        return (time.perf_counter() - start) * 1000
    lookup(0)
    with ThreadPoolExecutor(max_workers=4) as pool:
        start = time.perf_counter()
        samples = sorted(pool.map(lookup, range(200)))
        elapsed = time.perf_counter() - start
    return {"p50_ms": round(samples[99], 2), "p95_ms": round(samples[189], 2),
            "p99_ms": round(samples[197], 2), "requests_per_second": round(len(samples) / elapsed, 1)}


def exercise(binary, backend, places):
    with installation(binary, backend) as site:
        if shutil.disk_usage(site.root).free < 30 * 1024**3:
            raise RuntimeError("keep at least 30 GiB free for the scale rehearsal")
        fixture = site.root / "synthetic.zip"
        digest = generate(fixture, places)
        print(backend, digest, fixture.stat().st_size, "compressed bytes", flush=True)
        for step in ["initial", "verify", "replay"]:
            args = (["dataset", "verify", digest] if step == "verify" else
                    ["import", "--archive", fixture, "--expected-sha256", digest])
            reply, timing = execute(site, *args, "--config", site.owner)
            if step != "verify":
                assert json.loads(reply)["replayed"] == (step == "replay")
            print(backend, step, timing, flush=True)
        with site.serve() as get:
            assert get("edition")["records"] == places * 4104 + 2
            for operation in ["search", "validate"]:
                print(backend, operation, latency(get, places, operation), flush=True)
        destination = site.root / "backup"
        destination.touch(mode=0o600)
        start = time.perf_counter()
        if backend == "sqlite":
            size = site.db.stat().st_size
            with closing(sqlite3.connect(site.db)) as src, closing(sqlite3.connect(destination)) as dst:
                src.backup(dst)
            copied = time.perf_counter()
            restored = site.root / "restored.db"
            restored.touch(mode=0o600)
            with closing(sqlite3.connect(destination)) as src, closing(sqlite3.connect(restored)) as dst:
                src.backup(dst)
            settings = site.owner.read_text().replace(str(site.db), str(restored))
            reader = site.reader.read_text().replace(str(site.db), str(restored))
        else:
            size = int(site.psql("SELECT pg_database_size(current_database());"))
            subprocess.run(["pg_dump", "-Fc", "-f", destination], env=site.env, check=True, timeout=1800)
            copied = time.perf_counter()
            site.create_database("restored")
            subprocess.run(["pg_restore", "-1", "-e", "-d", "restored", destination],
                           env=site.env, check=True, timeout=1800)
            settings = site.owner.read_text().replace("directory_test", "restored")
            site.check_restored_reader()
            reader = site.reader.read_text().replace("directory_test", "restored")
        print(backend, {"database_bytes": size, "backup_bytes": destination.stat().st_size,
                        "backup_s": round(copied-start, 3), "restore_s": round(time.perf_counter()-copied, 3)}, flush=True)
        config = site.root / "restored.toml"
        config.write_text(settings)
        site.run("migrate", "--config", config)
        execute(site, "dataset", "verify", digest, "--config", config)
        site.reader = site.root / "restored-reader.toml"
        site.reader.write_text(reader)
        with site.serve() as get:
            assert get("edition")["id"] == digest
            assert get("validate", postcode="2001", locality="Ort1", street="École 1", house="17")["outcome"] == "unique"
        print(backend, "verified restored edition", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--backend", choices=["sqlite", "postgres"], required=True)
    parser.add_argument("--places", type=int, default=10)
    args = parser.parse_args()
    if not __debug__ or not 1 <= args.places <= 1000:
        parser.error("enable assertions and choose 1 to 1000 places")
    exercise(args.binary, args.backend, args.places)
