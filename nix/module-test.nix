{ pkgs, module }:
pkgs.testers.runNixOSTest {
  name = "swiss-address-headless";
  globalTimeout = 300;
  requiredFeatures.kvm = false;
  nodes.machine = { lib, ... }: {
    virtualisation = {
      vlans = lib.mkForce [ ];
      qemu.networkingOptions = lib.mkOverride 40 [ "-nic none" ];
      qemu.options = [ "-machine accel=tcg" ];
    };
    networking.useDHCP = false; # This disconnected guest has no network interface to configure.
    imports = [ module ];
    services.swiss-address = {
      enable = true;
      settings = {
        listen = "127.0.0.1:19091";
        database = "POSTTEST";
      };
      database.host = "db.example.test";
      odbc.driverLibrary = "/opt/disconnected/lib/libdb2o.so";
      importer = {
        enable = true;
        archive = "/run/synthetic-source.zip";
        clpDirectory = "/opt/ibm/bin";
        instance = "db2test";
        statisticsHelper = "/opt/test/refresh";
      };
      passwordFile = "/run/test-reader";
    };
    # Synthetic credential exists only inside the disposable guest.
    systemd.services.test-reader-credential = {
      requiredBy = [ "swiss-address.service" ];
      before = [ "swiss-address.service" ];
      serviceConfig.Type = "oneshot";
      serviceConfig.RemainAfterExit = true;
      script = ''
        umask 077
        cat /proc/sys/kernel/random/uuid > /run/test-reader
      '';
    };
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("swiss-address.service")
    machine.wait_for_open_port(19091)
    machine.succeed("test $(ps -o user= -p $(systemctl show -p MainPID --value swiss-address)) = swiss-address")
    machine.succeed("tr '\\0' '\\n' </proc/$(systemctl show -p MainPID --value swiss-address)/environ | grep -qx 'SWISS_ADDRESS_PASSWORD_FILE=/run/credentials/swiss-address.service/db-password'")
    machine.succeed("test $(systemctl show -p LoadState --value swiss-address-import) = loaded")
    machine.succeed("test $(systemctl show -p ActiveState --value swiss-address-import) = inactive")
    machine.succeed("curl -fsS localhost:19091/api/v1/live | grep true")
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' localhost:19091/) = 404")
    machine.succeed("test $(curl -s -o /dev/null -w '%{http_code}' localhost:19091/api/v1/ready) = 503")
    # Replacing the source does not change credentials in an already running unit.
    machine.succeed("""umask 077
      pid=$(systemctl show -p MainPID --value swiss-address)
      credential=/run/credentials/swiss-address.service/db-password
      test "$(stat -c '%a:%u' /run/test-reader)" = 600:0
      cmp -s /run/test-reader "/proc/$pid/root$credential"
      cp /run/test-reader /run/old-reader
      cat /proc/sys/kernel/random/uuid > /run/test-reader.new
      mv -T /run/test-reader.new /run/test-reader
      cmp -s /run/old-reader "/proc/$pid/root$credential"
      test "$pid" = "$(systemctl show -p MainPID --value swiss-address)"
      systemctl restart swiss-address
      next=$(systemctl show -p MainPID --value swiss-address)
      test "$pid" != "$next"
      cmp -s /run/test-reader "/proc/$next/root$credential" """)
    machine.wait_for_open_port(19091)
    # A missing source fails in systemd. Malformed contents reach the Rust validator.
    machine.succeed("systemctl stop swiss-address && mv /run/test-reader /run/rotated-reader")
    machine.fail("systemctl start swiss-address")
    machine.succeed("""systemctl stop swiss-address
      umask 077
      cat /run/{old,rotated}-reader > /run/test-reader
      systemctl reset-failed swiss-address
      systemctl start swiss-address""")
    machine.wait_until_succeeds("journalctl -u swiss-address -o cat | grep -F 'password_file must contain one nonempty UTF-8 line' >/dev/null", timeout=30)
    machine.succeed("""systemctl stop swiss-address
      mv -T /run/rotated-reader /run/test-reader
      systemctl reset-failed swiss-address
      systemctl start swiss-address""")
    machine.wait_for_open_port(19091)
    machine.succeed("systemctl show -p MainPID --value swiss-address > /run/old-pid && systemctl kill --kill-whom=main --signal=SIGKILL swiss-address")
    machine.wait_until_succeeds("pid=$(systemctl show -p MainPID --value swiss-address); test \"$pid\" -gt 0 && test \"$pid\" != \"$(cat /run/old-pid)\" && curl -fsS localhost:19091/api/v1/live | grep true", timeout=45)
    # Only the guest knows the sentinel. Keep matches and raw environment out of test logs.
    machine.succeed("""pid=$(systemctl show -p MainPID --value swiss-address)
      unit=$(systemctl show -p FragmentPath --value swiss-address)
      config=$(tr '\\0' '\\n' </proc/$pid/cmdline | tail -1)
      directory=$(tr '\\0' '\\n' </proc/$pid/environ | sed -n 's/^ODBCSYSINI=//p')
      test -s /run/test-reader && test -n "$directory" || exit 1
      umask 077
      journalctl -u swiss-address > /run/test-reader-journal || exit 1
      status=0
      grep -Fa -f /run/old-reader -f /run/test-reader "$unit" "$config" "$directory"/{odbc.ini,odbcinst.ini,db2dsdriver.cfg} /proc/$pid/{cmdline,environ} /run/test-reader-journal >/dev/null || status=$?
      test "$status" -eq 1""")
    machine.succeed("systemctl stop swiss-address")
    machine.wait_for_closed_port(19091)
  '';
}
