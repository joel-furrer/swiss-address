#!/usr/bin/env python3
"""Compare published Db2 data with a private stage and optionally the exact source ZIP."""
import argparse
import csv
import hashlib
import io
import tempfile
import time
import zipfile
import os
import re
import subprocess
from pathlib import Path

TAGS = tuple(f"{n:02}" for n in range(9))


def columns(dictionary):
    result = {tag: ["ATTEMPT_ID", "RECORD_NO"] for tag in TAGS}
    with dictionary.open(encoding="utf-8") as handle:
        for spec in csv.DictReader(handle, delimiter="\t"):
            tag, name = spec["tag"], spec["field"].replace("-", "_")
            if tag not in result or not re.fullmatch(r"[A-Z][A-Z0-9_]*", name):
                raise ValueError("invalid repository dictionary")
            if name != "REC_ART":
                result[tag].append(name)
    return result


def manifest_fields(stage):
    with (stage / "manifest").open(encoding="ascii") as file:
        fields = {}
        for line in file:
            key, separator, value = line.rstrip("\n").partition("=")
            if not separator or key in fields:
                raise ValueError("invalid staging manifest")
            fields[key] = value
    return fields


def sql(sql_text):
    return subprocess.check_output(["db2", "-x", sql_text], text=True, timeout=600).strip()


def bound_attempt(run, database, manifest):
    with (run / "attempt").open("rb") as f:
        receipt = f.read(129)
    match = re.fullmatch(rb"([A-Z][A-Z0-9_]{0,7}) ([1-9][0-9]{0,18})\n", receipt)
    if not match or match[1].decode("ascii") != database:
        raise ValueError("invalid or foreign import receipt")
    if manifest_fields(run / "stage") != manifest:
        raise ValueError("fresh stage differs from the original import manifest")
    return match[2].decode("ascii")


def check_selection(attempt, generation, digest):
    # Bind the result to an actual 008 publication, including its audit and
    # initial selection event. Recheck after the last table, even for A-B-A.
    result = sql("SELECT a.attempt_id,p.generation FROM chaddr.attempt a "
                 "JOIN chaddr.publication p ON p.edition_id=a.attempt_id "
                 "JOIN chaddr.completed_import c ON c.attempt_id=a.attempt_id "
                 f"WHERE p.slot=1 AND a.published_digest='{digest}' AND a.retired_at IS NULL")
    if result.split() != [attempt, str(generation)]:
        raise ValueError("selected publication does not match receipt and expected generation")


def fingerprint(digest, tag, position, fields):
    # Include the implicit REC_ART, global source position and every boundary.
    digest.update(tag.encode("ascii"))
    digest.update(position.to_bytes(8, "big"))
    digest.update(len(fields).to_bytes(2, "big"))
    for value in fields:
        if value is None:
            digest.update(b"\xff" * 4)
        else:
            digest.update(len(value).to_bytes(4, "big"))
            digest.update(value)


def source_fields(path, manifest, names):
    with path.open("rb") as f:
        data = f.read(64 * 1024 * 1024 + 1)
    if (len(data) > 64 * 1024 * 1024 or str(len(data)) != manifest["archive_bytes"]
            or hashlib.sha256(data).hexdigest() != manifest["archive_sha256"]):
        raise ValueError("archive differs from the verified receipt")
    hashes = {tag: hashlib.sha256() for tag in TAGS}
    counts = dict.fromkeys(TAGS, 0)
    member = hashlib.sha256()
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        if archive.namelist() != [manifest["member_name"]]:
            raise ValueError("unexpected member identity")
        info = archive.infolist()[0]
        if info.file_size > 512 * 1024 * 1024 or info.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
            raise ValueError("unsupported archive")
        with archive.open(info) as src:
            position = 0
            while raw := src.readline(4097):
                position += 1
                if len(raw) > 4096 or not raw.endswith(b"\r\n"):
                    raise ValueError("invalid source framing")
                member.update(raw)
                tag, *fields = raw[:-2].decode("cp1252", "strict").split(";")
                if tag not in hashes or len(fields) != len(names[tag]) - 2:
                    raise ValueError("invalid source shape")
                if position == 1 and (tag != "00" or fields != [manifest["effective_date"], manifest["edition_code"]]):
                    raise ValueError("unexpected source header")
                counts[tag] += 1
                fingerprint(hashes[tag], tag, position, [v.encode("utf-8") if v else None for v in fields])
            if str(src.tell()) != manifest["member_bytes"] or str(position) != manifest["records"]:
                raise ValueError("source size or record count differs from manifest")
    if counts["00"] != 1 or any(str(counts[tag]) != manifest[tag] for tag in TAGS):
        raise ValueError("source families differ from manifest")
    if member.hexdigest() != manifest["member_sha256"]:
        raise ValueError("member differs from the verified receipt")
    return {tag: h.digest() for tag, h in hashes.items()}


def storage_fields(line, count):
    values = line.split()
    if len(values) != count + 1 or not re.fullmatch(rb"[1-9][0-9]*", values[0]):
        raise ValueError("unexpected storage result shape")
    fields = []
    for token in values[1:]:
        if token == b"-":
            fields.append(None)
        elif re.fullmatch(rb"x(?:[0-9A-Fa-f]{2})*", token):
            fields.append(bytes.fromhex(token[1:].decode("ascii")))
        else:
            raise ValueError("invalid storage field encoding")
    return int(values[0]), fields


def verify_stored(tag, names, attempt, expected):
    # No locale, quoting, whitespace or NULL ambiguity in the CLP transport.
    measures = [f"""CASE WHEN "{name}" IS NULL THEN '-' ELSE 'x'||HEX("{name}") END""" for name in names]
    query = (f"SELECT TRIM(CHAR(record_no)),{','.join(measures)} FROM CHADDR.R{tag} "
             f"WHERE attempt_id={attempt} ORDER BY record_no")
    digest = hashlib.sha256()
    previous = 0
    with tempfile.TemporaryFile() as data:
        result = subprocess.run(["db2", "-x", query], stdout=data, stderr=subprocess.DEVNULL, timeout=1800)
        if result.returncode not in (0, 1) or (result.returncode == 1 and data.tell()):
            raise RuntimeError(f"R{tag} storage comparison failed")
        size = data.tell()
        data.seek(0)
        for line in data:
            number, fields = storage_fields(line, len(names))
            if number <= previous:
                raise ValueError(f"R{tag} position order is invalid")
            fingerprint(digest, tag, number, fields)
            previous = number
    if digest.digest() != expected:
        raise ValueError(f"R{tag} field or position mismatch")
    return size


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("database", help="Explicitly selected project database")
    parser.add_argument("stage", type=Path)
    parser.add_argument("--dictionary", type=Path, required=True)
    parser.add_argument("--archive", type=Path, help="Original ZIP. Required for independent field-level qualification.")
    parser.add_argument("--import-run", type=Path, help="Original private run directory for an 008 publication")
    parser.add_argument("--expect-generation", type=int, help="Inspected active 008 selection generation")
    args = parser.parse_args()
    if args.import_run is not None or args.expect_generation is not None:
        if not (args.archive and args.import_run and args.expect_generation and args.expect_generation > 0):
            parser.error("supply --archive, --import-run and a positive --expect-generation together")
        if any(os.environ.get(key) for key in ("DB2OPTIONS", "DB2DBDFT")):
            parser.error("unset DB2OPTIONS and DB2DBDFT for publication verification")
    selected = os.environ.get("SWISS_ADDRESS_ADMIN_DATABASE")
    allowed = ("CHADDR", "CHADDRT") if selected is None else (selected,)
    if args.database not in allowed or not re.fullmatch(r"[A-Z][A-Z0-9_]{0,7}", args.database):
        parser.error("select the project database with SWISS_ADDRESS_ADMIN_DATABASE")
    manifest = manifest_fields(args.stage)
    digest = manifest["archive_sha256"]
    if not re.fullmatch("[0-9a-f]{64}", digest):
        raise ValueError("invalid stage digest")
    expected_id = bound_attempt(args.import_run, args.database, manifest) if args.import_run else None
    table_columns = columns(args.dictionary)
    start = time.monotonic()
    exact = source_fields(args.archive, manifest, table_columns) if args.archive else None
    parsed = time.monotonic()
    spool = 0
    comparison = 0.0
    sql(f"connect to {args.database}")
    try:
        if sql("values rtrim(current server) || ':' || rtrim(session_user)") != f"{args.database}:CHADDRW":
            raise ValueError("unexpected database or authorization")
        attempt = sql(f"select attempt_id from chaddr.attempt where published_digest='{digest}'")
        if not re.fullmatch("[1-9][0-9]*", attempt):
            raise ValueError("verified archive lacks a unique published attempt")
        if expected_id is not None:
            check_selection(expected_id, args.expect_generation, digest)
            if attempt != expected_id:
                raise ValueError("published attempt differs from import receipt")
        receipt = sql("SELECT s.SOURCE_KIND,HEX(s.SOURCE_NAME),s.ARCHIVE_BYTES,s.MEMBER_BYTES,"
                      "a.MEMBER_SHA256,a.EFFECTIVE_DATE,a.EDITION_CODE,a.EXPECTED_ROWS,HEX(a.MEMBER_NAME) "
                      "FROM CHADDR.INPUT_SOURCE s JOIN CHADDR.ATTEMPT a ON a.ATTEMPT_ID=s.ATTEMPT_ID "
                      f"WHERE a.ATTEMPT_ID={attempt}")
        expected_receipt = ["LOCAL_FILE", manifest["archive_name"].encode("ascii").hex().upper(),
                            manifest["archive_bytes"], manifest["member_bytes"], manifest["member_sha256"],
                            manifest["effective_date"], manifest["edition_code"], manifest["records"], manifest["member_name"].encode("ascii").hex().upper()]
        if receipt.split() != expected_receipt:
            raise ValueError("database provenance differs from the verified archive receipt")
        all_fields = 0
        for tag, names in table_columns.items():
            fields = names[2:]
            totals = [0] * (2 * len(fields) + 1)
            with (args.stage / f"{tag}.del").open(encoding="utf-8", newline="") as file:
                for record in csv.reader(file, strict=True):
                    if len(record) != len(fields) + 1:
                        raise ValueError(f"invalid staged field count for R{tag}")
                    totals[0] += 1
                    for i, field in enumerate(record[1:]):
                        totals[1 + 2 * i] += len(field.encode("utf-8"))
                        totals[2 + 2 * i] += not field
            measures = ["COUNT_BIG(*)"]
            for name in fields:
                measures.extend([f'COALESCE(SUM(BIGINT(COALESCE(OCTET_LENGTH("{name}"),0))),0)',
                                 f'COALESCE(SUM(CASE WHEN "{name}" IS NULL THEN BIGINT(1) ELSE BIGINT(0) END),0)'])
            actual = sql(f"SELECT {','.join(measures)} FROM CHADDR.R{tag} WHERE ATTEMPT_ID={attempt}")
            if [int(n.removesuffix(".")) for n in actual.split()] != totals or totals[0] != int(manifest[tag]):
                raise ValueError(f"stored lengths, NULLs or counts differ for R{tag}")
            if exact is not None:
                before = time.monotonic()
                if totals[0]:
                    spool = max(spool, verify_stored(tag, fields, attempt, exact[tag]))
                elif exact[tag] != hashlib.sha256().digest():
                    raise ValueError(f"R{tag} unexpectedly empty")
                comparison += time.monotonic() - before
            all_fields += len(fields) + 1  # REC_ART is implicit in the table/row count.
            print(f"R{tag}: verified {totals[0]} rows", flush=True)
        if expected_id is not None:
            check_selection(expected_id, args.expect_generation, digest)
            print(f"Verified selection generation={args.expect_generation} attempt={attempt} archive_sha256={digest}")
        print(f"{args.database} attempt {attempt}: aggregate checks for {all_fields} fields")
        if exact is not None:
            print(f"Independent field comparison passed. Source {parsed-start:.3f}s, "
                  f"storage {comparison:.3f}s, largest private spool {spool} bytes")
    finally:
        sql("terminate")


if __name__ == "__main__":
    main()
