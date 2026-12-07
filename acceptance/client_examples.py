"""Exercise CLI, Python and JavaScript clients against a synthetic HTTP fixture."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import subprocess
import sys
import threading
from urllib.parse import parse_qs, urlsplit

cli, python_example, js_example, node = sys.argv[1:]
edition = {"id": "a" * 64, "code": "001234", "effective_date": "20440229", "records": 10}
address = dict(postcode="1234", locality="Essaidorf", street="Weg d’Épreuve", house="7b")
calls = []


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        url = urlsplit(self.path)
        params = {k: v[0] for k, v in parse_qs(url.query, keep_blank_values=True).items()}
        route = url.path.removeprefix("/api/v1/")
        calls.append((route, params))
        if route in {"search", "validate", "selection"}:
            rows = [dict(id=str(i), canton="BE", **address) for i in (51, 52)]
            if route == "selection":
                rows = [r for r in rows if r["id"] == params["house_id"]]
            data = dict(edition=edition, truncated=False, outcome="multiple" if len(rows) == 2 else "unique", addresses=rows)
        elif route == "edition":
            data = edition
        else:
            options = {"localities": ["11"], "streets": ["31"], "houses": ["51", "52"]}[route]
            data = dict(edition=edition, suggestions=[{"id": i} for i in options], truncated=False)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(data).encode())


with HTTPServer(("127.0.0.1", 0), Handler) as server:
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    base = f"http://127.0.0.1:{server.server_port}/api/v1"
    try:
        for args in [[cli, "validate", "--url", base, *[v for k, value in address.items() for v in ("--" + k, value)]],
                     [sys.executable, python_example, *address.values(), "--url", base]]:
            result = json.loads(subprocess.check_output(args, timeout=10))
            assert result["outcome"] == "multiple" and calls[-1] == ("validate", address)
        assert json.loads(subprocess.check_output([cli, "search", "--url", base, "--postcode", "1234"], timeout=10))["addresses"]
        script = """import {pathToFileURL} from 'node:url';
        const {directory} = await import(pathToFileURL(process.argv[1]));
        const result = await directory(process.argv[2], (_, choices) => choices.at(-1).id, 'Essai');
        console.log(JSON.stringify(result));"""
        result = json.loads(subprocess.check_output([node, "--input-type=module", "-e", script,
                                                     str(Path(js_example).resolve()), base], timeout=10))
        assert result["addresses"][0]["id"] == "52"
        assert calls[-1] == ("selection", {"version": edition["id"], "locality_id": "11", "street_id": "31", "house_id": "52"})
    finally:
        server.shutdown()
        thread.join()
