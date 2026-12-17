"""Private, read-only TLS qualification against a disposable CHADDRT endpoint."""
import argparse
import configparser
import os
from pathlib import Path
import socket
import ssl
import subprocess
import tomllib
import xml.etree.ElementTree as ET


def endpoint(directory, alias):
    root = ET.parse(directory / "db2dsdriver.cfg")
    nodes = root.findall("./databases/database")
    aliases = root.findall("./dsncollection/dsn")
    if len(nodes) != 1 or len(aliases) != 1:
        raise ValueError("Select one managed CHADDRT endpoint per test case")
    db = nodes[0]
    if db.get("name") != "CHADDRT" or aliases[0].attrib != dict(db.attrib, alias=alias):
        raise ValueError("Unexpected database or DSN")
    ini = configparser.ConfigParser()
    ini.read(directory / "odbc.ini")
    if ini.get(alias, "Database") != "CHADDRT":
        raise ValueError("Unexpected ODBC target")
    params = {p.get("name"): p.get("value") for p in db}
    if params.get("SecurityTransportMode") != "SSL" or params.get("SSLClientHostnameValidation") != "Basic":
        raise ValueError("All test configurations must require certificate and hostname validation")
    return db.attrib["host"], int(db.attrib["port"]), params["SSLServerCertificate"]


def verify(args):
    with args.config.open("rb") as f:
        cfg = tomllib.load(f)
    if cfg.get("database") != "CHADDRT":
        raise ValueError("Use a public reader TOML explicitly targeting disposable CHADDRT")
    good = endpoint(args.valid, cfg.get("dsn", "CHADDRT"))
    for case, directory in [("valid", args.valid), ("ca", args.wrong_ca),
                            ("hostname", args.wrong_hostname), ("plaintext", args.plaintext), ("valid", args.valid)]:
        host, port, ca = endpoint(directory, cfg.get("dsn", "CHADDRT"))
        if (case == "ca" and ((host, port) != good[:2] or ca == good[2])
                or case == "hostname" and (host == good[0] or (port, ca) != good[1:])
                or case == "plaintext" and (host != good[0] or port == good[1] or ca != good[2])):
            raise ValueError(f"Invalid control configuration for {case}")
        # A refused TCP connection or failed DNS lookup cannot pass a TLS denial.
        # Use exactly the selected CA, without falling back to the host trust store.
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        context.load_verify_locations(cafile=ca)
        with socket.create_connection((host, port), timeout=10) as tcp:
            try:
                with context.wrap_socket(tcp, server_hostname=host):
                    if case != "valid":
                        raise AssertionError(f"Unexpected trusted handshake for {case}")
            except ssl.SSLCertVerificationError as exc:
                if not (case == "ca" and exc.verify_code in {18, 19, 20, 21}
                        or case == "hostname" and exc.verify_code in {62, 64}):
                    raise
            except ssl.SSLError:
                if case != "plaintext":
                    raise
        env = dict(os.environ, ODBCSYSINI=str(directory), ODBCINI=str(directory / "odbc.ini"),
                   ODBCINSTINI="odbcinst.ini", DB2DSDRIVER_CFG_PATH=str(directory / "db2dsdriver.cfg"))
        result = subprocess.run([args.cli, "doctor", "--config", args.config], env=env,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
        if (result.returncode == 0) != (case == "valid"):
            raise AssertionError(f"Unexpected IBM driver result for {case}")
        print(f"Checked {case}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", required=True, type=Path)
    parser.add_argument("--config", required=True, type=Path)
    for name in ("valid", "wrong-ca", "wrong-hostname", "plaintext"):
        parser.add_argument("--" + name, type=Path, required=True)
    verify(parser.parse_args())
