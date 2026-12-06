#!/usr/bin/env python3
"""Read-only comparison of all stored field byte totals and NULL counts with a verified stage."""
import argparse
import csv
import importlib.util
import re
import subprocess
from pathlib import Path

spec = importlib.util.spec_from_file_location("ingestion", Path(__file__).with_name("import.py"))
ingestion = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ingestion)


def sql(sql_text):
    return subprocess.check_output(["db2", "-x", sql_text], text=True, timeout=600).strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("database", choices=("CHADDRT", "CHADDR"))
    parser.add_argument("stage", type=Path)
    parser.add_argument("--dictionary", type=Path, required=True)
    args = parser.parse_args()
    manifest = ingestion.manifest_fields(args.stage)
    digest = manifest["archive_sha256"]
    if not re.fullmatch("[0-9a-f]{64}", digest):
        raise ValueError("invalid stage digest")
    table_columns = ingestion.columns(args.dictionary)
    sql(f"connect to {args.database}")
    try:
        if sql("values rtrim(current server) || ':' || rtrim(session_user)") != f"{args.database}:CHADDRW":
            raise ValueError("unexpected database or authorization")
        attempt = sql(f"select attempt_id from chaddr.attempt where published_digest='{digest}'")
        if not re.fullmatch("[1-9][0-9]*", attempt):
            raise ValueError("verified archive lacks a unique published attempt")
        receipt = sql("SELECT s.SOURCE_KIND,HEX(s.SOURCE_NAME),s.ARCHIVE_BYTES,s.MEMBER_BYTES,"
                      "a.MEMBER_SHA256,a.EFFECTIVE_DATE,a.EDITION_CODE,a.EXPECTED_ROWS "
                      "FROM CHADDR.INPUT_SOURCE s JOIN CHADDR.ATTEMPT a ON a.ATTEMPT_ID=s.ATTEMPT_ID "
                      f"WHERE a.ATTEMPT_ID={attempt}")
        expected_receipt = ["LOCAL_FILE", manifest["archive_name"].encode("ascii").hex().upper(),
                            manifest["archive_bytes"], manifest["member_bytes"], manifest["member_sha256"],
                            manifest["effective_date"], manifest["edition_code"], manifest["records"]]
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
            all_fields += len(fields) + 1  # REC_ART is implicit in the table/row count.
            print(f"R{tag}: verified {totals[0]} rows", flush=True)
        print(f"{args.database} attempt {attempt}: verified {all_fields} source fields")
    finally:
        sql("terminate")


if __name__ == "__main__":
    main()
