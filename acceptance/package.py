"""Black-box distribution checks with an intentionally disconnected DSN."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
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


def service(demo):
    flags = ["--demo"] if demo else []
    with tempfile.TemporaryDirectory() as temp:
        config = Path(temp) / "settings.toml"
        config.write_text("listen='127.0.0.1:0'\ndsn='MissingTestDSN'\n")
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
        finally:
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
