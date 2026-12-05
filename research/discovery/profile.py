"""Profile one Swiss Post sorting directory locally. Print aggregate Markdown only."""

import argparse
from collections import Counter, defaultdict
import csv
from dataclasses import astuple, dataclass
from datetime import date
import hashlib
from functools import lru_cache
from pathlib import Path
import re
import sqlite3
import stat
import sys
import tempfile
from zipfile import BadZipFile, ZipFile

ARCHIVE_LIMIT = 64 * 1024 * 1024
MEMBER_LIMIT = 512 * 1024 * 1024
LINE_LIMIT = 4096
RECORDS = ["NEW_HEA", "NEW_PLZ1", "NEW_PLZ2", "NEW_COM", "NEW_STR",
           "NEW_STRA", "NEW_GEB", "NEW_GEBA", "NEW_BOT_B"]
# Spool numeric join columns plus the few locality fields needed for natural-key checks.
COLUMNS = {
    "00": [], "01": [1, 2, 6, 12, 14], "02": [1, 2], "03": [1, 4],
    "04": [1, 2, 11], "05": [1, 2], "06": [1, 2, 7], "07": [1, 2], "08": [1, 2, 3],
}
# A self-reference may point to an office or to an agglomeration centre.
# True excludes documented or empirically examined zero sentinels from the join.
LINKS = [
    ("01", "c2", "03", "c1", False), ("01", "c6", "01", "c4", False),
    ("01", "c12", "01", "c1", False),
    ("01", "c14", "01", "postal6", False), ("02", "c1", "01", "c1", False),
    ("03", "c4", "03", "c1", True), ("04", "c2", "01", "c1", False),
    ("04", "c11", "01", "c1", True), ("05", "c2", "04", "c1", False),
    ("06", "c2", "04", "c1", False), ("06", "c7", "01", "c1", True),
    ("07", "c2", "06", "c1", False), ("08", "c1", "06", "c1", False),
    ("08", "c2", "01", "postal6", False), ("08", "c3", "01", "postal6", True),
]
# Business-code checks documented in guide sections 2.3.2 through 2.3.9.
LANG = {"1", "2", "3", "4"}
YN = {"J", "N"}
CANTONS = set("AG AI AR BE BL BS FR GE GL GR JU LU NE NW OW SG SH SO SZ TG TI UR VD VS ZG ZH FL DE".split())
DOMAINS = {
    ("01", 3): {"10", "20", "30", "40", "80"}, ("01", 9): CANTONS,
    ("01", 10): LANG, ("01", 11): LANG, ("01", 15): YN,
    ("02", 3): {"2"}, ("02", 4): LANG, ("03", 3): CANTONS,
    ("04", 7): {"1", "2"}, ("04", 8): LANG, ("04", 9): YN, ("04", 10): YN,
    ("05", 3): {"2", "3", "4"}, ("05", 8): {"1", "2"}, ("05", 9): LANG,
    ("06", 5): YN, ("06", 6): YN, ("07", 4): {"2"},
}


class ProfileError(ValueError):
    pass


def dictionary():
    fields = defaultdict(list)
    with Path(__file__).with_name("dictionary.tsv").open(encoding="utf-8") as file:
        for entry in csv.DictReader(file, delimiter="\t"):
            fields[entry["tag"]].append(entry)
    return dict(fields)


@lru_cache(maxsize=1024)
def valid_date(value):
    try:
        return len(value) == 8 and value.isascii() and value.isdigit() and bool(
            date(int(value[:4]), int(value[4:6]), int(value[6:]))
        )
    except ValueError:
        return False


@dataclass(slots=True)
class FieldStats:
    empty: int = 0
    maximum: int = 0
    over_width: int = 0
    malformed: int = 0
    outside_domain: int = 0

    def observe(self, tag, index, kind, width, value):
        if not value:
            self.empty += 1
            return
        self.maximum = max(self.maximum, len(value))
        self.over_width += len(value) > width
        digits = value.isascii() and value.isdigit()
        self.malformed += ((kind == "N" and not digits) or
                           (kind == "D" and not valid_date(value)))
        field = (tag, index)
        domain = DOMAINS.get(field)
        if domain is not None:
            code = (value.lstrip("0") or "0") if kind == "N" and digits else value
            self.outside_domain += code not in domain
        elif field == ("01", 4):
            self.outside_domain += not (digits and len(value) == 4 and value[0] != "0")
        elif field == ("01", 5):
            self.outside_domain += not (digits and len(value) == 2)
        elif field == ("02", 2):
            number = key_number(value)
            self.outside_domain += number is None or not 1 <= number <= 999


def archive_member(archive):
    infos = archive.infolist()
    if len(infos) != 1:
        raise ProfileError("expected exactly one ZIP member")
    info = infos[0]
    if not re.fullmatch(r"Post_Adressdaten[0-9]{8}\.csv", info.orig_filename):
        raise ProfileError("unexpected ZIP member path")
    kind = stat.S_IFMT(info.external_attr >> 16)
    if kind not in (0, stat.S_IFREG) or info.flag_bits & 1:
        raise ProfileError("expected an unencrypted regular file")
    if not 0 < info.file_size <= MEMBER_LIMIT:
        raise ProfileError("member size outside discovery limit")
    return info


def key_number(value):
    if value and value.isascii() and value.isdigit() and len(value) <= 18:
        return int(value)
    return None


def spool_rows(db, tag, pending):
    if pending:
        slots = ",".join("?" for _ in pending[0])
        db.executemany(f"insert into r{tag} values ({slots})", pending)
        pending.clear()


def field_name(fields, tag, col):
    if col == "postal6":
        return "POSTLEITZAHL + PLZ_ZZ"
    return fields[tag][int(col[1:])]["field"]


def relational_report(db, fields):
    def one(sql):
        return db.execute(sql).fetchone()[0]

    def duplicates(tag, cols):
        present = " and ".join(f"{col} is not null" for col in cols)
        return one(f"""select coalesce(sum(n-1),0) from
            (select count(*) as n from r{tag} where {present}
             group by {','.join(cols)} having n > 1)""")

    out = ["", "## Key checks", "", "| Record | Key tested | Duplicate rows beyond first |",
           "| --- | --- | ---: |"]
    for tag in COLUMNS:
        if tag == "00":
            continue
        cols = ["c1", "c2"] if tag == "02" else ["c1"]
        for test in ([cols, ["postal6"], ["c4"], ["c4", "c7"], ["c4", "c8"]] if tag == "01" else [cols]):
            db.execute(f"create index i{tag}_{'_'.join(test)} on r{tag} ({','.join(test)})")
            names = ", ".join(field_name(fields, tag, col) for col in test)
            out.append(f"| {tag} | {names} | {duplicates(tag, test)} |")

    out += ["", "## Link checks", "",
            "Counts use numeric identifiers. Empty and nonnumeric inputs are excluded. "
            "The zero column counts source rows explicitly excluded as sentinel candidates.",
            "", "| Source | Target | Comparable rows | Zero excluded | Rows without match | Distinct missing values |",
            "| --- | --- | ---: | ---: | ---: | ---: |"]
    for child, fk, parent, pk, skip_zero in LINKS:
        where = f"a.{fk} is not null" + (f" and a.{fk} <> 0" if skip_zero else "")
        total = one(f"select count(*) from r{child} a where {where}")
        zeros = one(f"select count(*) from r{child} where {fk} = 0") if skip_zero else 0
        missing, distinct = db.execute(f"""select count(*), count(distinct a.{fk}) from r{child} a where {where}
            and not exists (select 1 from r{parent} p where p.{pk} = a.{fk})""").fetchone()
        out.append(f"| {child}.{field_name(fields, child, fk)} | {parent}.{field_name(fields, parent, pk)} "
                   f"| {total} | {zeros} | {missing} | {distinct} |")
    unrouted = one("select count(*) from r06 a where not exists (select 1 from r08 b where b.c1=a.c1)")
    mismatched = one("""select count(*) from r01 a join r01 b on b.c1=a.c12 where a.c14<>b.postal6""")
    incorrect_aplz = one("""select count(*) from r08 b join r06 h on h.c1=b.c1
        join r04 s on s.c1=h.c2 join r01 p on p.c1=s.c2 where b.c2<>p.postal6""")
    zero_routing = one("select count(*) from r08 where c2=0 and c3=0")
    shared = one("select count(*) from (select c4 from r01 group by c4 having count(*) > 1)")
    out += ["", f"Postal codes shared between multiple postal localities: {shared}.",
            f"Rows with both sorting postal codes numerically zero: {zero_routing}.",
            f"Buildings without a sorting record: {unrouted}.",
            f"Delivery office code differs from the resolved office's composite postal code: {mismatched}.",
            f"Sorting address code differs from the building's street locality code: {incorrect_aplz}."]
    return out


def profile(path, db):
    fields = dictionary()
    stats = {tag: [FieldStats() for _ in entries] for tag, entries in fields.items()}
    pending = {tag: [] for tag in COLUMNS}
    for tag, cols in COLUMNS.items():
        names = [f"c{index} integer" for index in cols]
        if tag == "01":
            names.extend(["postal6 integer", "c4 integer", "c7 text", "c8 text"])
        if names:
            db.execute(f"create table r{tag} ({','.join(names)})")
    widths = {tag: [int(f["type"][1:]) for f in entries] for tag, entries in fields.items()}
    counts, endings, max_line = Counter(), Counter(), Counter()
    total_bytes = total_rows = quoted = non_ascii = invalid_utf8 = controls = 0
    previous = None
    runs = Counter()
    version = None
    payload = hashlib.sha256()
    with path.open("rb") as source:
        if source.seek(0, 2) > ARCHIVE_LIMIT:
            raise ProfileError("archive exceeds discovery limit")
        source.seek(0)
        archive_hash = hashlib.file_digest(source, "sha256").hexdigest()
        source.seek(0)
        with ZipFile(source) as archive:
            info = archive_member(archive)
            with archive.open(info) as member:
                while raw := member.readline(LINE_LIMIT + 1):
                    total_rows += 1
                    total_bytes += len(raw)
                    if len(raw) > LINE_LIMIT or total_bytes > MEMBER_LIMIT:
                        raise ProfileError(f"discovery size limit at row {total_rows}")
                    payload.update(raw)
                    if raw.endswith(b"\r\n"):
                        endings["CRLF"] += 1
                        body = raw[:-2]
                    elif raw.endswith(b"\n"):
                        endings["LF"] += 1
                        body = raw[:-1]
                    else:
                        endings["unterminated"] += 1
                        body = raw
                    if b"\r" in body or b"\x00" in body:
                        raise ProfileError(f"embedded carriage return or NUL at row {total_rows}")
                    if not body.isascii():
                        non_ascii += 1
                        try:
                            body.decode("utf-8")
                        except UnicodeDecodeError:
                            invalid_utf8 += 1
                    quoted += body.count(b'"')
                    controls += bool(re.search(rb"[\x80-\x9f]", body))
                    try:
                        row = body.decode("cp1252", errors="strict").split(";")
                    except UnicodeDecodeError:
                        raise ProfileError(f"invalid Windows-1252 byte at row {total_rows}") from None
                    tag = row[0]
                    if tag not in fields or len(row) != len(fields[tag]):
                        raise ProfileError(f"unexpected record type or field count at row {total_rows}")
                    counts[tag] += 1
                    max_line[tag] = max(max_line[tag], len(raw))
                    if tag != previous:
                        runs[tag] += 1
                        previous = tag
                    if tag == "00":
                        if version is not None or total_rows != 1 or not valid_date(row[1]) or (
                            not row[2].isascii() or not row[2].isdigit() or len(row[2]) > 6
                        ):
                            raise ProfileError(f"invalid or misplaced version header at row {total_rows}")
                        version = row[1:]
                    for idx, (value, entry, width, cell) in enumerate(zip(row, fields[tag], widths[tag], stats[tag])):
                        cell.observe(tag, idx, entry["type"][0], width, value)
                    if COLUMNS[tag]:
                        keys = [key_number(row[i]) for i in COLUMNS[tag]]
                        if tag == "01":
                            keys.extend([key_number(row[4] + row[5]), key_number(row[4]), row[7], row[8]])
                        pending[tag].append(keys)
                        if len(pending[tag]) == 2048:
                            spool_rows(db, tag, pending[tag])
    if version is None or total_bytes != info.file_size:
        raise ProfileError("missing version header or inconsistent member length")
    for tag, rows in pending.items():
        spool_rows(db, tag, rows)
    out = ["# Sorting directory profile", "",
           f"- Archive SHA-256 `{archive_hash}`",
           f"- Sole member `{info.filename}` ({total_bytes} bytes, SHA-256 `{payload.hexdigest()}`)",
           f"- Header effective date `{version[0]}`, edition code `{version[1]}`",
           f"- {total_rows} records. CRLF {endings['CRLF']}, LF {endings['LF']}, unterminated {endings['unterminated']}.",
           f"- {non_ascii} rows contain non-ASCII bytes, {invalid_utf8} fail strict UTF-8, "
           f"rows with bytes in the 0x80–0x9F range: {controls}. All decode strictly as Windows-1252.",
           f"- Literal double quote bytes: {quoted}.", "",
           "| Type | Name | Rows | Fields including type | Maximum bytes including EOL | Contiguous runs |",
           "| --- | --- | ---: | ---: | ---: | ---: |"]
    for tag in fields:
        out.append(f"| {tag} | {RECORDS[int(tag)]} | {counts[tag]} | {len(fields[tag])} | {max_line[tag]} | {runs[tag]} |")
    out.extend(relational_report(db, fields))
    out += ["", "## Field dictionary and measured values", "",
            "Guide column order. V = VARCHAR, N = unsigned decimal representation of NUMBER, D = YYYYMMDD. "
            "The number following the letter is the documented width. Empty counts include only zero-length "
            "fields. Maximum width is measured in decoded characters. Form errors count malformed numbers "
            "and dates. Domain errors count values outside the enumerations and numeric ranges tested in the profiler.",
            "", "| Type | Field | Format | Required | Empty | Max | Over width | Form errors | Domain errors | Meaning |",
            "| --- | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | --- |"]
    for tag, entries in fields.items():
        for entry, cell in zip(entries, stats[tag]):
            out.append("| " + " | ".join([tag, entry["field"], entry["type"], entry["required"],
                                         *map(str, astuple(cell)), entry["meaning"]]) + " |")
    return "\n".join(out) + "\n"


def analyze(path):
    with tempfile.TemporaryDirectory(prefix="swiss-address-profile-") as temp:
        db = sqlite3.connect(Path(temp) / "keys.sqlite")
        try:
            db.execute("pragma cache_size = -8192")
            db.execute("pragma max_page_count = 262144")
            db.execute("pragma temp_store = file")
            return profile(path, db)
        finally:
            db.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    try:
        sys.stdout.write(analyze(args.archive))
    except (OSError, ProfileError, sqlite3.Error, BadZipFile, NotImplementedError, RuntimeError) as error:
        parser.exit(1, f"Profile failed: {error}\n")
