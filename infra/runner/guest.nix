# Import only on the dedicated pilot guest. No unit is scheduled at boot.
{
  forgejoUrl,
  runnerUuid,
  launcherImage,
  publicCaFile, # Public issuer certificate only.
  repositoryCheck,
}:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  uid = 970;
  identity = "swiss-ci";
  socket = "/run/user/${toString uid}/podman/podman.sock";
  launcher = import ./launcher.nix {
    inherit pkgs forgejoUrl repositoryCheck;
    inherit (config.security.pki) caBundle;
  };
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
      options = lib.concatStringsSep " " [
        "--cpus=2 --memory=4g --pids-limit=256"
        "--security-opt=no-new-privileges"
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
        && builtins.match "https://[a-zA-Z0-9.-]+(:[0-9]+)?" forgejoUrl != null
        && builtins.match "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}" runnerUuid != null
        && builtins.match "[^[:space:]]+@sha256:[0-9a-f]{64}" launcherImage != null;
      message = "Use x86_64-linux, verified Forgejo HTTPS and a digest-pinned launcher image.";
    }
  ];

  # The image uses binaries from the same generation as the bind-mounted store.
  system.extraDependencies = [ launcher.root ];
  system.build.swissRunnerImage = launcher.image;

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
  # Runner filters even its own container.options binds against valid_volumes.
  # Apply the two fixed mounts in the dedicated guest's engine instead.
  virtualisation.containers.containersConf.settings.containers.volumes = [
    "/nix/store:/nix/store:ro"
    "/nix/var/nix/daemon-socket:/nix/var/nix/daemon-socket:ro"
  ];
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

  systemd.services.nix-daemon.serviceConfig = {
    MemoryMax = "4G";
    MemorySwapMax = 0;
    TasksMax = 512;
    CPUQuota = "200%";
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
      ExecStartPre = [
        "${pkgs.coreutils}/bin/test -S ${socket}"
        "${pkgs.coreutils}/bin/test -n \${SWISS_JOB_HANDLE}"
      ];
      EnvironmentFile = "/run/swiss-address-pilot/attempt";
      # A reviewed Forgejo 15 job-attempt handle selects exactly one job.
      ExecStart = "${pkgs.forgejo-runner}/bin/forgejo-runner one-job --config ${configFile} --handle \${SWISS_JOB_HANDLE}";
      Restart = "no";
      RuntimeMaxSec = "35min";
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
