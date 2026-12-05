{
  pkgs,
  git-hooks,
  system,
  self,
}:
let
  gate = pkgs.writeShellApplication {
    name = "repository-check";
    runtimeInputs = with pkgs; [
      git
      convco
      gitleaks
    ];
    text = ''
      export SWISS_ADDRESS_IGNORE=${../.gitignore}
      exec ${pkgs.python3}/bin/python3 ${../scripts/check-repository.py} "$@"
    '';
  };
  config =
    (git-hooks.lib.${system}.run {
      src = self;
      package = pkgs.pre-commit;
      hooks = {
        staged = {
          enable = true;
          name = "Check staged paths and secrets";
          entry = "${gate}/bin/repository-check staged";
          stages = [ "pre-commit" ];
          pass_filenames = false;
          always_run = true;
        };
        message = {
          enable = true;
          name = "Check scoped Conventional Commit";
          entry = "${gate}/bin/repository-check commit-msg";
          stages = [ "commit-msg" ];
          always_run = true;
        };
      };
    }).config.configFile;
  # Install only the two project stages, retaining pre-commit's existing-hook migration.
  install = pkgs.writeShellApplication {
    name = "install-repository-hooks";
    runtimeInputs = [
      pkgs.git
      pkgs.pre-commit
    ];
    text = ''
      exec pre-commit install --config ${config} --hook-type pre-commit --hook-type commit-msg
    '';
  };
in
{
  inherit gate install;
  test =
    pkgs.runCommand "swiss-address-repository-tests"
      {
        nativeBuildInputs = [
          pkgs.git
          pkgs.python3
          gate
          install
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"
        python3 ${../scripts/test-repository.py}
        touch "$out"
      '';
}
