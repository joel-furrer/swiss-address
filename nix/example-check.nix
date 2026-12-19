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
  # Exercise the provider path contract without a decryption key or provider input.
  provider =
    namespace: example: path:
    let
      host = evaluate [
        example
        ({ lib, ... }: {
          options.${namespace}.secrets.swiss-address-db = {
            path = lib.mkOption {
              type = lib.types.str;
              default = path;
            };
            mode = lib.mkOption { type = lib.types.str; };
          };
        })
      ];
    in
    host.${namespace}.secrets.swiss-address-db.mode == "0400"
    && host.systemd.services.swiss-address.serviceConfig.LoadCredential == "db-password:${path}";
  sshReader = evaluate [ ../examples/nixos/rocky-ssh-reader.nix ];
  tls = evaluate [ ../examples/nixos/remote-tls.nix ];
  tlsDir = tls.systemd.services.swiss-address.environment.ODBCSYSINI;
  authorized = {
    services.swiss-address-db2.acceptLicense = true;
  };
  missingInput =
    example: overrides: message:
    lib.any (a: !a.assertion && lib.hasInfix message a.message)
      (evaluate [
        example
        overrides
      ]).assertions;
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
  guestWithImporter = evaluate (standalone ++ [ ../examples/nixos/import.nix ]);
  direct = evaluate (standalone ++ [ ../examples/greenfield/modules/web-private.nix ]);
  # Expose the actual NixOS-generated configuration to the sandbox syntax check.
  proxyHost = modules: evaluate (modules ++ [ { services.nginx.enableReload = true; } ]);
  proxy = proxyHost (standalone ++ [ ../examples/greenfield/modules/web-proxy.nix ]);
  loopback = proxyHost [
    ../examples/nixos/remote-tls.nix
    ../examples/nixos/proxy.nix
  ];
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
assert sshReader.services.swiss-address.database.host == "127.0.0.1";
assert sshReader.services.swiss-address.database.dsn == "SwissAddressTunnel";
assert sshReader.networking.firewall.allowedTCPPorts == [ ];
assert builtins.elem "swiss-address-tunnel.service" sshReader.systemd.services.swiss-address.wants;
assert lib.hasInfix "-o StrictHostKeyChecking=yes"
  sshReader.systemd.services.swiss-address-tunnel.serviceConfig.ExecStart;
assert builtins.elem product.default cli.environment.systemPackages;
assert product.default == product.swiss-address;
assert self.apps.${system}.default.program == "${product.default}/bin/swiss-address";
assert provider "sops" ../examples/nixos/sops.nix "/run/secrets/reader";
assert provider "age" ../examples/nixos/agenix.nix "/run/agenix/reader";
assert missingInput ../examples/nixos/db2.nix { } "acceptLicense";
assert missingInput ../examples/nixos/scheduled-import.nix authorized "expectedSha256";
assert missingInput ../examples/nixos/restore.nix authorized "backupSet";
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
assert builtins.elem product.postdata-tools guest.environment.systemPackages;
assert guest.systemd.services.swiss-address.environment.DB2INSTANCE == "db2cli";
assert
  guest.systemd.services.swiss-address.serviceConfig.LoadCredential
  == "db-password:/var/lib/postdata-private/reader";
assert guest.virtualisation.oci-containers.containers.postdata.ports == [ "127.0.0.1:50000:50000" ];
assert guestWithImporter.systemd.services ? swiss-address-import;
assert
  guestWithImporter.services.swiss-address-db2.credentials
  == guest.services.swiss-address-db2.credentials;
assert
  guestWithImporter.systemd.services.swiss-address.serviceConfig.LoadCredential
  == guest.systemd.services.swiss-address.serviceConfig.LoadCredential;
assert direct.services.swiss-address.settings.listen == "192.168.56.109:8786";
assert builtins.match ".*--dport 8786.*" direct.networking.firewall.extraCommands != null;
assert builtins.isInt proxy.users.groups.nginx.gid;
assert nginx.forceSSL && nginx.locations."/".proxyPass == "http://127.0.0.1:8786";
assert lib.hasInfix "access_log off;" proxy.services.nginx.commonHttpConfig;
assert lib.hasInfix "allow 192.168.56.1/32;" nginx.locations."/".extraConfig;
assert lib.hasInfix "proxy_pass_request_headers off;" nginx.locations."/".extraConfig;
assert proxy.services.swiss-address.settings.listen == "127.0.0.1:8786";
pkgs.runCommand "swiss-address-deployment-examples" { } ''
  # The throwaway key exists only in the build sandbox. Never install it.
  umask 077
  ${pkgs.openssl}/bin/openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -nodes -days 1 -subj /CN=swiss-address.example.test -keyout key.pem -out fullchain.pem
  localConfig=${loopback.environment.etc."nginx/nginx.conf".source}
  guestConfig=${proxy.environment.etc."nginx/nginx.conf".source}
  grep -F 'listen 127.0.0.1:443 ssl' "$localConfig"
  grep -F 'listen 192.168.56.109:443 ssl' "$guestConfig"
  grep -F 'listen 192.168.56.109:80 ' "$guestConfig"
  for file in "$localConfig" "$guestConfig"; do
    # nginx -t opens the sockets. Use unprivileged ports on the sandbox loopback.
    sed -e "s|/var/lib/swiss-address-tls/|$PWD/|g" -e "s|/run/nginx/|$PWD/|g" \
      -e 's/listen [0-9.]*:443 /listen 127.0.0.1:8443 /' \
      -e 's/listen [0-9.]*:80 /listen 127.0.0.1:8080 /' "$file" > nginx.conf
    ${proxy.services.nginx.package}/bin/nginx -t -e stderr -c "$PWD/nginx.conf"
  done
  rm key.pem
  grep -Fx 'Driver=/opt/ibm/db2/V12.1/lib64/libdb2o.so' ${tlsDir}/odbcinst.ini
  grep -F 'host="db2.internal.example.ch" port="50001"' ${tlsDir}/db2dsdriver.cfg
  grep -F 'name="SecurityTransportMode" value="SSL"' ${tlsDir}/db2dsdriver.cfg
  grep -F 'name="SSLClientHostnameValidation" value="Basic"' ${tlsDir}/db2dsdriver.cfg
  grep -F 'name="SSLServerCertificate" value="/etc/ssl/swiss-address/db2-ca.pem"' ${tlsDir}/db2dsdriver.cfg
  if grep -F 'port="50000"' ${tlsDir}/db2dsdriver.cfg; then exit 1; fi
  for program in ${product.default} ${product.swiss-address-headless}; do
    env -i PATH= "$program/bin/swiss-address" --version
    env -i PATH= "$program/bin/swiss-address" config check
  done
  ${product.default}/bin/swiss-address config check --config ${../examples/config.toml}
  ${product.default}/bin/swiss-address config check --config ${customToml}
  ${pkgs.python3}/bin/python3 -c 'import sys,tomllib; assert tomllib.load(open(sys.argv[1],"rb"))["listen"] == "[2001:db8::21]:7654"' ${customToml}
  touch "$out"
''
