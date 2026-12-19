{ pkgs }:
let
  command =
    name: runtimeInputs:
    pkgs.writeShellApplication {
      name = "postdata-${name}";
      inherit runtimeInputs;
      inheritPath = false;
      runtimeEnv = pkgs.lib.optionalAttrs (name == "prepare-client") {
        POSTDATA_IMAGE = import ../db2/image.nix;
      };
      text = builtins.readFile (../db2 + "/${name}.sh");
    };
in
pkgs.symlinkJoin {
  name = "postdata-tools";
  paths = with pkgs; [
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
  ];
}
