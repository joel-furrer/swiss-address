"""Summarize mapped application lines from the locked LLVM LCOV export."""
import re
import sys
from pathlib import Path


def test_lines(path):
    # The application uses rustfmt-formatted, top-level inline test modules.
    # Reject other cfg(test) layouts rather than silently skewing the denominator.
    lines = path.read_text().splitlines()
    excluded = set()
    for index, line in enumerate(lines):
        if line == "#[test]":
            if not lines[index + 1].startswith("fn "):
                raise ValueError(f"unrecognized standalone test at {path}:{index + 1}")
            excluded.update(range(index + 1, lines.index("}", index + 2) + 2))
            continue
        if not re.search(r"#\[cfg\(.*\btest\b", line):
            continue
        if (line not in ('#[cfg(test)]', '#[cfg(all(test, feature = "sqlite"))]')
                or not re.fullmatch(r"mod [a-z][a-z0-9_]* \{", lines[index + 1])):
            raise ValueError(f"unrecognized test layout at {path}:{index + 1}")
        end = lines.index("}", index + 2)
        excluded.update(range(index + 1, end + 2))
    return excluded


def report(stream):
    import tomllib
    root = Path.cwd()
    members = tomllib.loads((root / "Cargo.toml").read_text())["workspace"]["members"]
    expected = {p for member in [".", *members] for p in (root / member / "src").rglob("*.rs")}
    seen = set()
    counts = {"Production": [0, 0], "Inline tests": [0, 0]}
    path = None
    for line in stream:
        if line.startswith("SF:"):
            path = Path(line[3:].rstrip()).resolve()
            if path in expected:
                if path in seen:
                    raise ValueError(f"duplicate coverage record for {path}")
                seen.add(path)
                excluded = test_lines(path)
        elif line.startswith("DA:") and path in expected:
            number, hits, *_ = line[3:].split(",")
            category = "Inline tests" if int(number) in excluded else "Production"
            counts[category][0] += int(hits) > 0
            counts[category][1] += 1
    if not seen or seen != expected:
        raise ValueError(f"incomplete application coverage export: {expected - seen}")
    for label, (hits, total) in counts.items():
        if total:
            print(f"{label}: {hits}/{total} mapped lines ({hits / total:.2%})")


if __name__ == "__main__":
    report(sys.stdin)
