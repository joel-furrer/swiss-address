{ self, pkgs }:
let
  inherit (pkgs) lib;
  base = {
    enable = true;
    acceptLicense = true;
    credentials = {
      environmentFile = "/run/secrets/environment";
      readerPasswordFile = "/run/secrets/reader";
    };
  };
  evaluate =
    changes:
    (lib.evalModules {
      specialArgs = { inherit pkgs; };
      modules = [
        self.nixosModules.db2
        {
          options =
            lib.genAttrs [ "environment" "systemd" "virtualisation" ] (
              _: lib.mkOption { type = lib.types.attrs; }
            )
            // {
              assertions = lib.mkOption { type = lib.types.listOf lib.types.unspecified; };
            };
          config.services.swiss-address-db2 = lib.recursiveUpdate base changes;
        }
      ];
    }).config;
  valid =
    changes:
    let
      c = evaluate changes;
    in
    (builtins.tryEval (
      builtins.deepSeq c.services.swiss-address-db2 (lib.all (a: a.assertion) c.assertions)
    )).value;
  disabled =
    (pkgs.nixos {
      imports = [
        self.nixosModules.db2
        self.nixosModules.default
      ];
    }).config;
  database =
    (pkgs.nixos {
      imports = [ self.nixosModules.db2 ];
      services.swiss-address-db2 = base;
    }).config;
  unit = database.systemd.services.docker-postdata;
  container = database.virtualisation.oci-containers.containers.postdata;
in
assert valid { };
assert valid { listenAddress = "::1"; };
assert valid {
  listenAddress = "::";
  allowExternal = true;
  port = 50003;
};
assert lib.all (s: !(valid s)) [
  { acceptLicense = false; }
  { image = "icr.io/db2_community/db2:latest"; }
  { profile = "untested"; }
  { imagePolicy = "always"; }
  { listenAddress = "0.0.0.0"; }
  { listenAddress = "localhost"; }
  { port = 0; }
  { credentials.environmentFile = null; }
  { credentials.readerPasswordFile = base.credentials.environmentFile; }
  { credentials.readerPasswordFile = "/nix/store/plaintext"; }
  { storage.workDirectory = "/srv/postdata/database/work"; }
  { storage.workDirectory = "/etc"; }
  { storage.workDirectory = "/srv/postdata/../work"; }
  { storage.mountPoints = [ "/other" ]; }
  { resources.cpus = 0; }
  { resources.shmMiB = 8192; }
  { health.timeoutSec = 0; }
  { startupTimeoutSec = 5; }
];
assert !disabled.virtualisation.docker.enable && !(disabled.systemd.services ? docker-postdata);
assert
  disabled.virtualisation.oci-containers.containers == { }
  && disabled.networking.firewall.allowedTCPPorts == [ ];
assert !lib.any (lib.hasInfix "swiss-address-db2") disabled.systemd.tmpfiles.rules;
assert database.virtualisation.docker.enable && !(database.systemd.services ? swiss-address);
assert !(database.systemd.services ? swiss-address-import) && !database.services.nginx.enable;
assert
  database.networking.firewall.allowedTCPPorts == [ ]
  && !(lib.any (lib.hasInfix "postdata") (builtins.attrNames database.systemd.timers));
assert
  container.pull == "never"
  && container.imageFile == null
  && container.ports == [ "127.0.0.1:50000:50000" ];
assert
  container.privileged
  && container.volumes == [ ]
  && !lib.any (lib.hasInfix "src=/nix/store,dst=") container.extraOptions;
assert
  lib.elem "multi-user.target" unit.wantedBy
  && lib.elem "docker.service" unit.wantedBy
  && lib.elem "docker.service" unit.requisite
  && lib.elem "docker.service" unit.partOf;
assert unit.serviceConfig.ExecStartPre == [ ] && unit.serviceConfig.TimeoutStartSec == 600;
pkgs.runCommand "swiss-address-db2-module" { } ''touch "$out"''
