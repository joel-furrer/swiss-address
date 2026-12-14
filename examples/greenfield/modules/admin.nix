{ inputs, pkgs, ... }:
let
  product = inputs.swiss-address.packages.${pkgs.stdenv.hostPlatform.system}.default;
  command =
    name: runtimeInputs:
    pkgs.writeShellApplication {
      name = "postdata-${name}";
      inherit runtimeInputs;
      inheritPath = false;
      runtimeEnv = pkgs.lib.optionalAttrs (name == "prepare-client") {
        POSTDATA_IMAGE = import ../image.nix;
      };
      text = builtins.readFile (../ops + "/${name}.sh");
    };
in
{
  environment.systemPackages = with pkgs; [
    (command "initialize-secrets" [
      coreutils
      util-linux
    ])
    (command "prepare-client" [
      coreutils
      docker
      gnugrep
      util-linux
    ])
    (command "provision" [
      coreutils
      docker
      gnugrep
      util-linux
      product
    ])
    (command "role" [
      coreutils
      docker
      gnused
      patchelf
      systemd
      product
    ])
  ];
  systemd.tmpfiles.rules = [ "d /var/lib/postdata-private 0700 root root -" ];
}
