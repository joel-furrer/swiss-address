"""Validate an operator-supplied address against the current SwissAddress edition."""
import argparse
import json
import sys
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import urlopen


def validate(base, postcode, locality, street, house):
    params = urlencode(dict(postcode=postcode, locality=locality, street=street, house=house))
    with urlopen(base.rstrip("/") + "/validate?" + params, timeout=35) as response:
        return json.load(response)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("postcode", "locality", "street", "house"):
        parser.add_argument(name)
    parser.add_argument("--url", default="http://127.0.0.1:8786/api/v1")
    args = parser.parse_args()
    try:
        result = validate(args.url, args.postcode, args.locality, args.street, args.house)
        if result["outcome"] == "multiple":
            print("Choose a building ID from the candidates.", file=sys.stderr)
        print(json.dumps(result, ensure_ascii=False))
    except (HTTPError, URLError, TimeoutError, ValueError) as error:
        sys.exit(f"Validation unavailable: {error}")
