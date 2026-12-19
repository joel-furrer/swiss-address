"""Assemble the reviewed reader subset of the 12.1.5 Linux x86-64 media."""
from pathlib import Path, PurePosixPath
import shutil
import sys
import tarfile


COMPONENTS = {
    "BASE_CLIENT": ("lib64", "cfg", "conv", "security64/plugin/IBM/client", "license"),
    "DB2_PRODUCT_MESSAGES_EN": ("msg",),
    "GSK_CRYPTO": ("lib64/icc",),
}
PREFIX = "client/db2/linuxamd64/FILES/"
SUFFIX = "_12.1.5.0_linuxamd64_x86_64.tar.gz"


def copy_member(archive, entry, root, name):
    relative = PurePosixPath(name)
    if relative.is_absolute() or ".." in relative.parts or not relative.parts:
        raise ValueError("Unsafe media path")
    target = root / relative
    if any(directory.is_symlink() for directory in target.parents):
        raise ValueError("Media member beneath a symbolic link")
    if entry.isdir():
        target.mkdir(parents=True, exist_ok=True)
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    link = PurePosixPath(entry.linkname)
    if entry.issym() and len(link.parts) == 1 and link.name not in ("", "..") and not link.is_absolute():
        target.symlink_to(link.name)
    elif entry.isfile():
        with target.open("xb") as output:
            shutil.copyfileobj(archive.extractfile(entry), output)
        target.chmod(0o644)
    else:
        raise ValueError("Unsupported member in reader layout")


def assemble(source, root):
    root.mkdir()
    components = {PREFIX + c + SUFFIX: paths for c, paths in COMPONENTS.items()}
    license_dir = "client/db2/license/"
    notices = {"en_US.iso88591/client_LI_en", "redist.txt", "non_ibm_license.txt", "notices.txt"}
    with tarfile.open(source, "r|gz") as outer:
        for item in outer:
            if item.name.startswith(license_dir):
                name = item.name.removeprefix(license_dir)
                copy_member(outer, item, root, "share/doc/db2-client/" + name)
                notices.discard(name)
            elif item.name in components:
                allowed = components.pop(item.name)
                with tarfile.open(fileobj=outer.extractfile(item), mode="r|gz") as inner:
                    for entry in inner:
                        name = entry.name.removeprefix("./")
                        # The administrative API shim requires server-only libdb2e and
                        # vendor ICU. It is outside the unixODBC reader payload.
                        if name in ("lib64/libdb2apie.so", "lib64/libdb2apie.so.1"):
                            continue
                        if any(name == path or name.startswith(path + "/") for path in allowed):
                            copy_member(inner, entry, root, name)
    if components or notices or not (root / "lib64/libdb2o.so").is_file():
        raise ValueError("Incomplete 12.1.5 reader media")
    (root / "lib").symlink_to("lib64")


if __name__ == "__main__":
    assemble(Path(sys.argv[1]), Path(sys.argv[2]))
