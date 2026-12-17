{
  description = "Independent SwissAddress API and Db2 consumers";
  inputs.swiss-address.url = "github:joel-furrer/swiss-address";
  inputs.nixpkgs.follows = "swiss-address/nixpkgs";
  outputs =
    { nixpkgs, swiss-address, ... }:
    let
      system = "x86_64-linux";
      base = {
        fileSystems."/".device = "/dev/disk/by-label/consumer";
        fileSystems."/".fsType = "ext4";
        boot.loader.grub.devices = [ "nodev" ];
        system.stateVersion = "26.05";
      };
      reader = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          base
          swiss-address.nixosModules.default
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
      };
      dbModule = {
        imports = [ swiss-address.nixosModules.db2 ];
        services.swiss-address-db2 = {
          enable = true;
          acceptLicense = true;
          credentials.environmentFile = "/run/secrets/instance-env";
          credentials.readerPasswordFile = "/run/secrets/db-reader";
        };
      };
      database = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          base
          dbModule
        ];
      };
      combined = reader.extendModules {
        modules = [
          dbModule
          { services.swiss-address.database.host = nixpkgs.lib.mkForce "127.0.0.1"; }
        ];
      };
      inherit (reader) config;
      api = config.systemd.services.swiss-address;
    in
    {
      nixosConfigurations = { inherit reader database combined; };
      checks.${system} = {
        database = database.config.system.build.toplevel;
        combined = combined.config.system.build.toplevel;
        interface =
          assert
            database.config.virtualisation.docker.enable && !(database.config.systemd.services ? swiss-address);
          assert
            combined.config.systemd.services ? docker-postdata
            && combined.config.systemd.services ? swiss-address;
          assert
            !(builtins.elem "docker-postdata.service" combined.config.systemd.services.swiss-address.requires);
          assert
            combined.config.systemd.services.swiss-address.serviceConfig.LoadCredential
            == "db-password:/run/secrets/reader";
          assert config.services.swiss-address.settings.listen == "[::]:18080";
          assert config.networking.firewall.allowedTCPPorts == [ 18080 ];
          assert config.networking.firewall.interfaces.lan.allowedTCPPorts == [ 443 ];
          assert !config.virtualisation.docker.enable && !config.virtualisation.podman.enable;
          assert config.virtualisation.oci-containers.containers == { };
          assert
            nixpkgs.lib.filterAttrs (
              name: _: nixpkgs.lib.hasPrefix "swiss-address" name
            ) config.systemd.services == {
              swiss-address = api;
            };
          assert
            config.services.swiss-address.package == swiss-address.packages.${system}.swiss-address-headless;
          assert api.serviceConfig.LoadCredential == "db-password:/run/secrets/reader";
          assert !(api.environment ? DB2INSTANCE) && !(api.environment ? SWISS_ADDRESS_STATS_HELPER);
          config.system.build.toplevel;
      };
    };
}
