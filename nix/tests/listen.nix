{ pkgs }:
let
  inherit (pkgs) lib;
  # Evaluate just the owning module to exercise both valid and failing merges.
  evaluate =
    settings:
    (lib.evalModules {
      modules = [
        ../modules/listen.nix
        {
          options.services.swiss-address.enable = lib.mkEnableOption "the API";
          options.networking.firewall.allowedTCPPorts = lib.mkOption {
            type = lib.types.listOf lib.types.port;
            default = [ ];
          };
          options.assertions = lib.mkOption {
            type = lib.types.listOf lib.types.attrs;
            default = [ ];
          };
          config.services.swiss-address = {
            enable = true;
          }
          // settings;
        }
      ];
    }).config;
  socket = s: (evaluate s).services.swiss-address.settings.listen;
  rules = s: (evaluate s).networking.firewall.allowedTCPPorts;
  acceptable =
    s:
    let
      cfg = evaluate s;
    in
    (builtins.tryEval (
      builtins.deepSeq cfg.services.swiss-address.settings.listen (
        lib.all (a: a.assertion) cfg.assertions
      )
    )).value;
  old = value: { settings.listen = value; };
in
assert socket { } == "127.0.0.1:8786";
assert socket (old "0.0.0.0:000000") == "0.0.0.0:0";
assert
  socket {
    listen.address = "::";
    listen.port = 0;
  } == "[::]:0";
assert socket (old "[fe80::1%0003]:999") == "[fe80::1%0003]:999";
assert
  socket ((old "[::ffff:192.0.2.1]:099") // { listen.address = "0:0:0:0:0:ffff:c000:201"; })
  == "[0:0:0:0:0:ffff:c000:201]:99";
assert
  socket ((old "[fe80::1%001]:44") // { listen.address = "FE80:0:0::1%1"; }) == "[FE80:0:0::1%1]:44";
assert socket ((old (lib.mkDefault "0.0.0.0:7")) // { listen.port = 8786; }) == "0.0.0.0:8786";
assert socket ((old (lib.mkForce "[::]:0")) // { listen.port = 8786; }) == "[::]:0";
assert socket ((old "0.0.0.0:7") // { listen.port = lib.mkForce 0; }) == "0.0.0.0:0";
assert socket ((old "0.0.0.0:7") // { listen.port = lib.mkDefault 8786; }) == "0.0.0.0:7";
assert lib.all (s: !(acceptable s)) (
  map old [
    "localhost:8786"
    "1.2.3.04:1"
    "127.0.0.1:65536"
    "::1:80"
    "[1.2.3.4]:80"
    "[:::1]:80"
    "[::1%eth0]:80"
    "[::1%4294967296]:80"
    "[1::2::3]:0"
    "[::1]:-1"
  ]
  ++ [
    { listen.address = "[::1]"; }
    { listen.port = 65536; }
    ((old "0.0.0.0:8786") // { listen.address = "127.0.0.1"; })
    ((old "127.0.0.1:0") // { listen.port = 8786; })
    ((old "127.0.0.1:8786") // { listen.port = 8080; })
    ((old (lib.mkDefault "127.0.0.1:1")) // { listen.port = lib.mkDefault 2; })
    ((old (lib.mkForce "127.0.0.1:1")) // { listen.port = lib.mkForce 2; })
    {
      listen.port = 0;
      openFirewall = true;
    }
  ]
);
assert rules { listen.port = 9999; } == [ ];
assert
  rules {
    enable = false;
    openFirewall = true;
  } == [ ];
assert rules ((old "[::]:4321") // { openFirewall = true; }) == [ 4321 ];
assert
  rules {
    openFirewall = true;
    listen.port = 0;
  } == [ ];
pkgs.runCommand "swiss-address-listen-options" { } ''touch "$out"''
