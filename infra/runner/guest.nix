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
  checkIdle = pkgs.writeShellScript "swiss-address-runner-idle" ''
    set -eu
    engine() { ${pkgs.podman}/bin/podman --remote --url unix://${socket} "$@"; }
    containers=$(engine ps --all --quiet)
    volumes=$(engine volume ls --quiet)
    workers=$(${pkgs.systemd}/bin/systemctl list-units 'swiss-address-worker@*.service' \
      --state=activating,active,deactivating --no-legend --no-pager)
    if [ -n "$containers$volumes$workers" ]; then
      echo "Previous job left a worker, container or volume. Check the clean guest." >&2
      exit 1
    fi
    # Dedicated guest only. A disconnected build must finish before the next checkout.
    if ${pkgs.procps}/bin/pgrep -G nixbld > /dev/null; then
      echo "A guest Nix build is still active." >&2
      exit 1
    else
      test "$?" -eq 1
    fi
  '';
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
    # The project runner builds from its seeded store with no public egress.
    substitute = false;
    substituters = lib.mkForce [ ];
    max-jobs = 1;
    cores = 2;
  };

  # Independent of the engine and outside its configured subordinate UID range.
  users.groups.ci-job = { };
  users.users.ci-job = {
    isSystemUser = true;
    uid = 190999;
    group = "ci-job";
  };

  services.openssh.enable = false;
  networking.firewall.enable = true;
  virtualisation.podman.enable = true;
  # Runner filters even its own container.options binds against valid_volumes.
  # The job reaches only the event socket and immutable command closure.
  virtualisation.containers.containersConf.settings.containers.volumes = [
    "/nix/store:/nix/store:ro"
    "/run/swiss-address-worker:/run/swiss-address-worker:ro"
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

  systemd.sockets.swiss-address-worker = {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/swiss-address-worker/socket";
      SocketMode = "0600";
      SocketUser = identity;
      Accept = true;
      MaxConnections = 1;
    };
  };
  systemd.services."swiss-address-worker@" = {
    description = "Run one SwissAddress check as an untrusted Nix client";
    serviceConfig = {
      ExecStart = launcher.worker;
      StandardInput = "socket";
      StandardOutput = "socket";
      StandardError = "journal";
      User = "ci-job";
      Group = "ci-job";
      UMask = "0077";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      CapabilityBoundingSet = "";
      RuntimeMaxSec = "30min";
      TimeoutStopSec = "15s";
      MemoryMax = "4G";
      MemorySwapMax = 0;
      TasksMax = 256;
      CPUQuota = "200%";
    };
  };

  systemd.services.swiss-address-preflight = {
    description = "Verify the rootless job can reach the isolated untrusted worker";
    after = [
      "user@${toString uid}.service"
      "swiss-address-worker.socket"
    ];
    requires = [
      "user@${toString uid}.service"
      "swiss-address-worker.socket"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "120s";
      User = identity;
      Group = identity;
      ExecStart = "${pkgs.podman}/bin/podman --remote --url unix://${socket} run --rm --pull=never --network none --security-opt=no-new-privileges --env FORGEJO_TOKEN=synthetic --pids-limit=256 ${launcherImage} /bin/swiss-address-verify --probe";
    };
  };

  systemd.services.swiss-address-runner = {
    description = "SwissAddress repository runner";
    # Start once per clean boot after supplying the registration credential.
    after = [
      "network-online.target"
      "user@${toString uid}.service"
      "swiss-address-preflight.service"
    ];
    requires = [
      "user@${toString uid}.service"
      "swiss-address-preflight.service"
    ];
    wants = [ "network-online.target" ];
    environment.DOCKER_HOST = "unix://${socket}";
    serviceConfig = {
      User = identity;
      Group = identity;
      WorkingDirectory = "/var/lib/${identity}";
      LoadCredential = "runner-token:/run/secrets/swiss-address-runner";
      ExecStartPre = [
        "${pkgs.coreutils}/bin/test -S ${socket}"
        checkIdle
      ];
      # Stock one-job distinguishes an empty queue (2) from a runner error (1).
      ExecStart = "${pkgs.forgejo-runner}/bin/forgejo-runner one-job --config ${configFile}";
      SuccessExitStatus = [ 2 ];
      Restart = "on-success";
      RestartSec = "30s";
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
