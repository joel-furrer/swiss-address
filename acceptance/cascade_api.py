"""Check and measure the guided API against a published Db2 directory over HTTP."""
import argparse
import concurrent.futures
import json
import math
import statistics
import time
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import urlopen

ORIGINAL = "4c791e3df6c08c755da6a7079a0cc310a5af243934fb01a4c28483095a379e39"
HISTORY = "a7680167e510b4f430dafb690b941fc2494ad2312276d1ba86dda32068e2a0f4"


def verify(base, history, timings, blank_case):
    def get(route, params=None, status=200):
        url = base + "/api/v1/" + route + "?" + urlencode(params or {})
        try:
            response = urlopen(url, timeout=25)
        except HTTPError as error:
            response = error
        with response:
            assert response.status == status, (route, response.status, status)
            return json.load(response)

    version = {"version": ORIGINAL}

    def choices(route, params):
        body = get(route, params)
        hits = body["suggestions"]
        assert body["edition"]["id"] == params["version"]
        assert isinstance(body["truncated"], bool) and len(hits) <= 12
        assert not body["truncated"] or len(hits) == 12
        assert len({row["id"] for row in hits}) == len(hits)
        return body

    assert get("ready")["published"] and get("edition")["id"] == ORIGINAL
    for prefix in ["80", "840", "8406"]:
        places = choices("localities", {**version, "prefix": prefix})
        assert places["suggestions"] and all(s["postcode"].startswith(prefix) for s in places["suggestions"])
        assert places["auto_select"] == (prefix == "8406")
    assert not choices("localities", {**version, "prefix": "8401"})["suggestions"]
    place = places["suggestions"][0]
    assert place["locality"] == "Winterthur"
    same_code = choices("localities", {**version, "prefix": "8135"})
    assert len(same_code["suggestions"]) > 1 and not same_code["auto_select"]
    assert len({s["supplement"] for s in same_code["suggestions"]}) > 1
    places = choices("localities", {**version, "prefix": "wINTERTHUR"})
    # Direct Db2 cross-check of all canonical postal combinations in the supplied edition.
    expected = {"8400", "8404", "8405", "8406", "8408", "8409"}
    assert {s["postcode"] for s in places["suggestions"] if s["locality"] == "Winterthur"} == expected
    assert not places["auto_select"]
    near = choices("localities", {**version, "prefix": "Wintertur"})
    assert not near["auto_select"] and {s["postcode"] for s in near["suggestions"]} == expected
    assert choices("localities", {**version, "prefix": "gEnÈvE"})["suggestions"]
    assert not choices("localities", {**version, "prefix": "%_!"})["suggestions"]

    parent = {**version, "locality_id": place["id"]}
    street = choices("streets", parent)["suggestions"][0]
    scoped = {**parent, "street_id": street["id"]}
    streets = choices("streets", {**parent, "prefix": street["street"].lower()})
    assert street["id"] in {s["id"] for s in streets["suggestions"]}
    houses = choices("houses", scoped)
    assert houses["suggestions"] and get("houses", scoped) == houses
    numbers = [int(s["house"]) for s in houses["suggestions"] if s["house"].isascii() and s["house"].isdigit()]
    assert len(numbers) > 1 and numbers == sorted(numbers)
    suffixes = choices("houses", {**scoped, "prefix": "12"})["suggestions"]
    labels = [s["house"].lower() for s in suffixes]
    assert "12a" in labels and "12b" in labels and "12" not in labels
    assert labels.index("12a") < labels.index("12b")
    chosen = next(s for s in suffixes if s["house"].lower() == "12a")
    assert chosen in choices("houses", {**scoped, "prefix": "12A"})["suggestions"]
    assert not choices("houses", {**scoped, "prefix": "99999x"})["suggestions"]
    assert not choices("houses", {**scoped, "unnumbered": "true"})["suggestions"]
    if blank_case:
        locality, street_id, building = blank_case
        blank_scope = {**version, "locality_id": locality, "street_id": street_id}
        blanks = choices("houses", {**blank_scope, "unnumbered": "true"})["suggestions"]
        assert blanks and all(row["house"] == "" for row in blanks)
        assert any(row["id"] == building for row in blanks)
        resolved = get("selection", {**blank_scope, "house_id": building})
        assert resolved["outcome"] == "unique" and resolved["addresses"][0]["house"] == ""
    assert not choices("streets", {**parent, "prefix": "%_!"})["suggestions"]
    ids = {**scoped, "house_id": chosen["id"]}
    validated = get("selection", ids)
    assert validated["outcome"] == "unique" and not validated["truncated"]
    assert validated["edition"]["id"] == ORIGINAL and validated["addresses"][0]["id"] == chosen["id"]
    assert validated["addresses"][0]["house"].lower() == "12a"
    assert get("search", scoped)["addresses"]
    assert not choices("houses", {**scoped, "locality_id": "0"})["suggestions"]
    for key in ["house_id", "street_id", "locality_id"]:
        wrong = get("selection", {**ids, key: "0"})
        assert wrong["outcome"] == "none" and not wrong["addresses"]
    for route, params, status in [
        ("localities", {}, 400), ("localities", {"prefix": "12345"}, 400),
        ("streets", {"locality_id": place["id"]}, 400), ("streets", version, 400),
        ("houses", parent, 400), ("houses", {**scoped, "unnumbered": "true", "prefix": "12"}, 400), ("selection", scoped, 400),
        ("houses", {**scoped, "street_id": "1 OR 1=1"}, 400),
        ("houses", {**scoped, "locality_id": "９"}, 400),
        ("selection", {**ids, "house_id": "9" * 14}, 400),
        ("selection", {**ids, "version": "0" * 64}, 404),
        ("search", {**scoped, "street": "conflict"}, 400),
    ]:
        assert "error" in get(route, params, status)
    # This building is 22nd by source key on a 44-building street. A per-street
    # limit applied before the house predicate would make its exact lookup fail.
    later = choices("houses", {**scoped, "prefix": "43"})["suggestions"][0]
    label = {"postcode": place["postcode"], "locality": place["locality"], "street": street["street"], **version}
    unfiltered = get("search", label)
    assert unfiltered["truncated"] and all(a["id"] != later["id"] for a in unfiltered["addresses"])
    for route in ["search", "validate"]:
        matched = get(route, {**label, "house": later["house"]})
        assert matched["outcome"] == "unique" and matched["addresses"][0]["id"] == later["id"]
    if history:
        assert get("ready")["database"] == "CHADDRT"
        old = {"version": HISTORY}
        alias = choices("localities", {**old, "prefix": "viLLagE-Éc"})["suggestions"]
        assert [s["id"] for s in alias] == ["11"] and alias[0]["matched_name"] == "Village-école"
        assert not choices("localities", {**old, "prefix": "Essaidorf"})["auto_select"]
        assert not choices("localities", {**old, "prefix": "Village-école"})["auto_select"]
        old_parent = {**old, "locality_id": "11"}
        alt = choices("streets", {**old_parent, "prefix": "ancieN"})["suggestions"]
        assert len(alt) == 1 and alt[0]["id"] == "31" and alt[0]["matched_name"] == "Ancien Weg"
        old_scope = {**old_parent, "street_id": "31"}
        assert choices("houses", old_scope)["suggestions"] == [{"house": "7b", "id": key} for key in ["51", "52"]]
        for key in ["51", "52"]:
            row = get("selection", {**old_scope, "house_id": key})
            assert row["outcome"] == "unique" and row["addresses"][0]["id"] == key
        assert get("selection", {**ids, **old})["outcome"] == "none"
    print("Passed locality, street, house, scoped browse and final validation against the published directory.")
    if timings:
        scenarios = [
            ("postcode prefix", "localities", {**version, "prefix": "840"}),
            ("locality name", "localities", {**version, "prefix": "Winterthur"}),
            ("locality one edit", "localities", {**version, "prefix": "Wintertur"}),
            ("street browse", "streets", parent),
            ("street prefix", "streets", {**parent, "prefix": street["street"][:2]}),
            ("house prefix", "houses", {**scoped, "prefix": "12"}),
            ("scoped browse", "search", scoped),
            ("selected validation", "selection", ids),
        ]
        for label, route, params in scenarios:
            baseline = get(route, params)

            def measure(_):
                t = time.perf_counter()
                assert get(route, params) == baseline
                return 1000 * (time.perf_counter() - t)

            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as workers:
                samples = sorted(workers.map(measure, range(32)))
            print(f"{label}: n=32 c=4 median={statistics.median(samples):.1f} ms p95={samples[math.ceil(.95*len(samples))-1]:.1f} ms")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("base")
    cli.add_argument("--history", action="store_true", help="also verify synthetic editions in CHADDRT")
    cli.add_argument("--timings", action="store_true")
    cli.add_argument("--blank-case", nargs=3, metavar=("ONRP", "STRID", "HAUSKEY"),
                     help="exercise an actual unnumbered building selected independently from Db2")
    args = cli.parse_args()
    verify(args.base.rstrip("/"), args.history, args.timings, args.blank_case)
