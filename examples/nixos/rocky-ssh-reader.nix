{ inputs, pkgs, ... }:
let
  # Replace these site values with the approved Rocky endpoint and identities.
  rockyHost = "192.0.2.10";
  forwardUser = "sarcfwd";
  databasePort = 25010;
  localPort = 25110;
  privateDir = "/var/lib/swiss-address-credentials";
in
{
  imports = [
    inputs.swiss-address.nixosModules.default
    ./ibm-client-runtime.nix
  ];

  services.swiss-address = {
    enable = true;
    settings.demo = true;
    listen.address = "127.0.0.1";
    openFirewall = false;
    database = {
      name = "SARC1Q";
      user = "SARCREAD";
      host = "127.0.0.1";
      port = localPort;
      # Longer than a Db2 catalogue alias, so a local catalogue entry cannot win.
      dsn = "SwissAddressTunnel";
      passwordFile = "${privateDir}/reader-password";
    };
    odbc.driverLibrary = "/opt/ibm/db2/V12.1/lib64/libdb2o.so";
  };

  systemd.services.swiss-address = {
    wants = [ "swiss-address-tunnel.service" ];
    after = [ "swiss-address-tunnel.service" ];
  };

  systemd.services.swiss-address-tunnel = {
    description = "Private SSH forward to the Rocky Db2 loopback listener";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = {
      Type = "exec";
      DynamicUser = true;
      LoadCredential = [
        "identity:${privateDir}/forward_key"
        "known-hosts:${privateDir}/known_hosts"
      ];
      ExecStart = builtins.concatStringsSep " " [
        "${pkgs.openssh}/bin/ssh -F /dev/null -NT"
        "-o BatchMode=yes -o IdentitiesOnly=yes -o IdentityAgent=none"
        "-o ForwardAgent=no -o StrictHostKeyChecking=yes -o UpdateHostKeys=no"
        "-o GlobalKnownHostsFile=/dev/null -o UserKnownHostsFile=%d/known-hosts"
        "-o ConnectTimeout=10 -o ExitOnForwardFailure=yes"
        "-o ServerAliveInterval=15 -o ServerAliveCountMax=3"
        "-i %d/identity -L 127.0.0.1:${toString localPort}:127.0.0.1:${toString databasePort}"
        "${forwardUser}@${rockyHost}"
      ];
      Restart = "always";
      RestartSec = "10s";
      NoNewPrivileges = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      PrivateTmp = true;
      UMask = "0077";
    };
  };
}
