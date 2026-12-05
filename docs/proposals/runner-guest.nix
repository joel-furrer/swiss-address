# Proposal only. Import into the dedicated runner guest using the project pin.
{
  forgejoUrl,
  runnerUuid,
  launcherImage,
  publicCaFile, # Public issuer certificate only.
}:
{ lib, pkgs, ... }:
let
  uid = 970;
  identity = "swiss-ci";
  socket = "/run/user/${toString uid}/podman/podman.sock";
  configFile = (pkgs.formats.yaml { }).generate "swiss-address-runner.yaml" {
    runner = {
      capacity = 1;
      timeout = "30m";
      shutdown_timeout = "15s";
      insecure = false;
      env_file = "";
      labels = [ "swissaddress-nix-x86_64:docker://${launcherImage}" ];
    };
    cache.enabled = false;
    container = {
      privileged = false;
      valid_volumes = [ ];
      docker_host = "-";
      # Fixed mounts on this single-purpose guest. Workflow-supplied mounts stay denied.
      options = lib.concatStringsSep " " [
        "--cpus=2 --memory=4g --pids-limit=256"
        "--security-opt=no-new-privileges"
        "--volume=/nix/store:/nix/store:ro"
        "--volume=/nix/var/nix/daemon-socket:/nix/var/nix/daemon-socket:ro"
      ];
    };
    server.connections.swissaddress = {
      url = forgejoUrl;
      uuid = runnerUuid;
      token_url = "file:$CREDENTIALS_DIRECTORY/runner-token";
    };
  };
in
{
  assertions = [
    {
      assertion =
        pkgs.stdenv.hostPlatform.system == "x86_64-linux"
        && lib.hasPrefix "https://" forgejoUrl
        && builtins.match "[^[:space:]]+@sha256:[0-9a-f]{64}" launcherImage != null;
      message = "Use x86_64-linux, verified Forgejo HTTPS and a digest-pinned launcher image.";
    }
  ];

  security.pki.certificateFiles = [ publicCaFile ];
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    sandbox = true;
    sandbox-fallback = false;
    accept-flake-config = false;
    require-sigs = true;
    trusted-users = lib.mkForce [ "root" ];
    allowed-users = lib.mkForce [
      "root"
      "ci-job"
    ];
    substituters = lib.mkForce [ "https://cache.nixos.org/" ];
    max-jobs = 1;
    cores = 2;
  };

  # Under the default rootless map, container UID 1000 maps to 200999.
  # Check /proc/self/uid_map and the daemon's peer identity during the pilot.
  users.groups.ci-job = { };
  users.users.ci-job = {
    isSystemUser = true;
    uid = 200999;
    group = "ci-job";
  };

  services.openssh.enable = false;
  networking.firewall.enable = true;
  virtualisation.podman.enable = true;
  systemd.sockets.podman.enable = false; # Only the rootless user socket is needed.
  users.groups.${identity} = { };
  users.users.${identity} = {
    inherit uid;
    isSystemUser = true;
    group = identity;
    home = "/var/lib/${identity}";
    createHome = true;
    linger = true;
    subUidRanges = [
      {
        startUid = 200000;
        count = 65536;
      }
    ];
    subGidRanges = [
      {
        startGid = 200000;
        count = 65536;
      }
    ];
  };

  systemd.services.swiss-address-runner = {
    description = "SwissAddress repository runner";
    # Start manually only after admission, networking and credentials are verified.
    after = [
      "network-online.target"
      "user@${toString uid}.service"
    ];
    requires = [ "user@${toString uid}.service" ];
    wants = [ "network-online.target" ];
    environment.DOCKER_HOST = "unix://${socket}";
    serviceConfig = {
      User = identity;
      Group = identity;
      WorkingDirectory = "/var/lib/${identity}";
      LoadCredential = "runner-token:/run/secrets/swiss-address-runner";
      ExecStartPre = "${pkgs.coreutils}/bin/test -S ${socket}";
      ExecStart = "${pkgs.forgejo-runner}/bin/forgejo-runner daemon --config ${configFile}";
      Restart = "on-failure";
      RestartSec = "5s";
      UMask = "0077";
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectSystem = "strict";
      # ProtectHome also hides the rootless socket under /run/user.
      InaccessiblePaths = [
        "/home"
        "/root"
      ];
      ReadWritePaths = [ "/var/lib/${identity}" ];
      CapabilityBoundingSet = "";
    };
    startLimitIntervalSec = 60;
    startLimitBurst = 3;
  };
}
