"""Check repository-local Markdown links and heading fragments in the Flake source."""
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit

from markdown_it import MarkdownIt


def check(root):
    parser = MarkdownIt()
    headings = {}
    links = []
    for path in sorted(root.rglob("*.md")):
        tokens = parser.parse(path.read_text(encoding="utf-8"))
        anchors = set()
        for index, token in enumerate(tokens):
            if token.type == "heading_open":
                title = "".join(part.content for part in tokens[index + 1].children)
                base = re.sub(r"[^\w -]", "", title.lower()).replace(" ", "-")
                slug = base
                suffix = 0
                while slug in anchors:
                    suffix += 1
                    slug = f"{base}-{suffix}"
                anchors.add(slug)
            for part in token.children or ():
                target = part.attrGet("href") or part.attrGet("src")
                if target:
                    links.append((path, token.map[0] + 1, target))
        headings[path] = anchors

    # Link validation cannot detect a runbook that stops one migration early.
    migrations = sorted((root / "db/migrations").glob("*.sql"))
    latest = migrations[-1].name.split("_", 1)[0]
    guide = root / "docs/guide"
    required = {
        "examples.md": f"001–{latest}",
        "database-administration.md": f"Candidate on {latest}",
        "development.md": f"Mutations require schema {latest}",
    }
    for filename, marker in required.items():
        if marker not in (guide / filename).read_text(encoding="utf-8"):
            print(f"Review {filename} for migration {latest}, missing {marker}", file=sys.stderr)
            return True

    errors = []
    for source, line, target in links:
        url = urlsplit(target)
        if url.scheme or url.netloc:
            continue
        path = (source.parent / unquote(url.path)).resolve() if url.path else source
        if not path.is_relative_to(root) or not path.exists():
            errors.append((source, line, target))
        elif url.fragment and path in headings and unquote(url.fragment) not in headings[path]:
            errors.append((source, line, target))
    for source, line, target in errors:
        print(f"{source.relative_to(root)}:{line}: unresolved link {target}", file=sys.stderr)
    print(f"Checked {len(headings)} Markdown documents")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(check(Path(sys.argv[1]).resolve()))
