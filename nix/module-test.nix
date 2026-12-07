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
    imports = [ module ];
    services.swiss-address = {
      enable = true;
      settings = {
        listen = "127.0.0.1:19091";
        database = "POSTTEST";
      };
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
    systemd.tmpfiles.rules = [ "f /run/test-reader 0400 root root - test-reader" ];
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
    machine.succeed("systemctl stop swiss-address")
    machine.wait_for_closed_port(19091)
  '';
}
