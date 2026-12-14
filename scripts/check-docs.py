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
