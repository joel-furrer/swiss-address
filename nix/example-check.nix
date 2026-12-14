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
  cli = evaluate [ ../examples/host/cli.nix ];
  reader = evaluate [ ../examples/nixos.nix ];
  writer = evaluate [ ../examples/nixos-importer.nix ];
  standalone = [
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
assert builtins.elem product.default cli.environment.systemPackages;
assert reader.services.swiss-address.package == product.swiss-address-headless;
assert
  reader.systemd.services.swiss-address.serviceConfig.LoadCredential
  == "db-password:/run/secrets/swiss-address-reader";
assert writer.systemd.services.swiss-address-import.serviceConfig.User == "chaddrw";
assert writer.systemd.services.swiss-address-import.wantedBy == [ ];
assert guest.services.swiss-address.package == product.default;
assert guest.virtualisation.oci-containers.containers.postdata.ports == [ "127.0.0.1:50000:50000" ];
assert direct.services.swiss-address.settings.listen == "192.168.56.109:8786";
assert builtins.match ".*--dport 8786.*" direct.networking.firewall.extraCommands != null;
assert builtins.isInt proxy.users.groups.nginx.gid;
assert nginx.forceSSL && nginx.locations."/".proxyPass == "http://127.0.0.1:8786";
assert proxy.services.swiss-address.settings.listen == "127.0.0.1:8786";
pkgs.runCommand "swiss-address-deployment-examples" { } ''
  ${product.default}/bin/swiss-address config check --config ${../examples/config.toml}
  touch "$out"
''
