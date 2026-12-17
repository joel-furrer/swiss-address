{
  pkgs,
  module,
  useKvm ? false,
}:
pkgs.testers.runNixOSTest {
  name = "swiss-address-remote-transport";
  globalTimeout = 600;
  requiredFeatures.kvm = useKvm;
  defaults = { lib, ... }: {
    networking.useDHCP = false;
    virtualisation = {
      vlans = lib.mkForce [ 1 ];
      # Keep the test driver's private VLAN. Omit the default user-mode uplink.
      qemu.networkingOptions = lib.mkOverride 40 [ ];
      cores = lib.mkDefault (if useKvm then 1 else 2);
      qemu.options = [ "-machine accel=${if useKvm then "kvm" else "tcg"}" ];
    };
  };
  nodes.api = {
    imports = [ module ];
    services.swiss-address = {
      enable = true;
      listen = {
        address = "0.0.0.0";
        port = 18080;
      };
      openFirewall = true;
      database.dsn = "Transport";
      settings.login_seconds = 2;
    };
    environment.etc."swiss-address/odbc.ini".source = (pkgs.formats.ini { }).generate "transport.ini" {
      Transport = {
        Driver = "${pkgs.psqlodbc}/${pkgs.psqlodbc.driver}";
        Servername = "peer";
        Port = 50000;
        Database = "fixture";
        SSLmode = "disable";
      };
    };
  };
  nodes.peer = {
    networking.firewall.allowedTCPPorts = [ 50000 ];
    # Accept and close. Socket activation counts actual connections from the reader.
    systemd.sockets.transport.socketConfig = {
      ListenStream = "0.0.0.0:50000";
      Accept = true;
    };
    systemd.services."transport@".serviceConfig = {
      ExecStart = "${pkgs.coreutils}/bin/true";
      StandardInput = "socket";
    };
  };
  testScript = ''
    api.start()
    api.wait_for_unit("swiss-address.service")
    api.wait_for_open_port(18080)
    pid = api.succeed("systemctl show -p MainPID --value swiss-address")
    peer.start()
    peer.wait_for_unit("multi-user.target")
    peer.wait_until_succeeds("curl -4fsS --max-time 5 http://api:18080/api/v1/live | grep true", timeout=30)
    def unavailable():
        status = peer.succeed("curl -4sS --max-time 20 -o /dev/null -w '%{http_code}' http://api:18080/api/v1/ready")
        assert status == "503", status

    unavailable()
    for _ in range(2):
        peer.succeed("systemctl start transport.socket")
        before = int(peer.succeed("systemctl show -p NAccepted --value transport.socket"))
        unavailable()
        assert int(peer.succeed("systemctl show -p NAccepted --value transport.socket")) > before
        peer.succeed("systemctl stop transport.socket")
        unavailable()
    assert api.succeed("systemctl show -p MainPID --value swiss-address") == pid
    peer.succeed("curl -4fsS --max-time 5 http://api:18080/api/v1/live | grep true")
  '';
}
