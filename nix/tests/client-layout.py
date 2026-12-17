"""Exercise archive selection with invented bytes; never load an IBM library."""
import io
from pathlib import Path
import runpy
import sys
import tarfile
import tempfile

layout = runpy.run_path(sys.argv[1])


def archive(target, entries):
    with tarfile.open(fileobj=target, mode="w:gz") as out:
        for path, value in entries:
            entry = tarfile.TarInfo(path)
            if isinstance(value, str):
                entry.type = tarfile.SYMTYPE
                entry.linkname = value
                out.addfile(entry)
            else:
                entry.size = len(value)
                out.addfile(entry, io.BytesIO(value))


with tempfile.TemporaryDirectory() as work:
    root = Path(work)
    components = {
        "BASE_CLIENT": [("lib64/libdb2o.so.1", b"synthetic"), ("lib64/libdb2o.so", "./libdb2o.so.1"),
                        ("bin/db2", b"excluded"), ("lib64/libdb2apie.so.1", b"excluded")],
        "GSK_CRYPTO": [("lib64/icc/ICCSIG.txt", b"fixture")],
        "DB2_PRODUCT_MESSAGES_EN": [("msg/fixture", b"fixture")],
    }
    for index, extra in enumerate([[], [("lib64/../../outside", b"invalid")],
                                   [("lib64/redirect", "/tmp/invalid")]]):
        outer = [(f"client/db2/license/{name}", b"fixture notice")
                 for name in ("en_US.iso88591/client_LI_en", "redist.txt", "non_ibm_license.txt", "notices.txt", "fr_FR.utf8/client_LI_fr")]
        for name, entries in components.items():
            nested = io.BytesIO()
            archive(nested, entries + (extra if name == "BASE_CLIENT" else []))
            outer.append((layout["PREFIX"] + name + layout["SUFFIX"], nested.getvalue()))
        media = root / "fixture.tar.gz"
        with media.open("wb") as f:
            archive(f, outer)
        out = root / str(index)
        if extra:
            try:
                layout["assemble"](media, out)
            except ValueError:
                pass
            else:
                raise AssertionError("Invalid media entry accepted")
        else:
            layout["assemble"](media, out)
            assert (out / "lib/libdb2o.so").read_bytes() == b"synthetic"
            assert not (out / "bin").exists() and not (out / "lib/libdb2apie.so.1").exists()
            for name in ("en_US.iso88591/client_LI_en", "fr_FR.utf8/client_LI_fr", "notices.txt"):
                assert (out / "share/doc/db2-client" / name).is_file()
        assert not (root / "outside").exists()
