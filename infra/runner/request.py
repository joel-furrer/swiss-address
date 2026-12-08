"""Forward only the fixed workflow's event metadata to the guest worker."""
import json
import os
import socket
import sys

FIELDS = ("SWISS_HEAD", "SWISS_BASE", "SWISS_EVENT", "SWISS_REF", "SWISS_PR", "SWISS_TITLE")


def main():
    if sys.argv[1:] == ["--probe"]:
        request = {"probe": True}
    else:
        request = {key: os.environ[key] for key in FIELDS if key in os.environ}
    data = json.dumps(request, ensure_ascii=False).encode() + b"\n"
    if len(data) > 8192:
        raise ValueError("event exceeds worker input limit")
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(31 * 60)
        client.connect("/run/swiss-address-worker/socket")
        if request != {"probe": True}:
            print("Waiting for the isolated repository checks.", flush=True)
        client.sendall(data)
        client.shutdown(socket.SHUT_WR)
        with client.makefile("rb") as replies:
            response = replies.readline(32769)
        if len(response) > 32768 or not response.endswith(b"\n"):
            raise ValueError("missing or oversized worker response")
        result = json.loads(response)
        if type(result["code"]) is not int or not 0 <= result["code"] <= 255:
            raise ValueError("invalid worker result")
        print(result["log"], end="", flush=True)
        return result["code"]


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit("Guest worker unavailable (" + type(error).__name__ + ")")
