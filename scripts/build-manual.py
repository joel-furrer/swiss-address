"""Build a curated operator manual from the repository and installed interfaces."""
import html
import json
import os
import posixpath
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
from html.parser import HTMLParser
from importlib.metadata import distribution
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

import yaml


def navigation(items):
    for item in items:
        for value in item.values():
            if isinstance(value, list):
                yield from navigation(value)
            else:
                yield value


def diagram_figure(match):
    source = match[1]
    title = re.search(r"^ +accTitle: (.+)$", source, re.M)
    description = re.search(r"^ +accDescr: (.+)$", source, re.M)
    if not title or not description:
        raise ValueError("Manual diagrams require a Mermaid accTitle and accDescr")
    return (
        '<div class="diagram-grid"><figure class="diagram"><figcaption><strong>'
        + html.escape(title[1]) + "</strong>" + html.escape(description[1])
        + '</figcaption><pre class="swiss-diagram">' + html.escape(source)
        + "</pre></figure></div>"
    )


def command_reference(cli_guide):
    sections = []
    pending = [()]
    while pending:
        args = pending.pop(0)
        help_text = subprocess.check_output(["swiss-address", *args, "--help"], text=True)
        sections.append("## swiss-address " + " ".join(args) + "\n\n```text\n" + help_text + "```")
        commands = re.search(r"^Commands:\n((?:  .+\n)+)", help_text, re.M)
        if commands:
            names = re.findall(r"^  ([\w-]+) ", commands[1], re.M)
            pending.extend((*args, name) for name in names if name != "help")
        elif not re.search(r"`" + re.escape(" ".join(args)) + r"(?:`| )", cli_guide):
            raise ValueError(f"Missing operator CLI reference for {args}")
    return (
        "# Executable command help\n\n"
        "Use the [CLI examples](../docs/cli.md) for complete tasks. "
        "Find a subcommand below for its exact arguments, defaults and flags. "
        "This page comes from the full executable in this build.\n\n"
        + "\n\n".join(sections)
    )


def option_reference(options):
    groups = {
        "Reader and listener": ("enable", "backend", "package", "listen", "openFirewall", "settings"),
        "SQLite": ("sqlite",),
        "PostgreSQL": ("postgres",),
        "Database credentials and Db2 connection": ("database",),
        "Db2 ODBC driver": ("odbc",),
        "Migration and import": ("migration", "importer"),
        "Db2 administration and restore": ("admin", "provisioning", "backup", "statistics", "recovery"),
        "Db2 Community server": (),
    }
    rows = {title: [] for title in groups}
    for opt in sorted(options, key=lambda o: o["name"]):
        name = opt["name"]
        module, field = name.split(".", 2)[1:]
        if module == "swiss-address-db2":
            title = "Db2 Community server"
        else:
            section = field.split(".")[0]
            title = next((key for key, prefixes in groups.items() if section in prefixes), None)
            if title is None:
                raise ValueError(f"Missing guide section for {name}")
        default = json.dumps(opt["default"])
        rows[title].append(
            f'| `{field}`<br>{opt["type"]} | Default `{default}`<br>{opt["description"]} |'
        )
    lines = [
        "# NixOS module options", "",
        "Use the prefix above each table with the option in the first column. "
        'For example, set `services.swiss-address.backend = "sqlite";` in the host module. '
        "Defaults reflect an unconfigured module. A backend or demo selection can change "
        "the package. A `null` default means unset. "
        "Check the [deployment examples](../docs/guide/examples.md) for required combinations.",
    ]
    for title, records in rows.items():
        prefix = "swiss-address-db2" if title == "Db2 Community server" else "swiss-address"
        lines.extend([
            "", f"## {title}", "", f"Prefix `services.{prefix}.`", "",
            "| Option and type | Default and purpose |", "| --- | --- |", *records,
        ])
    return "\n".join(lines) + "\n"


def include_examples(content, root, assets):
    def include(match):
        path = match[1]
        if path not in assets or not path.endswith(".nix"):
            raise ValueError(f"Expected a published Nix example, got {path}")
        return "```nix\n" + (root / path).read_text().rstrip() + "\n```"

    content = re.sub(r"^<!-- include: (.+?) -->$", include, content, flags=re.M)
    if re.search(r"^ *<!-- include:", content, re.M):
        raise ValueError("Example include must occupy its own unindented line")
    return content


class References(HTMLParser):
    def __init__(self):
        super().__init__()
        self.ids = set()
        self.targets = []

    def handle_starttag(self, tag, pairs):
        attrs = dict(pairs)
        if attrs.get("id"):
            self.ids.add(attrs["id"])
        for attr in ("src", "href"):
            if attrs.get(attr):
                self.targets.append(attrs[attr])


def check_rendered(site, base):
    documents = {}
    for page in site.rglob("*.html"):
        parser = References()
        parser.feed(page.read_text())
        documents[page] = parser
    for page, parsed in documents.items():
        for target in parsed.targets:
            url = urlsplit(urljoin(base + page.relative_to(site).as_posix(), target))
            if url.netloc != urlsplit(base).netloc or url.scheme not in ("https", "http"):
                continue
            prefix = urlsplit(base).path
            if not url.path.startswith(prefix):
                raise ValueError(f"{page.name}: link outside Pages base: {target}")
            dest = site / unquote(url.path[len(prefix):])
            if dest.is_dir():
                dest /= "index.html"
            if not dest.exists() or (url.fragment and dest in documents
                                     and unquote(url.fragment) not in documents[dest].ids):
                raise ValueError(f"{page.relative_to(site)}: broken rendered link {target}")


def build(root, options, site, work):
    config = yaml.safe_load((root / "mkdocs.yml").read_text())
    pages = work / "pages"
    routes = list(navigation(config["nav"]))
    if len(set(routes)) != len(routes):
        raise ValueError("Each manual page must appear exactly once in navigation")
    sources = {name: name for name in routes}
    sources["docs/guide/index.md"] = "index.md"
    del sources["index.md"]
    assets = ["LICENSE", "docs/mermaid-LICENSE.txt", "docs/openapi.json", "examples/config.toml", "examples/nixos.nix", "examples/nixos-importer.nix"]
    assets.extend("examples/host/" + name for name in ("flake.nix", "flake.lock", "cli.nix"))
    assets.extend(str(path.relative_to(root)) for path in sorted((root / "examples/nixos").glob("*.nix")))
    release = json.loads((root / "examples/host/flake.lock").read_text())["nodes"]["swiss-address"]["locked"]
    guide = (root / "examples/greenfield/README.md").read_text()
    if f'/tar.gz/{release["rev"]}"' not in guide or f'sha256 = "{release["narHash"]}"' not in guide:
        raise ValueError("Standalone example archive must match the locked public release")
    version = tomllib.loads((root / "Cargo.toml").read_text())["workspace"]["package"]["version"]
    assert subprocess.check_output(["swiss-address", "--version"], text=True).strip() == f"swiss-address {version}"
    config["site_name"] += " · Development"
    revision = os.environ["documentationRevision"]
    source_ref = "main"
    if re.fullmatch(r"[0-9a-f]{40}", revision):
        source_ref = revision
        config["copyright"] = (
            f'Documentation revision <a href="{config["repo_url"]}/tree/{revision}">{revision[:12]}</a>'
            f' · SwissAddress {version}'
        )
    diagram_assets = pages / "assets" / "diagrams"
    diagram_assets.mkdir(parents=True)
    shutil.copyfile(os.environ["mermaidBundle"], diagram_assets / "mermaid.min.js")
    shutil.copyfile(root / "docs/navigation.js", pages / "assets/navigation.js")
    shutil.copyfile(root / "docs/manual.css", pages / "assets/manual.css")
    shutil.copyfile(root / "docs/diagrams.js", diagram_assets / "init.js")
    shutil.copyfile(root / "docs/diagrams.css", diagram_assets / "diagrams.css")
    partials = work / "overrides" / "partials"
    partials.mkdir(parents=True)
    shutil.copyfile(root / "docs/source.html", partials / "source.html")
    config["theme"]["custom_dir"] = "overrides"
    theme = distribution("mkdocs-material")
    notices = pages / "assets" / "notices"
    notices.mkdir()
    for asset in theme.files:
        if asset.parts[-2:] == ("licenses", "LICENSE") and asset.parts[0].endswith(".dist-info"):
            shutil.copyfile(theme.locate_file(asset), notices / "mkdocs-material.txt")
            break
    else:
        raise ValueError("Missing Material for MkDocs license")
    shutil.copyfile(theme.locate_file("material/templates/.icons/material/LICENSE"), notices / "material-icons.txt")
    for asset in assets:
        dst = pages / asset
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / asset, dst)
    for source, dest in sources.items():
        dst = pages / dest
        dst.parent.mkdir(parents=True, exist_ok=True)
        if dest == "reference/commands.md":
            dst.write_text(command_reference((root / "docs/cli.md").read_text()))
            continue
        if dest == "reference/options.md":
            dst.write_text(option_reference(json.loads(options.read_text())))
            continue
        def link(match):
            raw = match[1]
            url = urlsplit(raw)
            if url.scheme or url.netloc or not url.path:
                return match[0]
            path = posixpath.normpath(posixpath.join(posixpath.dirname(source), unquote(url.path)))
            if not (root / path).exists():
                raise ValueError(f"{source}: missing repository link {raw}")
            if path in sources or path in assets:
                target = posixpath.relpath(sources.get(path, path), posixpath.dirname(dest) or ".")
            else:
                kind = "tree" if (root / path).is_dir() else "blob"
                target = f'{config["repo_url"]}/{kind}/{source_ref}/{path}'
            return "](" + target + ("#" + url.fragment if url.fragment else "") + ")"
        content = re.sub(r"\]\(([^\s)]+)\)", link, (root / source).read_text())
        content = re.sub(
            r"^```mermaid\n(.*?)^```$",
            diagram_figure,
            content, flags=re.M | re.S,
        )
        # Adjacent diagrams share a row when the article has room for both.
        content = content.replace('</figure></div>\n\n<div class="diagram-grid"><figure', '</figure><figure')
        content = include_examples(content, root, assets)
        if dest == "index.md":
            content = "---\nhide: [navigation, toc]\n---\n" + content
        elif dest.startswith(("docs/reviews/", "docs/adr/")) or dest == "docs/qualification.md":
            # Keep evidence searchable without crowding out operational procedures.
            content = "---\nsearch:\n    boost: 0.15\n---\n" + content
        dst.write_text(content)
    (work / "mkdocs.yml").write_text(yaml.safe_dump(config, sort_keys=False))
    subprocess.run(["mkdocs", "build", "--strict", "--site-dir", str(site)], cwd=work, check=True)
    check_rendered(site, config["site_url"])
    index = json.loads((site / "search/search_index.json").read_text())
    indexed = {doc["location"].split("#")[0] for doc in index["docs"]}
    for route in routes:
        page = Path(route)
        expected = page.parent if page.stem in {"index", "README"} else page.with_suffix("")
        location = expected.as_posix() + "/" if expected.parts else ""
        if location not in indexed:
            raise ValueError(f"Page missing from full-text search: {route}")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        build(*(Path(arg).resolve() for arg in sys.argv[1:]), Path(tmp))
