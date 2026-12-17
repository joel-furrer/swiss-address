"""Exercise reader admission and fresh TCP attempts without running a database."""
import concurrent.futures
from http.client import HTTPConnection
import json
from pathlib import Path
import re
import selectors
import socket
import subprocess
import sys
import tempfile
import time


def endpoint(port):
    listener = socket.socket()
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.settimeout(5)
    listener.bind(("127.0.0.1", port))
    return listener


def request(port, route, status):
    connection = HTTPConnection("127.0.0.1", port, timeout=8)
    try:
        connection.request("GET", "/api/v1/" + route)
        response = connection.getresponse()
        assert response.status == status, (route, response.status)
        return json.loads(response.read())
    finally:
        connection.close()


def exercise(binary, driver, directory, stalled_shutdown=False):
    with endpoint(0) as initial:
        port = initial.getsockname()[1]
        ini = directory / "odbc.ini"
        ini.write_text(f"[Transport]\nDriver={driver}\nServername=127.0.0.1\nPort={port}\n"
                       "Database=fixture\nSSLmode=disable\n")
        config = directory / "config.toml"
        login, request_limit = (60, 1) if stalled_shutdown else (2, 12)
        config.write_text('listen="127.0.0.1:0"\ndsn="Transport"\nworkers=1\n'
                          f'login_seconds={login}\nquery_seconds=2\nrequest_seconds={request_limit}\n')
        proc = subprocess.Popen([binary, "serve", "--config", config], text=True,
                                env={"HOME": str(directory), "ODBCSYSINI": str(directory),
                                     "ODBCINI": str(ini)}, stderr=subprocess.PIPE)
        try:
            with selectors.DefaultSelector() as selector:
                selector.register(proc.stderr, selectors.EVENT_READ)
                assert selector.select(10), "API startup timed out"
                match = re.fullmatch(r"SwissAddress listening on 127\.0\.0\.1:(\d+)\n",
                                     proc.stderr.readline())
                assert match, "API did not announce its ephemeral port"
                api = int(match[1])
            assert request(api, "live", 200) == {"live": True}
            if stalled_shutdown:
                initial.listen()
                with socket.create_connection(("127.0.0.1", api), timeout=5) as caller:
                    caller.sendall(b"GET /api/v1/ready HTTP/1.1\r\nHost: localhost\r\n\r\n")
                    with initial.accept()[0]:
                        proc.terminate()
                        assert proc.wait(timeout=8) == 0
                return
            assert "error" in request(api, "ready", 503)  # Bound port with no listener.
            initial.listen()
            with concurrent.futures.ThreadPoolExecutor(max_workers=1) as worker:
                start = time.monotonic()
                pending = worker.submit(request, api, "ready", 503)
                with initial.accept()[0]:
                    # A peer that accepts TCP but never replies occupies one reader worker.
                    assert request(api, "ready", 503)["error"] == "The directory is busy. Please retry."
                    assert request(api, "live", 200) == {"live": True}
                    assert "error" in pending.result(timeout=7)
                    assert time.monotonic() - start < 8
                initial.close()
                assert "error" in request(api, "ready", 503)
                with endpoint(port) as restored:
                    restored.listen()
                    pending = worker.submit(request, api, "ready", 503)
                    with restored.accept()[0]:
                        # The same API process reaches the returned endpoint on a new request.
                        proc.terminate()
                    assert "error" in pending.result(timeout=7)
                    assert proc.wait(timeout=8) == 0
        finally:
            if proc.poll() is None:
                proc.kill()
            proc.wait(timeout=5)
            proc.stderr.close()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as root:
        exercise(sys.argv[1], sys.argv[2], Path(root))
        exercise(sys.argv[1], sys.argv[2], Path(root), stalled_shutdown=True)
