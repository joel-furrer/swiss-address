{ pkgs, self }:
let
  system = pkgs.stdenv.hostPlatform.system;
  inputs.swiss-address = self;
  evaluate =
    modules:
    (self.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = { inherit inputs; };
      modules = modules ++ [ { system.stateVersion = "26.05"; } ];
    }).config;
  disabled = evaluate [
    self.nixosModules.default
    { services.swiss-address.openFirewall = true; }
  ];
  custom = evaluate [
    self.nixosModules.default
    {
      services.swiss-address = {
        enable = true;
        package = product.default;
        listen = {
          address = "2001:db8::21";
          port = 7654;
        };
      };
    }
  ];
  customUnit = custom.systemd.services.swiss-address;
  customToml = lib.last (lib.splitString " " customUnit.serviceConfig.ExecStart);
  inherit (pkgs) lib;
  cli = evaluate [ ../examples/host/cli.nix ];
  reader = evaluate [ ../examples/nixos.nix ];
  writer = evaluate [ ../examples/nixos-importer.nix ];
  remote = evaluate [
    self.nixosModules.default
    {
      services.swiss-address = {
        enable = true;
        database = {
          host = "db.example.test";
          useSystemdCredential = true;
        };
        odbc.driverLibrary = "/opt/ibm/lib64/libdb2o.so";
      };
      systemd.services.swiss-address.serviceConfig.LoadCredentialEncrypted =
        "db-password:/run/reader.cred";
    }
  ];
  standalone = [
    { services.swiss-address-db2.acceptLicense = true; }
    ../examples/greenfield/modules/foundation.nix
    ../examples/greenfield/modules/admin.nix
    ../examples/greenfield/modules/db2.nix
    ../examples/greenfield/modules/ibm-client.nix
    ../examples/greenfield/modules/swiss-address.nix
  ];
  guest = evaluate standalone;
  direct = evaluate (standalone ++ [ ../examples/greenfield/modules/web-private.nix ]);
  proxy = evaluate (standalone ++ [ ../examples/greenfield/modules/web-proxy.nix ]);
  product = self.packages.${system};
  nginx = proxy.services.nginx.virtualHosts."swiss-address.example.test";
in
assert
  !(disabled.systemd.services ? swiss-address || disabled.systemd.services ? swiss-address-import);
assert
  !(disabled.users.users ? swiss-address) && disabled.networking.firewall.allowedTCPPorts == [ ];
assert !disabled.virtualisation.docker.enable && !disabled.virtualisation.podman.enable;
assert lib.hasPrefix "${product.default}/bin/swiss-address serve "
  customUnit.serviceConfig.ExecStart;
assert custom.networking.firewall.allowedTCPPorts == [ ];
assert
  builtins.elem "network-online.target" customUnit.wants
  && builtins.elem "network-online.target" customUnit.after;
assert !(builtins.elem "network-online.target" remote.systemd.services.swiss-address.wants);
assert builtins.elem "multi-user.target" customUnit.wantedBy;
assert builtins.elem product.default cli.environment.systemPackages;
assert reader.services.swiss-address.package == product.swiss-address-headless;
assert
  reader.systemd.services.swiss-address.serviceConfig.LoadCredential
  == "db-password:/run/secrets/swiss-address-reader";
assert writer.systemd.services.swiss-address-import.serviceConfig.User == "chaddrw";
assert writer.systemd.services.swiss-address-import.wantedBy == [ ];
assert !(writer.systemd.services.swiss-address-import.serviceConfig ? LoadCredential);
assert !(writer.systemd.services.swiss-address-import.environment ? SWISS_ADDRESS_PASSWORD_FILE);
assert remote.services.swiss-address.package == reader.services.swiss-address.package;
assert !remote.virtualisation.docker.enable && !remote.virtualisation.podman.enable;
assert remote.virtualisation.oci-containers.containers == { };
assert !(remote.systemd.services ? swiss-address-import);
assert
  remote.systemd.services.swiss-address.serviceConfig.LoadCredentialEncrypted
  == "db-password:/run/reader.cred";
assert !(remote.systemd.services.swiss-address.serviceConfig ? LoadCredential);
assert guest.services.swiss-address.package == product.default;
assert guest.virtualisation.oci-containers.containers.postdata.ports == [ "127.0.0.1:50000:50000" ];
assert direct.services.swiss-address.settings.listen == "192.168.56.109:8786";
assert builtins.match ".*--dport 8786.*" direct.networking.firewall.extraCommands != null;
assert builtins.isInt proxy.users.groups.nginx.gid;
assert nginx.forceSSL && nginx.locations."/".proxyPass == "http://127.0.0.1:8786";
assert proxy.services.swiss-address.settings.listen == "127.0.0.1:8786";
pkgs.runCommand "swiss-address-deployment-examples" { } ''
  ${product.default}/bin/swiss-address config check --config ${../examples/config.toml}
  ${product.default}/bin/swiss-address config check --config ${customToml}
  ${pkgs.python3}/bin/python3 -c 'import sys,tomllib; assert tomllib.load(open(sys.argv[1],"rb"))["listen"] == "[2001:db8::21]:7654"' ${customToml}
  touch "$out"
''
