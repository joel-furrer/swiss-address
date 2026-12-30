{
  description = "Independent SwissAddress consumers, evaluated without an overlay";
  inputs.swiss-address.url = "github:joel-furrer/swiss-address";
  inputs.nixpkgs.follows = "swiss-address/nixpkgs";
  outputs =
    inputs@{ nixpkgs, swiss-address, ... }:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
      packages = swiss-address.packages.${system};
      app = swiss-address.nixosModules.default;
      example = name: swiss-address + "/examples/nixos/${name}.nix";
      host =
        modules:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = modules ++ [
            {
              fileSystems."/" = {
                device = "/dev/disk/by-label/consumer";
                fsType = "ext4";
              };
              boot.loader.grub.devices = [ "nodev" ];
              system.stateVersion = "26.05";
              nixpkgs.config.allowUnfree = false;
            }
          ];
        };
      # Evaluation only. This fixture cannot load an image or provision a database.
      fixture = {
        services.swiss-address-db2.acceptLicense = true;
      };
      hosts = {
        sqlite = host [ (example "sqlite") ];
        postgres = host [ (example "postgres") ];
        postgres-remote = host [ (example "postgres-remote") ];
        reader = host [
          app
          {
            services.swiss-address = {
              enable = true;
              listen.address = "::";
              listen.port = 18080;
              openFirewall = true;
              odbc.driverLibrary = "/opt/ibm/lib64/libdb2o.so";
              database = {
                host = "db.example.test";
                passwordFile = "/run/secrets/reader";
              };
            };
            networking.firewall.interfaces.lan.allowedTCPPorts = [ 443 ];
          }
        ];
        database = host [
          (example "db2")
          fixture
        ];
        combined = host [
          (example "combined")
          fixture
          { services.swiss-address-db2.credentials.readerPasswordFile = lib.mkForce "/run/secrets/reader"; }
        ];
        remote = host [ (example "remote") ];
        tls = host [ (example "remote-tls") ];
        external = host [ (swiss-address + "/examples/nixos.nix") ];
        importer = host [ (swiss-address + "/examples/nixos-importer.nix") ];
        maintenance = host [
          (example "migrate")
          (example "statistics")
          (example "backup")
          fixture
        ];
        schedule = host [
          (example "scheduled-import")
          fixture
          { services.swiss-address.importer.expectedSha256 = lib.concatStrings (lib.replicate 64 "a"); }
        ];
        restore = host [
          (example "restore")
          fixture
          {
            services.swiss-address.recovery = {
              backupSet = "set.abcdefgh";
              timestamp = "20401102113000";
            };
          }
        ];
        proxy = host [
          (example "remote-tls")
          (example "proxy")
        ];
        cli = host [ (swiss-address + "/examples/host/cli.nix") ];
        override = host [
          (example "remote")
          ({ pkgs, ... }: {
            services.swiss-address = {
              package = packages.default;
              odbc.driverLibrary = null;
              # Exercise the package interface only. No driver is loaded.
              odbc.driverPackage = pkgs.emptyDirectory;
            };
          })
        ];
        disabled = host [
          app
          swiss-address.nixosModules.db2
        ];
      };
      check =
        machine: verify:
        assert verify machine.config;
        machine.config.system.build.toplevel;
      noEngine =
        c:
        !c.virtualisation.docker.enable
        && !c.virtualisation.podman.enable
        && c.virtualisation.oci-containers.containers == { };
      jobs = c: builtins.filter (lib.hasPrefix "swiss-address") (builtins.attrNames c.systemd.services);
      readerOnly =
        c:
        noEngine c
        && jobs c == [ "swiss-address" ]
        && !c.services.nginx.enable
        && c.security.acme.certs == { }
        && c.services.swiss-address.package == packages.swiss-address-headless;
    in
    {
      nixosConfigurations = hosts;
      checks.${system} = {
        sqlite = check hosts.sqlite (
          c:
          noEngine c
          && !c.services.postgresql.enable
          && c.services.swiss-address.package == packages.swiss-address-sqlite-headless
          && !(c.systemd.services.swiss-address.environment ? ODBCINI)
          && !(c.systemd.services.swiss-address.serviceConfig ? LoadCredential)
          && c.systemd.services.swiss-address-import.serviceConfig.User == "swiss-address"
          && c.systemd.services.swiss-address-import.wantedBy == [ ]
          && c.systemd.services.swiss-address-migrate.wantedBy == [ ]
        );
        postgres = check hosts.postgres (
          c:
          noEngine c
          && c.services.postgresql.enable
          && c.services.swiss-address.package == packages.swiss-address-postgres-headless
          && builtins.elem "postgresql-setup.service" c.systemd.services.swiss-address.after
          && !(c.systemd.services.swiss-address.serviceConfig ? LoadCredential)
          && c.systemd.services.swiss-address-migrate.serviceConfig.User == "swiss-address-owner"
          && c.systemd.services.swiss-address-import.serviceConfig.User == "swiss-address-owner"
        );
        postgres-remote = check hosts.postgres-remote (
          c:
          noEngine c
          && !c.services.postgresql.enable
          && jobs c == [ "swiss-address" ]
          && !(c.systemd.services.swiss-address.environment ? ODBCINI)
          &&
            c.systemd.services.swiss-address.serviceConfig.LoadCredential
            == "db-password:/run/secrets/swiss-address-reader"
        );
        interface = check hosts.reader (
          c:
          let
            api = c.systemd.services.swiss-address;
          in
          readerOnly c
          && c.services.swiss-address.settings.listen == "[::]:18080"
          && c.networking.firewall.allowedTCPPorts == [ 18080 ]
          && c.networking.firewall.interfaces.lan.allowedTCPPorts == [ 443 ]
          && api.serviceConfig.LoadCredential == "db-password:/run/secrets/reader"
          && !(api.environment ? DB2INSTANCE)
          && !(api.environment ? SWISS_ADDRESS_STATS_HELPER)
        );
        database = check hosts.database (
          c:
          c.virtualisation.docker.enable
          && jobs c == [ ]
          && c.systemd.services ? docker-postdata
          && c.virtualisation.oci-containers.containers.postdata.ports == [ "127.0.0.1:50000:50000" ]
          && c.networking.firewall.allowedTCPPorts == [ ]
        );
        combined = check hosts.combined (
          c:
          c.systemd.services ? docker-postdata
          && c.systemd.services ? swiss-address
          && c.services.swiss-address.package == packages.swiss-address-headless
          && c.services.swiss-address.database.host == "127.0.0.1"
          && !(builtins.elem "docker-postdata.service" c.systemd.services.swiss-address.requires)
          &&
            c.systemd.services.swiss-address.serviceConfig.LoadCredential == "db-password:/run/secrets/reader"
          && c.systemd.services.swiss-address-provision.wantedBy == [ ]
          && c.systemd.services.swiss-address-migrate.wantedBy == [ ]
          && c.systemd.services.swiss-address-import.wantedBy == [ ]
          && !(c.systemd.timers ? swiss-address-import || c.systemd.timers ? swiss-address-backup)
        );
        remote = check hosts.remote (
          c:
          readerOnly c
          && c.services.swiss-address.odbc.mode == "managed"
          && c.services.swiss-address.database.port == 50000
          &&
            c.systemd.services.swiss-address.serviceConfig.LoadCredential
            == "db-password:/run/secrets/swiss-address-db"
        );
        tls = check hosts.tls (
          c:
          readerOnly c
          && c.services.swiss-address.database.tls.enable
          && c.services.swiss-address.database.port == 50001
        );
        external = check hosts.external (
          c:
          readerOnly c
          && c.services.swiss-address.odbc.mode == "external"
          && c.systemd.services.swiss-address.environment.ODBCSYSINI == "/etc/swiss-address"
        );
        importer = check hosts.importer (
          c:
          noEngine c
          && jobs c == [ "swiss-address-import" ]
          && c.systemd.services.swiss-address-import.serviceConfig.User == "chaddrw"
          && !(c.systemd.timers ? swiss-address-import)
        );
        maintenance = check hosts.maintenance (
          c:
          !(c.systemd.services ? swiss-address)
          && !(c.systemd.timers ? swiss-address-backup)
          && lib.all (unit: c.systemd.services."swiss-address-${unit}".wantedBy == [ ]) [
            "migrate"
            "statistics"
            "backup"
          ]
        );
        schedule = check hosts.schedule (
          c:
          jobs c == [ "swiss-address-import" ]
          && !c.systemd.timers.swiss-address-import.timerConfig.Persistent
        );
        restore = check hosts.restore (
          c:
          jobs c == [ "swiss-address-restore-database" ]
          && c.systemd.services.swiss-address-restore-database.wantedBy == [ ]
        );
        proxy = check hosts.proxy (
          c:
          let
            vhost = c.services.nginx.virtualHosts."swiss-address.example.test";
          in
          noEngine c
          && c.services.nginx.enable
          && vhost.onlySSL
          && !vhost.enableACME
          && vhost.listenAddresses == [ "127.0.0.1" ]
          && vhost.locations."/".proxyPass == "http://127.0.0.1:8786"
          && lib.hasInfix "access_log off;" vhost.extraConfig
          && lib.hasInfix "deny all;" vhost.locations."/".extraConfig
          && c.networking.firewall.allowedTCPPorts == [ ]
        );
        cli = check hosts.cli (
          c: noEngine c && jobs c == [ ] && builtins.elem packages.default c.environment.systemPackages
        );
        override = check hosts.override (
          c:
          noEngine c
          && c.services.swiss-address.package == packages.default
          && c.services.swiss-address.odbc.driverPackage != null
          && lib.hasPrefix "${packages.default}/bin/swiss-address serve " c.systemd.services.swiss-address.serviceConfig.ExecStart
        );
        disabled = check hosts.disabled (
          c:
          noEngine c
          && jobs c == [ ]
          && !(c.users.users ? swiss-address)
          && c.networking.firewall.allowedTCPPorts == [ ]
        );
      };
    };
}
