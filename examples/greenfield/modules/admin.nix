{
  config,
  inputs,
  pkgs,
  ...
}:
let
  command =
    name: runtimeInputs:
    pkgs.writeShellApplication {
      name = "postdata-${name}";
      inherit runtimeInputs;
      inheritPath = false;
      runtimeEnv = pkgs.lib.optionalAttrs (name == "prepare-client") {
        POSTDATA_IMAGE = config.services.swiss-address-db2.image;
      };
      text = builtins.readFile (../ops + "/${name}.sh");
    };
in
{
  imports = [ inputs.swiss-address.nixosModules.db2 ];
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
  ];
  systemd.tmpfiles.rules = [ "d /var/lib/postdata-private 0700 root root -" ];
}
