"""Resolve a live demonstration on the selected API and optionally emit a fixed read-only SQL join."""
import argparse
import json
import re
from urllib.parse import urlencode
from urllib.request import urlopen


def resolve(url):
    base = url.rstrip("/") + "/api/v1/"

    def get(route, **values):
        with urlopen(base + route + "?" + urlencode(values), timeout=25) as response:
            return json.load(response)

    edition = get("edition")
    version = edition["id"]
    if not re.fullmatch(r"[0-9a-f]{64}", version):
        raise ValueError("Invalid edition digest")

    def lookup(route, **values):
        response = get(route, version=version, **values)
        if response["edition"] != edition:
            raise ValueError("Edition changed")
        return response

    for place in lookup("localities", prefix="8001")["suggestions"][:3]:
        locality_id = place["id"]
        for street in lookup("streets", locality_id=locality_id, prefix="")["suggestions"][:5]:
            parents = {"locality_id": locality_id, "street_id": street["id"]}
            for house in lookup("houses", **parents, prefix="")["suggestions"]:
                if not house["house"]:
                    continue
                selected = lookup("selection", **parents, house_id=house["id"])
                if selected["outcome"] != "unique":
                    continue
                address, = selected["addresses"]
                if int(address["id"]) != int(house["id"]):
                    raise ValueError("Unexpected building identity")
                exact = {key: address[key] for key in ("postcode", "locality", "street", "house")}
                if lookup("validate", **exact)["outcome"] != "unique":
                    continue
                absent = "9999ZZ"
                if lookup("houses", **parents, prefix=absent)["suggestions"]:
                    continue
                if lookup("validate", **{**exact, "house": absent})["outcome"] == "none":
                    return edition, address, (locality_id, street["id"], house["id"]), absent
    raise RuntimeError("No suitable real demonstration pair in the bounded sample")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8786)
    parser.add_argument("--base-url", help="HTTP base URL of the demonstration server")
    output = parser.add_mutually_exclusive_group()
    output.add_argument("--sql", action="store_true")
    output.add_argument("--check", action="store_true", help="Avoid printing addresses and SQL")
    args = parser.parse_args()
    edition, address, keys, absent = resolve(args.base_url or f"http://127.0.0.1:{args.port}")
    # Only fixed SQL or source identifiers of verified decimal/hex form may reach the CLP.
    if not all(re.fullmatch(r"[0-9]{1,13}", key) for key in keys):
        raise ValueError("Invalid source identifier")
    if args.sql:
        locality_id, street_id, house_id = keys
        print(f"""SELECT e.EFFECTIVE_DATE,l.ONRP,s.STRID,b.HAUSKEY,b.RECORD_NO AS QUELLZEILE,l.POSTLEITZAHL,
       l.ORTBEZ27,s.STRBEZL,COALESCE(b.HNR,'') || COALESCE(b.HNRA,'') AS HAUS
FROM CHADDR.EDITIONS e
JOIN CHADDR.H01 l ON l.ATTEMPT_ID=e.ATTEMPT_ID
JOIN CHADDR.H04 s ON s.ATTEMPT_ID=l.ATTEMPT_ID AND s.K_ONRP=l.K_ONRP
JOIN CHADDR.H06 b ON b.ATTEMPT_ID=s.ATTEMPT_ID AND b.K_STRID=s.K_STRID
WHERE e.ARCHIVE_SHA256='{edition["id"]}'
  AND l.K_ONRP={locality_id} AND s.K_STRID={street_id} AND b.K_HAUSKEY={house_id};""")
    elif args.check:
        print("Edition, bestehender Eingang und fehlende Hausbezeichnung geprüft.")
    else:
        print(f"Edition {edition['effective_date']}, SHA-256 {edition['id']}")
        print(f"1. PLZ und Ort: {address['postcode']} {address['locality']} (ONRP {keys[0]})")
        print(f"2. Strasse: {address['street']} (STRID {keys[1]})")
        print(f"3. Haus: {address['house']} (HAUSKEY {keys[2]})")
        print(f"4. Geprüfte fehlende Hausbezeichnung an derselben Strasse: {absent}")


if __name__ == "__main__":
    main()
