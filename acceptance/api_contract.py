"""Validate successful and unavailable HTTP responses against the checked-in OpenAPI schemas."""
import argparse
import json
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import urlopen

from jsonschema import Draft202012Validator


def verify(base, prefix, offline):
    spec = json.loads((Path(__file__).resolve().parents[1] / "docs/openapi.json").read_text())

    def get(path, expected=200, **query):
        route = "/api/v1/" + path
        try:
            response = urlopen(base.rstrip("/") + route + "?" + urlencode(query), timeout=35)
        except HTTPError as error:
            response = error
        with response:
            assert response.status == expected, (path, response.status)
            assert response.headers.get_content_type() == "application/json"
            data = json.load(response)
        schema = spec["paths"][route]["get"]["responses"][str(expected)]["content"]["application/json"]["schema"]
        # The contract uses document-local component references.
        Draft202012Validator({"components": spec["components"], **schema}).validate(data)
        return data

    get("live")
    get("selection", 400)
    if offline:
        get("ready", 503)
        get("validate", 503, postcode="1234", locality="Essaidorf", street="Weg d’Épreuve", house="7b")
        return
    assert get("ready")["published"]
    pin = {"version": get("edition")["id"]}
    get("edition", 404, version="0" * 64)
    locality = get("localities", **pin, prefix=prefix)["suggestions"][0]
    get("autocomplete", **pin, prefix=locality["postcode"], kind="locality")
    parents = {**pin, "locality_id": locality["id"]}
    street = get("streets", **parents)["suggestions"][0]
    parents["street_id"] = street["id"]
    house = get("houses", **parents)["suggestions"][0]
    result = get("selection", **parents, house_id=house["id"])
    assert result["outcome"] == "unique"
    canonical = result["addresses"][0]
    exact = {name: canonical[name] for name in ("postcode", "locality", "street", "house")}
    get("search", **parents)
    get("search", **pin, **exact)
    assert get("validate", **pin, **exact)["outcome"] in {"unique", "multiple"}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", help="service origin without /api/v1")
    parser.add_argument("--prefix", default="8406", help="prefix with an eligible locality in this dataset")
    parser.add_argument("--disconnected", action="store_true", help="expect an unavailable database")
    args = parser.parse_args()
    verify(args.base, args.prefix, args.disconnected)
    print("OpenAPI response checks passed")
