"""Black-box distribution checks with an intentionally disconnected DSN."""
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import signal
import tempfile
from urllib.error import HTTPError
from urllib.request import urlopen

cli, spec_path, config_path, *mode = sys.argv[1:]
contract = json.loads(Path(spec_path).read_text())


def cmd(*args, success=True):
    result = subprocess.run([cli, *args], capture_output=True, text=True, timeout=10)
    assert (result.returncode == 0) == success, (args, result.stderr)
    return result


def get(base, path, status):
    try:
        response = urlopen(base + path, timeout=4)
    except HTTPError as error:
        response = error
    with response:
        assert response.status == status, (path, response.status)
        return response.read()


def partial_request(port):
    sock = socket.create_connection(("127.0.0.1", port), timeout=3)
    sock.sendall(b"GET /api/v1/live HTTP/1.1\r\nHost: localhost\r\n")
    return sock


def finish(sock):
    sock.sendall(b"\r\n")
    with sock.makefile("rb") as response:
        data = response.read()
    assert data.startswith(b"HTTP/1.1 200") and b'{"live":true}' in data


def verify_admission_and_shutdown(port, proc):
    # A partial header holds the only HTTP permit. The second complete request
    # must wait for the admitted request and still work when capacity returns.
    with partial_request(port) as first, partial_request(port) as queued:
        queued.sendall(b"\r\n")
        queued.settimeout(0.2)
        try:
            queued.recv(1)
        except TimeoutError:
            pass
        else:
            raise AssertionError("second request bypassed the HTTP limit")
        finish(first)
        queued.settimeout(3)
        with queued.makefile("rb") as response:
            assert b'{"live":true}' in response.read()
    with partial_request(port) as admitted, partial_request(port) as queued:
        queued.sendall(b"\r\n")
        queued.settimeout(0.2)
        try:
            queued.recv(1)
        except TimeoutError:
            pass
        else:
            raise AssertionError("partial request did not hold its permit")
        proc.send_signal(signal.SIGTERM)
        finish(admitted)
        assert proc.wait(8) == 0


def service(demo):
    flags = ["--demo"] if demo else []
    with tempfile.TemporaryDirectory() as temp:
        config = Path(temp) / "settings.toml"
        config.write_text("listen='127.0.0.1:0'\ndsn='MissingTestDSN'\nconnections=1\nrequest_seconds=4\n")
        proc = subprocess.Popen([cli, "serve", "--config", config, *flags], stderr=subprocess.PIPE,
                                env=dict(os.environ, ODBCSYSINI=temp, ODBCINI=temp + "/odbc.ini"), text=True)
        try:
            import selectors
            with selectors.DefaultSelector() as selector:
                selector.register(proc.stderr, selectors.EVENT_READ)
                assert selector.select(15), "startup timed out"
                line = proc.stderr.readline()
            port = re.fullmatch(r"SwissAddress listening on 127\.0\.0\.1:(\d+)\n", line)
            assert port, line
            base = "http://127.0.0.1:" + port[1]
            live = json.loads(get(base, "/api/v1/live", 200))
            assert live == {"live": True}
            for path, desc in contract["paths"].items():
                if path.endswith("/live"):
                    continue
                # Unknown fields fail before any database operation.
                error = json.loads(get(base, path + "?misspelled=1", 400))
                assert isinstance(error["error"], str) and "400" in desc["get"]["responses"]
            assert "error" in json.loads(get(base, "/api/v1/ready", 503))
            assert cmd("health", "--url", base + "/api/v1", success=False).stderr.find("503") >= 0
            assert cmd("search", "--url", base + "/api/v1", "--postcode", "1234", success=False).returncode == 1
            if demo:
                assert b"/directory.js" in get(base, "/", 200)
                get(base, "/directory.js", 200)
            else:
                for path in ["/", "/directory.css", "/directory.js"]:
                    get(base, path, 404)
                verify_admission_and_shutdown(int(port[1]), proc)
        finally:
            if proc.poll() is None:
                proc.terminate()
            assert proc.wait(timeout=10) == 0


cmd("--help")
assert re.fullmatch(r"swiss-address \d+\.\d+\.\d+\n", cmd("--version").stdout)
assert cmd("unknown", success=False).returncode == 2
cmd("config-check", "--config", config_path)
service(False)
if mode == ["headless"]:
    assert "excludes demo assets" in cmd("config-check", "--demo", success=False).stderr
else:
    assert not mode
    service(True)
