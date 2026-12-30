"""Assemble GitHub Pages from the Nix manuals at reviewed Git revisions."""
import gzip
from html import escape
import json
import re
import shutil
import subprocess
import sys
from string import Template
from pathlib import Path

BASE = "https://joel-furrer.github.io/swiss-address/"
PREFIX = "/swiss-address/"
ASSETS = Path(__file__).resolve().parents[1] / "docs/pages"


def build_manual(revision, repo):
    subprocess.run(["git", "cat-file", "-e", revision + "^{commit}"], cwd=repo, check=True)
    ref = f"git+{repo.as_uri()}?rev={revision}#manual"
    output = subprocess.check_output([
        "nix", "build", "--no-update-lock-file", "--no-link", "--print-out-paths", ref,
    ], text=True).strip()
    manual = Path(output)
    if revision not in (manual / "index.html").read_text():
        raise ValueError(f"Manual footer does not identify {revision}")
    return manual


def sitemap(directory, xml):
    data = xml.encode()
    (directory / "sitemap.xml").write_bytes(data)
    (directory / "sitemap.xml.gz").write_bytes(gzip.compress(data, mtime=0))


def publish(destination):
    config = json.loads((ASSETS / "versions.json").read_text())
    stable, versions = config["stable"], config["versions"]
    if stable not in versions or "-" in stable:
        raise ValueError("Select one listed stable version")
    descriptions = config["descriptions"]
    if set(descriptions) != set(versions):
        raise ValueError("Describe the backend scope of each published version")
    manuals = {}
    for version, revision in versions.items():
        if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:-[a-zA-Z0-9.-]+)?", version) or not re.fullmatch(r"[0-9a-f]{40}", revision):
            raise ValueError("Invalid documentation version or Git revision")
        manuals[version] = build_manual(revision, ASSETS.parents[1])

    # Always build the checkout that triggered the workflow. Keep the
    # reviewed historical pins and the unversioned stable deep links intact.
    checkout = subprocess.check_output(
        ["git", "rev-parse", "--verify", "HEAD^{commit}"], cwd=ASSETS.parents[1], text=True,
    ).strip()
    manuals["development"] = build_manual(checkout, ASSETS.parents[1])

    def label(version):
        if version == "development":
            return "Development · Unreleased"
        status = "Current stable" if version == stable else "Prerelease" if "-" in version else "Previous stable"
        return f"{version} · {status}"

    destination.mkdir(parents=True)  # Require a new directory.
    shutil.copyfile(ASSETS / "versions.css", destination / "versions.css")
    style = f'<link rel="stylesheet" href="{PREFIX}versions.css">'
    for version, source in manuals.items():
        target = destination / version
        target.mkdir()
        for file in source.rglob("*"):
            if not file.is_file():
                continue
            relative = file.relative_to(source)
            out = target / relative
            out.parent.mkdir(parents=True, exist_ok=True)
            if file.suffix != ".html":
                if relative.as_posix() not in {"sitemap.xml", "sitemap.xml.gz"}:
                    shutil.copyfile(file, out)
                continue
            html = file.read_text()
            # Normal Material routes and search are relative. Its 404 page uses absolute paths.
            if relative.as_posix() == "404.html":
                html = html.replace('"' + PREFIX, '"' + PREFIX + version + '/')
            html = html.replace(f'rel="canonical" href="{BASE}', f'rel="canonical" href="{BASE}{version}/')
            options = []
            for other in [stable, "development", *(v for v in versions if v != stable)]:
                manual = manuals[other]
                route = relative.as_posix() if (manual / relative).is_file() and relative.name != "404.html" else "index.html"
                href = f"{PREFIX}{other}/" + route.removesuffix("index.html")
                current = ' aria-current="true"' if other == version else ""
                options.append(f'<a href="{href}"{current}>{label(other)}</a>')
            nav = (
                '<nav class="version-nav" aria-label="Documentation versions">'
                f'<details><summary>Manual · {label(version)}</summary>'
                f'<div>{"".join(options)}<a href="{PREFIX}">All versions</a></div></details></nav>'
            )
            if "</header>" not in html or "</head>" not in html:
                raise ValueError(f"Missing MkDocs Material navigation in {relative}")
            header, body = html.split("</header>", 1)
            # The package version in operator examples and command output stays literal.
            if version == "development":
                header = header.replace("</head>", '<meta name="robots" content="noindex"></head>')
            elif "-" in version:
                header = re.sub(r"SwissAddress " + re.escape(version.split("-")[0]) + r"(?![-.0-9])", "SwissAddress " + version, header)
            out.write_text(header.replace("</head>", style + "</head>") + "</header>" + nav + body)
        sitemap(target, (source / "sitemap.xml").read_text().replace("<loc>" + BASE, "<loc>" + BASE + version + "/"))

    # Serve the stable deep links and assets at their original addresses too.
    shutil.copytree(destination / stable, destination, dirs_exist_ok=True)
    archive = "".join(
        f'<li><a href="{v}/">{label(v)}</a> · {escape(descriptions[v])}</li>'
        for v in versions if v != stable
    )
    home = Template((ASSETS / "index.html").read_text()).substitute(
        base=BASE, stable=stable, stable_description=escape(descriptions[stable]), archive=archive,
    )
    for route in re.findall(r'href="([^"]+)"', home):
        if route.startswith("https://"):
            continue
        path = destination / route
        if not (path / "index.html" if route.endswith("/") else path).is_file():
            raise ValueError(f"Missing manual entry point: {route}")
    (destination / "index.html").write_text(home)
    entries = "".join(f"<sitemap><loc>{BASE}{v}/sitemap.xml</loc></sitemap>" for v in versions)
    sitemap(destination, f'<?xml version="1.0" encoding="UTF-8"?><sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">{entries}</sitemapindex>')


if __name__ == "__main__":
    publish(Path(sys.argv[1]).resolve())
