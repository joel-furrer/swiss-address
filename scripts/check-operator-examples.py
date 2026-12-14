"""Exercise the manual's failure-sensitive archive and restore shell examples."""
import hashlib
import os
import re
import subprocess
import sys
import tempfile
import textwrap
from pathlib import Path


def command_block(page, marker):
    blocks = re.findall(r"(?ms)^ *```bash\n(.*?)^ *```$", page.read_text())
    matches = [textwrap.dedent(block) for block in blocks if marker in block]
    if len(matches) != 1:
        raise ValueError(f"{page}: expected one example containing {marker}")
    return matches[0]


def run(args, env, user_input, expected):
    proc = subprocess.run(args, input=user_input, text=True, capture_output=True, env=env)
    if (proc.returncode == 0) != expected:
        raise ValueError(f"Expected success={expected}, got exit {proc.returncode}: {proc.stderr}")


def check_staging(guide, work):
    stage = work / "incoming"
    stage.mkdir()
    script = command_block(guide, "directory=/srv/postdata/incoming").replace(
        "directory=/srv/postdata/incoming", 'directory="$TEST_INCOMING"'
    )
    env = dict(os.environ, TEST_INCOMING=str(stage))
    source = work / "delivery.zip"
    for contents, wrong_digest, expected in [
        (b"edition one", False, True),
        (b"edition one", False, True),
        (b"edition two", False, False),
        (b"edition two", True, False),
    ]:
        source.write_bytes(contents)
        digest = "0" * 64 if wrong_digest else hashlib.sha256(contents).hexdigest()
        run(["fakeroot", "bash", "-c", script], env, f"{source}\n{digest}\n", expected)
        assert (stage / source.name).read_bytes() == b"edition one"
        assert list(stage.iterdir()) == [stage / source.name]


def check_restore(guide, work):
    script = command_block(guide, "source-search.json")
    # Supply deterministic endpoint responses and keep systemd outside this build.
    fixture = """
        function swiss-address() {
            case "$1" in
                health) echo '{"ready":true,"published":true}' ;;
                edition)
                    [[ $CASE != edition-failure ]] || return 1
                    printf '{"id":"%s"}\\n' "$DIGEST"
                    ;;
                search)
                    [[ $CASE != search-failure ]] || return 1
                    if [[ $CASE == empty ]]; then rows='[]'; else rows='[{"id":"example"}]'; fi
                    printf '{"edition":{"id":"%s"},"addresses":%s}\\n' "$DIGEST" "$rows"
                    ;;
                *) return 2 ;;
            esac
        }
        function systemctl() { test "$*" = "stop swiss-address-restore"; }
    """
    for case in ["ok", "edition-failure", "search-failure", "empty"]:
        env = dict(os.environ, CASE=case, DIGEST="a" * 64, evidence=str(work))
        run(["bash", "-c", textwrap.dedent(fixture) + script], env, "1234\n", case == "ok")


if __name__ == "__main__":
    guides = Path(sys.argv[1]) / "docs" / "guide"
    with tempfile.TemporaryDirectory() as tmp:
        check_staging(guides / "datasets.md", Path(tmp))
        check_restore(guides / "operations.md", Path(tmp))
