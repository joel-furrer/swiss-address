{
  pkgs,
  forgejoUrl,
  repositoryCheck,
  caBundle,
}:
let
  tools = pkgs.buildEnv {
    name = "swiss-address-pilot-tools";
    paths = with pkgs; [
      bash
      coreutils
      gitMinimal
      nix
      bubblewrap
      repositoryCheck
    ];
    pathsToLink = [ "/bin" ];
  };
  payload = pkgs.writeShellScript "swiss-address-check" ''
    set -eu
    export HOME=/tmp/home
    mkdir -m 0700 "$HOME"
    cd /tmp
    git init -q --template= checkout
    cd checkout
    git -c protocol.file.allow=always fetch -q --no-tags /input.bundle 'refs/heads/*:refs/heads/*'
    git checkout -q --detach "$1"
    test "$(git rev-parse HEAD)" = "$1"
    test "$(git rev-parse --is-shallow-repository)" = false
    repository-check history --base "$2" --head "$1"
    nix develop --no-update-lock-file -c just ci
  '';
  identity = pkgs.runCommand "pilot-client-identity" { } ''
    mkdir -p "$out"
    echo 'ci-job:x:1000:1000:CI:/tmp/home:/bin/sh' > "$out/passwd"
    echo 'ci-job:x:1000:' > "$out/group"
  '';
  probe = pkgs.writeShellScript "swiss-address-worker-probe" ''
    set -eu
    test "$(id -u)" = 1000
    test "$GC_FREE_SPACE_DIVISOR" = 40
    test ! -e /run/credentials
    test ! -e /run/secrets
    test ! -e /run/swiss-address-worker
    test ! -e /run/user/970
    test ! -e /run/swiss-pilot-canary
    test -z "''${GITHUB_TOKEN:-}''${FORGEJO_TOKEN:-}''${SSH_AUTH_SOCK:-}"
    result=$(HOME=/tmp nix store info --json)
    test "$(nix config show substitute)" = false
    test -z "$(nix config show substituters)"
    echo "$result" | ${pkgs.jq}/bin/jq -e '.trusted == false and .url == "daemon"' >/dev/null
  '';
  worker = pkgs.writeShellScript "swiss-address-worker" ''
    exec ${pkgs.python3}/bin/python3 -I ${./launch.py} \
      ${pkgs.lib.escapeShellArg forgejoUrl} ${tools}/bin ${caBundle} ${payload} ${identity} ${probe}
  '';
  command = pkgs.writeShellScriptBin "swiss-address-verify" ''
    exec ${pkgs.python3}/bin/python3 -I ${./request.py} "$@"
  '';
  root = pkgs.buildEnv {
    name = "swiss-address-launcher-root";
    paths = [
      command
      pkgs.bash
      pkgs.coreutils
    ];
    pathsToLink = [ "/bin" ];
  };
in
{
  inherit root worker;
  image = pkgs.dockerTools.buildLayeredImage {
    name = "swiss-address-launcher";
    tag = "pilot";
    contents = root;
    # The approved guest supplies this exact closure through its read-only store.
    includeStorePaths = false;
    extraCommands = ''
      mkdir -p tmp etc/ssl/certs
      chmod 1777 tmp
      ln -s ${caBundle} etc/ssl/certs/ca-certificates.crt
    '';
    config.Env = [ "PATH=/bin" ];
  };
}
