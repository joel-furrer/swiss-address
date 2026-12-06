"""Read-only acceptance of the published real edition over the deployed HTTP interface."""
import argparse
import concurrent.futures
import json
import math
import statistics
import time
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import urlopen


def verify(base, postcode, expected_digest, history):
    def get(endpoint, query=None, status=200):
        url = base + "/api/v1/" + endpoint + "?" + urlencode(query or {})
        try:
            response = urlopen(url, timeout=25)
        except HTTPError as error:
            response = error
        with response:
            assert response.status == status, (endpoint, response.status, status)
            return json.load(response)

    assert get("ready")["published"] is True
    edition = get("edition")
    assert edition["id"] == expected_digest and int(edition["records"]) > 0
    version = {"version": expected_digest}
    rows = get("search", {"postcode": postcode, **version})
    assert rows["outcome"] in {"unique", "multiple"} and 0 < len(rows["addresses"]) <= 20
    assert rows["edition"] == edition
    # The public fixture and original archive can both exercise this path without logging addresses.
    sample = rows["addresses"][0]
    exact = {k: sample[k] for k in ("postcode", "locality", "street", "house")}
    narrowed = get("search", {"locality": sample["locality"], "street": sample["street"], **version})
    assert narrowed["outcome"] in {"unique", "multiple"} and narrowed["edition"] == edition
    assert not get("search", {"postcode": postcode, "street": "🧭" * 100})["addresses"]
    found = get("validate", {**exact, **version})
    assert found["outcome"] in {"unique", "multiple"}
    assert any(a["id"] == sample["id"] for a in found["addresses"])
    assert get("validate", {**exact, "house": "unmatched-000"})["outcome"] == "none"
    assert get("autocomplete", {"kind": "locality", "prefix": postcode})["suggestions"]
    suggestions = get("autocomplete", {"kind": "street", "postcode": postcode,
                                        "prefix": sample["street"], **version})["suggestions"]
    assert any(s["street"] == sample["street"] for s in suggestions)
    assert not get("autocomplete", {"kind": "locality", "prefix": "%_"})["suggestions"]
    for endpoint, params, status in [
        ("search", {}, 400), ("validate", {"postcode": postcode}, 400),
        ("edition", {"version": "0"*64}, 404), ("search", {"postcode": "00a1"}, 400),
        ("autocomplete", {"kind": "street", "prefix": "r"}, 400),
    ]:
        assert "error" in get(endpoint, params, status)

    if history:
        # db/test-live.py publishes these invented identifiers in its nine- and ten-row editions.
        for digest, outcome, ids in [(history[0], "unique", ["51"]), (history[1], "multiple", ["51", "52"])]:
            for place in ["Essaidorf", "Village-école"]:
                result = get("validate", {"postcode": "1234", "locality": place, "street": "Weg d’Épreuve",
                                          "house": "7b", "version": digest})
                assert result["edition"]["id"] == digest and result["outcome"] == outcome
                assert [a["id"] for a in result["addresses"]] == ids

    def measure(_):
        begin = time.perf_counter()
        assert get("validate", {**exact, **version}) == found
        return 1000 * (time.perf_counter() - begin)

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as workers:
        samples = sorted(workers.map(measure, range(32)))
    print(f"HTTP passed on {edition['id']}. Exact validation, n=32, concurrency=4, "
          f"median={statistics.median(samples):.1f} ms, p95={samples[math.ceil(.95*len(samples))-1]:.1f} ms.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base")
    parser.add_argument("postcode")
    parser.add_argument("archive_sha256")
    parser.add_argument("--history", nargs=2, metavar=("UNIQUE_DIGEST", "AMBIGUOUS_DIGEST"))
    args = parser.parse_args()
    verify(args.base.rstrip("/"), args.postcode, args.archive_sha256, args.history)
