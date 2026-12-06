"""Check edition-specific addressing rules on the deployed Rocky directory as chaddrr."""
import json
import os
import subprocess
from urllib.parse import urlencode
from urllib.request import urlopen


def sql(statement):
    return subprocess.check_output(["db2", "-x", statement], text=True, timeout=60).strip()


def validate_case(name, expression, join, condition, expected):
    # Hex separates fields without assuming that an address contains no punctuation.
    sample = sql(f"""
        SELECT b.HAUSKEY, l.POSTLEITZAHL, HEX(l.ORTBEZ27), HEX({expression}),
               COALESCE(HEX(b.HNR),'') || ':' || COALESCE(HEX(b.HNRA),'')
        FROM CHADDR.V01 l JOIN CHADDR.V04 s ON s.K_ONRP=l.K_ONRP
        JOIN CHADDR.V06 b ON b.K_STRID=s.K_STRID {join}
        WHERE {condition} FETCH FIRST 1 ROW ONLY""").split()
    if len(sample) != 5:
        raise RuntimeError(f"No source example for {name}")
    ident, postcode, locality, street, house_parts = sample
    query = urlencode(dict(postcode=postcode, locality=bytes.fromhex(locality).decode(),
                           street=bytes.fromhex(street).decode(),
                           house=bytes.fromhex(house_parts.replace(":", "")).decode()))
    with urlopen("http://127.0.0.1:8786/api/v1/validate?" + query, timeout=25) as response:
        result = json.load(response)
    if result["truncated"] or any(a["id"] == ident for a in result["addresses"]) != expected:
        raise AssertionError(f"Unexpected validation outcome for {name}")
    print(f"Passed {name}")


def main():
    if os.getuid() == 0 or os.getenv("DB2INSTANCE") != "db2inst1":
        raise RuntimeError("Run under the project reader with its deployed environment")
    sql("CONNECT TO CHADDR")
    try:
        if sql("VALUES RTRIM(CURRENT SERVER) || ':' || RTRIM(SESSION_USER)") != "CHADDR:CHADDRR":
            raise RuntimeError("Unexpected database or role")
        alias_join = "JOIN CHADDR.V05 a ON a.K_STRID=s.K_STRID"
        distinct = "UPPER(a.STRBEZAL) NOT IN (UPPER(s.STRBEZL),UPPER(s.STRBEZK),UPPER(s.STRBEZ2L),UPPER(s.STRBEZ2K))"
        validate_case("French street alias in Biel", "a.STRBEZAL", alias_join,
                      f"l.K_BFSNR=371 AND INTEGER(a.STRBEZ_SPC)=2 AND INTEGER(a.STRTYP) IN (2,3) AND {distinct}", True)
        validate_case("alternative street outside Biel", "a.STRBEZAL", alias_join,
                      f"l.K_BFSNR<>371 AND {distinct}", False)
        validate_case("building without a house designation", "s.STRBEZL", "",
                      "b.HNR IS NULL AND b.HNRA IS NULL", True)
        validate_case("suffix-only house designation", "s.STRBEZL", "",
                      "b.HNR IS NULL AND b.HNRA IS NOT NULL", True)
    finally:
        sql("TERMINATE")


if __name__ == "__main__":
    main()
