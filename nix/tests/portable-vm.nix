{
  pkgs,
  self,
  useKvm ? false,
}:
let
  # Build only the existing synthetic source. Operators deliver real data at runtime.
  delivery = pkgs.runCommand "swiss-address-synthetic-delivery" { } ''
    ${pkgs.python3}/bin/python3 - "$out" ${../../research/discovery/fixtures/sorting.utf8} <<'PY'
    import pathlib, sys, zipfile
    text = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
    with zipfile.ZipFile(sys.argv[1], "w") as archive:
        archive.writestr(zipfile.ZipInfo("Post_Adressdaten20440229.csv"),
                         text.replace("\n", "\r\n").encode("cp1252"))
    PY
  '';
  update = pkgs.runCommand "swiss-address-synthetic-update" { } ''
    ${pkgs.python3}/bin/python3 - "$out" ${../../research/discovery/fixtures/sorting.utf8} <<'PY'
    import pathlib, sys, zipfile
    rows = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8").splitlines()
    rows[0] = "00;20440301;000008"
    rows.extend(f"06;{i};31;1;;J;;" for i in range(1000, 6000))
    with zipfile.ZipFile(sys.argv[1], "w") as archive:
        archive.writestr(zipfile.ZipInfo("Post_Adressdaten20440301.csv"),
                         ("\r\n".join(rows) + "\r\n").encode("cp1252"))
    PY
  '';
  guest = {
    # Switch the reader to a second built system generation while the source
    # is corrupt. Rebuilds must never replay the manual importer.
    system.switch.enable = true;
    specialisation.reconfigured.configuration.services.swiss-address.settings.workers = 3;
  };
in
pkgs.testers.runNixOSTest {
  name = "swiss-address-portable";
  globalTimeout = 600;
  requiredFeatures.kvm = useKvm;
  node.specialArgs.inputs.swiss-address = self;
  defaults = { lib, ... }: {
    networking.useDHCP = false;
    virtualisation = {
      # Only the disposable test VLAN. No QEMU user-mode uplink.
      vlans = lib.mkDefault [ 1 ];
      qemu.networkingOptions = lib.mkOverride 40 [ ];
      cores = 2;
      memorySize = 1536;
      qemu.options = [ "-machine accel=${if useKvm then "kvm" else "tcg"}" ];
    };
  };
  nodes.sqlite = { lib, ... }: {
    imports = [
      guest
      ../../examples/nixos/sqlite.nix
    ];
    virtualisation.vlans = lib.mkForce [ ];
    virtualisation.qemu.networkingOptions = lib.mkOverride 30 [ "-nic none" ];
  };
  nodes.postgres = {
    imports = [
      guest
      ../../examples/nixos/postgres.nix
    ];
    networking.firewall.allowedTCPPorts = [ 5432 ];
    services.postgresql = {
      enableTCPIP = true;
      authentication = "hostssl swiss-address-owner swiss-address 0.0.0.0/0 scram-sha-256";
      settings = {
        ssl = true;
        ssl_cert_file = "/run/postgresql/server.crt";
        ssl_key_file = "/run/postgresql/server.key";
      };
    };
    # A disposable self-signed test certificate, never a Nix build input.
    systemd.services.postgresql.preStart = ''
      umask 077
      ${pkgs.openssl}/bin/openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
        -nodes -days 1 -subj /CN=postgres -addext subjectAltName=DNS:postgres \
        -keyout /run/postgresql/server.key -out /run/postgresql/server.crt
    '';
  };
  nodes.client = { lib, ... }: {
    imports = [ ../../examples/nixos/postgres-remote.nix ];
    services.swiss-address.postgres = {
      host = lib.mkForce "postgres";
      database = lib.mkForce "swiss-address-owner";
      reader = lib.mkForce "swiss-address";
    };
    systemd.services.swiss-address = {
      # The test operator must provision trust and credentials before starting.
      wantedBy = lib.mkForce [ ];
      environment.SSL_CERT_FILE = "/run/server.crt";
    };
  };
  testScript = ''
    import json

    def verify(machine: QemuMachine, digest: str) -> None:
        machine.wait_for_unit("swiss-address.service")
        machine.wait_for_open_port(8786)
        base = "http://127.0.0.1:8786/api/v1"
        ready = json.loads(machine.succeed(f"curl -fsS {base}/ready"))
        assert ready["ready"] and ready["published"]
        edition = json.loads(machine.succeed(f"curl -fsS {base}/edition"))
        assert edition["id"] == digest and edition["records"] == 9
        data = json.loads(machine.succeed(f"curl -fsS '{base}/search?postcode=1234'"))
        assert data["edition"] == edition and data["outcome"] == "unique"
        assert data["addresses"][0]["house"] == "7b"
        result = json.loads(machine.succeed(
            f"curl -fsSG {base}/validate --data-urlencode postcode=1234 "
            "--data-urlencode locality=Essaidorf --data-urlencode 'street=Weg d’Épreuve' "
            "--data-urlencode house=7b"
        ))
        assert result == data

    sqlite.start(allow_reboot=True)
    postgres.start(allow_reboot=True)
    for machine, writer in [(sqlite, "swiss-address"), (postgres, "swiss-address-owner")]:
        with subtest(f"Fresh deployment on {machine.name}"):
            machine.wait_for_unit("swiss-address.service")
            machine.wait_for_open_port(8786)
            machine.succeed("curl -fsS localhost:8786/api/v1/live")
            machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' localhost:8786/api/v1/ready) = 503")
            machine.succeed("systemctl start swiss-address-migrate")
            machine.succeed("systemctl start swiss-address-migrate")
            machine.succeed("curl -fsS localhost:8786/api/v1/ready | grep -F '\"published\":false'")
            machine.fail("systemctl start swiss-address-import")
            machine.succeed(f"install -d -m 0750 -g {writer} /srv/swiss-address")
            machine.succeed(f"install -m 0640 -g {writer} ${delivery} /srv/swiss-address/delivery.zip")
            digest = machine.succeed("sha256sum /srv/swiss-address/delivery.zip").split()[0]
            machine.succeed("systemctl start swiss-address-import")
            verify(machine, digest)
            machine.succeed("systemctl start swiss-address-import")
            machine.succeed("echo corrupt >/srv/swiss-address/delivery.zip")
            machine.fail("systemctl start swiss-address-import")
            machine.succeed("systemctl reset-failed swiss-address-import")
            machine.succeed("systemctl restart swiss-address")
            verify(machine, digest)
            machine.succeed("/run/current-system/specialisation/reconfigured/bin/switch-to-configuration test")
            machine.succeed("test $(systemctl show swiss-address-import -p ActiveState --value) = inactive")
            verify(machine, digest)
            machine.reboot()
            verify(machine, digest)
            machine.succeed("test $(systemctl show swiss-address-import -p ActiveState --value) = inactive")

    sqlite.succeed("test $(stat -c %a /var/lib/swiss-address/directory.db) = 600")
    postgres.succeed("sudo -u swiss-address psql -d swiss-address-owner -c 'SELECT count(*) FROM swiss_address.r01'")
    postgres.fail("sudo -u swiss-address psql -d swiss-address-owner -c 'DELETE FROM swiss_address.r01 WHERE FALSE'")
    postgres.succeed("systemctl restart postgresql")
    postgres.wait_for_unit("postgresql.service")
    postgres.wait_until_succeeds("curl -fsS localhost:8786/api/v1/ready | grep -F '\"published\":true'")

    with subtest("Remote PostgreSQL with verified TLS and runtime credentials"):
        client.start(allow_reboot=True)
        client.wait_for_unit("multi-user.target")
        # Only the test driver's ephemeral exchange directory sees this
        # synthetic credential. Avoid password arguments, logs and test outputs.
        postgres.succeed(r"""set -eu
            umask 077
            cat /proc/sys/kernel/random/uuid > /tmp/shared/password
            cat /tmp/shared/password /tmp/shared/password | \
              sudo -u postgres setsid -w psql -X -v ON_ERROR_STOP=1 -c '\password "swiss-address"'
            cp /run/postgresql/server.crt /tmp/shared/server.crt""")
        client.succeed("install -Dm400 /tmp/shared/password /run/secrets/swiss-address-reader")
        client.succeed("systemctl start swiss-address")
        client.wait_for_open_port(8786)
        unavailable = "test $(curl -s -o /dev/null -w '%{http_code}' localhost:8786/api/v1/ready) = 503"
        client.succeed(unavailable)
        client.succeed("install -m444 /tmp/shared/server.crt /run/server.crt")
        client.succeed("systemctl restart swiss-address")
        verify(client, digest)
        postgres.succeed("""sudo -u postgres psql -XAtc "SELECT ssl FROM pg_stat_ssl JOIN pg_stat_activity USING(pid)
            WHERE application_name='swiss-address' AND client_addr IS NOT NULL" | grep -x t""")
        client.succeed("cat /proc/sys/kernel/random/uuid >/run/secrets/swiss-address-reader")
        client.succeed("systemctl restart swiss-address")
        client.wait_for_open_port(8786)
        client.succeed(unavailable)
        client.succeed("install -m400 /tmp/shared/password /run/secrets/swiss-address-reader")
        client.succeed("systemctl restart swiss-address")
        verify(client, digest)

        client.reboot()
        client.wait_for_unit("multi-user.target")
        client.succeed("install -Dm400 /tmp/shared/password /run/secrets/swiss-address-reader")
        client.succeed("install -m444 /tmp/shared/server.crt /run/server.crt")
        client.succeed("systemctl start swiss-address")
        verify(client, digest)

    # Use a small guest-only filesystem. No host filesystem or database
    # cluster directory is filled. The operator can still read the old data.
    with subtest("Disk exhaustion in the WAL and a PostgreSQL tablespace"):
        for machine, writer in [(sqlite, "swiss-address"), (postgres, "swiss-address-owner")]:
            machine.succeed("mkdir /limited && mount -t tmpfs -o size=16M tmpfs /limited")
            if machine is sqlite:
                machine.succeed("""
                    set -eu
                    systemctl stop swiss-address
                    cp -a /var/lib/swiss-address /limited/db
                    mount --bind /limited/db /var/lib/swiss-address
                    systemctl start swiss-address
                """)
                verify(machine, digest)
            else:
                machine.succeed("""
                    set -eu
                    install -d -m700 -o postgres /limited/db
                    sudo -u postgres psql -X -v ON_ERROR_STOP=1 -d swiss-address-owner \
                      -c "CREATE TABLESPACE limited LOCATION '/limited/db'" \
                      -c 'ALTER TABLE swiss_address.r06 SET TABLESPACE limited'
                """)
            machine.succeed(f"install -m0640 -g {writer} ${update} /srv/swiss-address/delivery.zip")
            machine.fail("dd if=/dev/zero of=/limited/fill bs=64K count=300 2>/run/fill.log")
            machine.succeed("grep -F 'No space left on device' /run/fill.log")
            machine.fail("systemctl start swiss-address-import")
            machine.succeed("rm /limited/fill")
            machine.succeed("systemctl reset-failed swiss-address-import")
            verify(machine, digest)
            machine.succeed("systemctl start swiss-address-import")
            machine.succeed("systemctl restart swiss-address")
            machine.wait_for_open_port(8786)
            edition = json.loads(machine.succeed("curl -fsS localhost:8786/api/v1/edition"))
            assert edition["id"] == machine.succeed("sha256sum /srv/swiss-address/delivery.zip").split()[0]
            assert edition["records"] == 5009
        verify_remote = json.loads(client.succeed("curl -fsS localhost:8786/api/v1/edition"))
        assert verify_remote == edition
  '';
}
