"""Exercise the installed CLI and HTTP v1 using disposable, synthetic databases only."""
import argparse
from contextlib import contextmanager
import csv
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import signal
import sqlite3
import subprocess
from tempfile import TemporaryDirectory
import time
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import ProxyHandler, build_opener
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


# The first route goes via a different real postal locality and district.
# The other two localities have no addresses and must not become suggestions.
ROWS = [
    "00;20440229;000007",
    "01;0001;371;10;2500;00;2500;Biel;Biel Bienne;BE;1;;;20440101;250000;J",
    "01;0002;371;10;2500;01;2500;Office;Office;BE;1;;;20440101;250001;J",
    "01;0003;371;10;2501;00;2501;Route;Route;BE;1;;;20440101;250100;J",
    "02;01;001;2;2;Bienne;Bienne",
    "02;01;002;1;2;Other;Other",
    "03;371;Biel;BE;0",
    "04;01;1;École;École Straße;École;École Straße;1;1;J;;",
    "04;02;1;ABC;ABCD;ABC;ABCD;1;1;J;;",
    "04;03;1;Über;Überbauung;Über;Überbauung;1;1;J;;",
    "05;01;1;2;A_!;A_!%;Rue A;Rue B;1;2",
    "05;02;1;4;Old;Old street;Old;Old street;1;2",
    "06;001;01;10;;J;;",
    "06;002;01;2;a;J;;",
    "06;003;01;;;J;;",
    "06;004;01;10;;J;;",
    "06;005;01;;a;J;;",
    *[f"06;{n + 100};03;{n};;J;;" for n in range(1, 22)],
    '07;006;001;L’œuvre "Nord", 1 ;2',
    "08;001;250100;250001;000001;002;000001;Dépot",
    "08;002;000000;000000;0;0;0;",
]


def archive(path, rows=ROWS):
    date = rows[0].split(";")[1]
    member = ZipInfo(f"Post_Adressdaten{date}.csv", (2020, 1, 1, 0, 0, 0))
    data = ("\r\n".join(rows) + "\r\n").encode("cp1252")
    with ZipFile(path, "x") as writer:
        writer.writestr(member, data, compress_type=ZIP_DEFLATED)
    return sha256(path.read_bytes()).hexdigest()


class Site:
    def __init__(self, binary, backend, root):
        self.binary = Path(binary).resolve(strict=True)
        self.backend = backend
        self.root = root
        self.db = root / "directory.sqlite"
        self.owner = root / "owner.toml"
        self.reader = root / "reader.toml"
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(("SWISS_ADDRESS_", "PG"))}
        self.env.update(PGHOST=str(root), PGUSER="test_admin", PGDATABASE="directory_test", PGPORT="5432")
        for config, login in [(self.owner, "directory_owner"), (self.reader, "directory_reader")]:
            if backend == "postgres":
                settings = (f"database='directory_test'\nreader='{login}'\n"
                            f"postgres_host={json.dumps(str(root))}\npostgres_port=5432\n")
            else:
                settings = f"sqlite_path={json.dumps(str(self.db))}\n"
            config.write_text(f"backend='{backend}'\nlisten='127.0.0.1:0'\n" + settings)

    def run(self, *args, ok=True):
        result = subprocess.run([self.binary, *args], env=self.env, capture_output=True, text=True, timeout=60)
        if ok != (result.returncode == 0) or result.returncode < 0 or (not ok and not result.stderr):
            raise AssertionError(f"{args[0]} exited {result.returncode}: {result.stderr[-600:]}")
        return result.stdout

    def psql(self, statement, *, database="directory_test", user="test_admin", denied=False):
        result = subprocess.run(
            ["psql", "-XqAtw", "-v", "ON_ERROR_STOP=1", "-U", user, "-d", database],
            env=self.env, input=statement, text=True, capture_output=True, timeout=15,
        )
        if denied:
            assert result.returncode == 3 and "permission denied" in result.stderr, result
        elif result.returncode:
            raise AssertionError(result.stderr[-600:])
        return result.stdout

    def create_database(self, name):
        # A database-level ACL is outside a single-database pg_dump.
        assert name in ("directory_test", "restored")
        self.psql(f"""
            CREATE DATABASE {name} WITH OWNER directory_owner TEMPLATE template0;
            REVOKE ALL ON DATABASE {name} FROM PUBLIC;
            GRANT CONNECT ON DATABASE {name} TO directory_reader;
        """, database="postgres")
        permissions = self.psql(f"""
            SELECT has_database_privilege('outsider','{name}','CONNECT'),
                   has_database_privilege('directory_reader','{name}','CONNECT'),
                   has_database_privilege('directory_reader','{name}','TEMP');
        """, database="postgres")
        assert permissions.strip() == "f|t|f"

    def check_restored_reader(self):
        self.psql("SELECT * FROM swiss_address.directory_index LIMIT 1;",
                  database="restored", user="directory_reader")
        self.psql("DELETE FROM swiss_address.r01 WHERE false;",
                  database="restored", user="directory_reader", denied=True)

    def sql(self, statement):
        if self.backend == "postgres":
            # psql emits JSON to preserve SQL NULL, quotes and padding. The
            # aggregate here is bounded by the small synthetic fixture.
            result = self.psql(f"SET search_path=swiss_address;\n"
                               f"SELECT COALESCE(json_agg(t), '[]') FROM ({statement}) t;")
            return [list(row.values()) for row in json.loads(result)]
        connection = sqlite3.connect(self.db.as_uri() + "?mode=ro", uri=True)
        try:
            return [list(row) for row in connection.execute(statement)]
        finally:
            connection.close()

    @contextmanager
    def serve(self):
        # Let the kernel choose the port. No fixed port or bind/release race.
        log = self.root / "serve.log"
        with log.open("w") as output:
            server = subprocess.Popen(
                [self.binary, "serve", "--config", self.reader], env=self.env,
                start_new_session=True, stderr=output, stdout=output,
            )
        try:
            deadline = time.monotonic() + 15
            while server.poll() is None and time.monotonic() < deadline:
                address = re.search(r"listening on (127\.0\.0\.1:\d+)\n", log.read_text())
                if address:
                    break
                time.sleep(0.025)
            else:
                raise RuntimeError("server did not bind: " + log.read_text()[-500:])
            self.env["SWISS_ADDRESS_API_URL"] = f"http://{address[1]}/api/v1"
            yield http_reader(address[1])
        finally:
            self.env.pop("SWISS_ADDRESS_API_URL", None)
            server.terminate()
            try:
                assert server.wait(timeout=15) == 0, log.read_text()[-500:]
            except subprocess.TimeoutExpired:
                os.killpg(server.pid, signal.SIGKILL)
                server.wait(timeout=5)
                raise


def http_reader(address):
    opener = build_opener(ProxyHandler({}))

    def get(route, expected=200, **query):
        url = f"http://{address}/api/v1/{route}?" + urlencode(query)
        try:
            reply = opener.open(url, timeout=10)
        except HTTPError as error:
            reply = error
        with reply:
            assert reply.status == expected, (route, reply.status, reply.read(512))
            assert reply.headers.get_content_type() == "application/json"
            assert reply.headers.get("Cache-Control") == "no-store"
            return json.load(reply)

    return get


@contextmanager
def cluster(site):
    if site.backend == "sqlite":
        yield
        return

    data = site.root / "pgdata"
    subprocess.run(
        ["initdb", "-D", data, "-U", "test_admin", "--encoding=UTF8", "--locale=C.UTF-8",
         "--auth-local=trust", "--auth-host=reject"], env=site.env, check=True, timeout=60,
        stdout=subprocess.DEVNULL,
    )
    # Trust exists only behind a mode-0700 Unix socket directory. No TCP.
    socket = str(site.root).replace("'", "''").replace("\\", "\\\\")
    with (data / "postgresql.conf").open("a") as config:
        config.write(f"\nlisten_addresses=''\nunix_socket_directories='{socket}'\nport=5432\n")
    control = ["pg_ctl", "-D", data, "-w", "-t", "30"]
    subprocess.run([*control, "-l", site.root / "pg.log", "start"], env=site.env, check=True, timeout=40)
    try:
        site.psql("CREATE ROLE directory_owner LOGIN; CREATE ROLE directory_reader LOGIN; "
                  "CREATE ROLE outsider LOGIN;", database="postgres")
        site.create_database("directory_test")
        yield
    finally:
        subprocess.run([*control, "-m", "fast", "stop"], env=site.env, check=True, timeout=40)


@contextmanager
def installation(binary, backend):
    with TemporaryDirectory(prefix="directory-") as tmp:
        site = Site(binary, backend, Path(tmp).resolve())
        with cluster(site):
            site.run("migrate", "--config", site.owner)
            if backend == "postgres":
                site.psql("""
                    SET search_path=swiss_address;
                    GRANT USAGE ON SCHEMA swiss_address TO directory_reader;
                    GRANT SELECT ON directory_migrations, selections, directory_index,
                        r01, r02, r04, r05, r06 TO directory_reader;
                """)
            yield site


def verify_source(site, path, digest):
    """Compare each decoded field directly with its named SQL column and global position."""
    assert sha256(path.read_bytes()).hexdigest() == digest
    with ZipFile(path) as source:
        [name] = source.namelist()
        member = source.read(name)
    lines = member.decode("cp1252").splitlines()
    assert lines == ROWS
    assert site.sql("SELECT archive_sha256,archive_bytes,member_name,member_sha256,"
                    "member_bytes,expected_rows FROM editions") == [
        [digest, path.stat().st_size, name, sha256(member).hexdigest(), len(member), len(lines)]
    ]
    dictionary = Path(__file__).resolve().parents[1] / "research/discovery/dictionary.tsv"
    columns = {f"{i:02}": [] for i in range(9)}
    with dictionary.open(encoding="utf8") as stream:
        for row in csv.DictReader(stream, delimiter="\t"):
            if row["field"] != "REC_ART":
                columns[row["tag"]].append(row["field"].lower().replace("-", "_"))
    for tag, names in columns.items():
        expected = [[n, *(value or None for value in line.split(";")[1:])]
                    for n, line in enumerate(lines, 1) if line.startswith(tag + ";")]
        assert expected and all(len(row) == 1 + len(names) for row in expected)
        actual = site.sql(f"SELECT record_no,{','.join(names)} FROM r{tag} ORDER BY record_no")
        assert actual == expected, tag
    audit = dict(site.sql("SELECT rule,occurrences FROM source_audit"))
    assert audit["ROUTE_APLZ_DIFFERENT"] == audit["ROUTE_CODES_ZERO"] == 1
    assert audit["HOUSE_DESIGNATION_MISSING"] == audit["HOUSE_SUFFIX_ONLY"] == 1
    assert site.sql("SELECT generation FROM selections") == [[1]]


def verify_api(get, digest, *, date="20440229", code="000007"):
    assert get("ready")["published"]
    edition = {"id": digest, "code": code, "effective_date": date, "records": len(ROWS)}
    assert get("edition") == edition
    get("edition", 404, version="f" * 64)
    get("selection", 400)
    get("search", 400, postcode="100%")

    responses = []

    def query(route, **args):
        result = get(route, **args)
        assert result["edition"] == edition
        responses.append((route, args, result))
        return result

    local = query("localities", prefix="2500")
    assert local["auto_select"] and not local["truncated"]
    assert local["suggestions"] == [dict(id="1", postcode="2500", locality="Biel Bienne",
                                         canton="BE", supplement="00", matched_name="Biel Bienne")]
    assert not query("localities", prefix="250")["auto_select"]
    assert query("localities", prefix="bieNNE")["suggestions"][0]["matched_name"] == "Bienne"
    assert query("localities", prefix="Biel Biene")["suggestions"][0]["id"] == "1"
    for invalid in ["Biel%", "Other", "2501", "x' OR 1=1 --"]:
        assert query("localities", prefix=invalid)["suggestions"] == []
    parent = dict(version=digest, locality_id="1")
    streets = query("streets", **parent)["suggestions"]
    assert [row["street"] for row in streets] == ["École Straße", "Überbauung"]
    assert query("streets", **parent, prefix="A_!%")["suggestions"][0]["matched_name"] == "A_!%"
    assert query("streets", **parent, prefix="école STRASSE")["suggestions"][0]["id"] == "1"
    assert query("streets", **parent, prefix="A%")["suggestions"] == []
    assert query("houses", **parent, street_id="3")["truncated"]
    street = dict(**parent, street_id="1")
    houses = query("houses", **street)["suggestions"]
    assert [(h["id"], h["house"]) for h in houses] == [
        ("2", "2a"), ("1", "10"), ("4", "10"), ("3", ""), ("5", "a")
    ]
    assert query("houses", **street, unnumbered="true")["suggestions"] == [dict(id="3", house="")]
    assert query("selection", **street, house_id="1")["outcome"] == "unique"
    assert query("selection", **street, house_id="101")["outcome"] == "none"
    assert query("selection", version=digest, locality_id="2", street_id="1", house_id="1")["outcome"] == "none"
    assert query("search", **parent)["addresses"][0]["house"] == "2a"
    assert query("search", **street)["addresses"][0]["id"] == "2"
    addresses = query("search", postcode="2500")
    assert addresses["truncated"] and len(addresses["addresses"]) == 20
    assert addresses["addresses"][0]["id"] == "001"
    assert query("search", locality="Bienne", street="A_!%")["outcome"] == "multiple"
    assert query("search", locality="Bienne", street="A%")["outcome"] == "none"
    assert query("search", postcode="2501")["outcome"] == "none"
    exact = dict(postcode="2500", locality="Bienne", street="école STRAẞE")
    result = query("validate", **exact, house="10")
    assert result["outcome"] == "multiple" and [a["id"] for a in result["addresses"]] == ["001", "004"]
    assert query("validate", **exact, house="2A")["outcome"] == "unique"
    assert query("validate", **exact, house="9")["outcome"] == "none"
    assert query("validate", postcode="2500", locality="Biel", street="Rue A")["addresses"][0]["id"] == "003"
    assert query("validate", postcode="2500", locality="Biel", street="Old street")["outcome"] == "none"
    assert query("autocomplete", kind="locality", prefix="Bi")["suggestions"][0]["locality"] == "Biel Bienne"
    assert query("autocomplete", kind="street", prefix="é", postcode="2500",
                 locality="Biel Bienne")["suggestions"][0]["street"] == "École Straße"
    return responses


def verify_cli(site, path, digest, get):
    # Verify the guides' inspection, staging and remote command paths against
    # the same bytes and loopback API as the database contract.
    member = site.root / "member.csv"
    with ZipFile(path) as fixture:
        member.write_bytes(fixture.read(fixture.namelist()[0]))
    report = site.run("inspect-archive", path)
    assert report.endswith(site.run("inspect", member))
    assert f"archive_sha256={digest}\n" in report
    staging = site.root / "stage"
    assert site.run("stage", path, staging) == report
    manifest = (staging / "manifest").read_text()
    assert manifest.startswith(report)
    site.run("stage", path, staging, ok=False)
    assert (staging / "manifest").read_text() == manifest

    assert json.loads(site.run("health")) == get("ready")
    assert json.loads(site.run("edition")) == json.loads(site.run("dataset", "status")) == get("edition")
    assert json.loads(site.run("search", "--postcode", "2500")) == get("search", postcode="2500")
    for house in ("10", "2a", "9"):
        actual = site.run("validate", "--postcode", "2500", "--locality", "Bienne",
                          "--street", "École Straße", "--house", house)
        assert json.loads(actual) == get("validate", postcode="2500", locality="Bienne",
                                        street="École Straße", house=house)
    assert json.loads(site.run("dataset", "prune", digest, "--config", site.owner)) == {
        "sha256": digest, "status": "ACTIVE",
    }
    assert get("edition")["id"] == digest


def verify(binary, backend):
    with installation(binary, backend) as site:
        site.run("migrate", "--config", site.owner)
        site.run("doctor", "--config", site.reader)
        if backend == "postgres":
            # A login with an implicit SET ROLE must not silently gain authority.
            site.psql("GRANT directory_owner TO directory_reader; "
                      "ALTER ROLE directory_reader SET role TO directory_owner;")
            site.run("doctor", "--config", site.reader, ok=False)
            site.psql("ALTER ROLE directory_reader RESET role; "
                      "REVOKE directory_owner FROM directory_reader;")
            site.run("doctor", "--config", site.reader)
            site.psql("SELECT source_name FROM swiss_address.available_editions;", user="directory_reader", denied=True)
            site.psql("DELETE FROM swiss_address.r01;", user="directory_reader", denied=True)
            site.psql("CREATE TABLE swiss_address.forbidden (id integer);", user="directory_reader", denied=True)
        else:
            assert site.db.stat().st_mode & 0o777 == 0o600
            assert site.sql("PRAGMA journal_mode") == [["wal"]]
            link = site.root / "linked.db"
            link.symlink_to(site.db)
            invalid = site.root / "linked.toml"
            invalid.write_text(site.reader.read_text().replace(site.db.name, link.name))
            site.run("doctor", "--config", invalid, ok=False)
            site.db.chmod(0o644)
            site.run("doctor", "--config", site.reader, ok=False)
            site.db.chmod(0o600)
            nested = site.root / "nested"
            nested.mkdir(mode=0o700)
            alias = site.root / "alias"
            alias.symlink_to(site.root, target_is_directory=True)
            invalid.write_text(site.reader.read_text().replace(str(site.db), str(alias / "nested" / "new.db")))
            site.run("migrate", "--config", invalid, ok=False)
            assert not (nested / "new.db").exists()
            fifo = site.root / "config-pipe"
            os.mkfifo(fifo)
            site.run("config", "check", "--config", fifo, ok=False)
            other = site.root / "unrelated.db"
            other.touch(mode=0o600)
            connection = sqlite3.connect(other)
            try:
                connection.execute("CREATE TABLE sqliteXarchive(legacy TEXT)")
                connection.commit()
                invalid.write_text(site.reader.read_text().replace(site.db.name, other.name))
                site.run("migrate", "--config", invalid, ok=False)
                assert connection.execute("PRAGMA journal_mode").fetchone() == ("delete",)
                assert connection.execute("SELECT name FROM sqlite_schema").fetchall() == [("sqliteXarchive",)]
                connection.execute("CREATE TABLE directory_migrations(version INTEGER, sha256 TEXT)")
                connection.execute("INSERT INTO directory_migrations VALUES (1, 'foreign')")
                connection.commit()
                site.run("migrate", "--config", invalid, ok=False)
                assert connection.execute("PRAGMA journal_mode").fetchone() == ("delete",)
                assert connection.execute("SELECT * FROM directory_migrations").fetchall() == [(1, "foreign")]
            finally:
                connection.close()

        path = site.root / "initial.zip"
        digest = archive(path)
        with site.serve() as get:
            assert get("live") == {"live": True}
            assert get("ready")["published"] is False
            get("edition", 503)
            site.run("import", "--config", site.owner, "--archive", path, "--expected-sha256", "0" * 64, ok=False)
            assert get("ready")["published"] is False
            for _ in range(2):
                site.run("import", "--config", site.owner, "--archive", path, "--expected-sha256", digest)
            verify_source(site, path, digest)
            responses = verify_api(get, digest)
            verify_cli(site, path, digest, get)
            for name, extra in [
                ("duplicate", "06;0001;01;9;;J;;"),
                ("orphan", "06;999;999;9;;J;;"),
                ("routing", "08;003;555500;250000;0;0;0;"),
            ]:
                bad = site.root / (name + ".zip")
                archive(bad, ["00;20440301;000008", *ROWS[1:], extra])
                site.run("import", "--config", site.owner, "--archive", bad, ok=False)
                assert get("edition")["id"] == digest
        site.run("doctor", "--config", site.reader)
        verify_source(site, path, digest)
        with site.serve() as get:
            assert verify_api(get, digest) == responses, "results changed after restarting the service"
        print(f"{backend} passed migrations, permissions, source fidelity, rejection, HTTP and restart checks")
        return responses


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--backend", choices=("sqlite", "postgres"))
    args = parser.parse_args()
    if not __debug__:
        parser.error("run without Python optimization to enable assertions")
    if args.backend:
        verify(args.binary, args.backend)
    else:
        sqlite = verify(args.binary, "sqlite")
        postgres = verify(args.binary, "postgres")
        assert sqlite == postgres, "cross-backend HTTP responses differ"
        print(f"{len(sqlite)} complete directory responses matched across SQLite and PostgreSQL")
