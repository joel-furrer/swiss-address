{
  self,
  profileImage ? import ../db2/image.nix,
}:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.swiss-address-db2;
  inherit (lib) mkOption types;
  option =
    type: default: description:
    mkOption { inherit type default description; };
  absolute = types.addCheck types.str (
    s:
    builtins.match "/([a-zA-Z0-9_+.-]+/)*[a-zA-Z0-9_+.-]+" s != null
    && !(lib.any (
      v:
      builtins.elem v [
        "."
        ".."
      ]
    ) (lib.splitString "/" s))
    && !builtins.hasContext s
    && !(lib.hasPrefix "/nix/store/" s)
    && s != "/nix/store"
  );
  optionalFile = option (types.nullOr absolute) null;
  storageNames = [
    "database"
    "hadr"
    "backup"
    "incoming"
    "work"
  ];
  directory = name: cfg.storage."${name}Directory";
  dirs = map directory storageNames;
  overlap = a: b: a == b || lib.hasPrefix (a + "/") b || lib.hasPrefix (b + "/") a;
  image = profileImage;
  product = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
  runtime = import ../db2/admin-runtime.nix { inherit pkgs product; };
  canonicalIP = (import ./ip-address.nix lib) cfg.listenAddress;
  loopback = lib.hasPrefix "127." canonicalIP || canonicalIP == "0:0:0:0:0:0:0:1";
  online = lib.optional (
    !loopback
    && !(builtins.elem canonicalIP [
      "0.0.0.0"
      "0:0:0:0:0:0:0:0"
    ])
  ) "network-online.target";
  addr = if lib.hasInfix ":" cfg.listenAddress then "[${cfg.listenAddress}]" else cfg.listenAddress;
  # Include the same fixed target in the container and in the local client.
  ini = (pkgs.formats.ini { }).generate "postdata.ini" {
    POSTDATA = {
      Driver = "/opt/ibm/db2/V12.1/lib64/libdb2o.so";
      Database = "POSTDATA";
    };
  };
  state = "/var/lib/swiss-address-db2";
  run = "/run/swiss-address-db2";
  envFile = cfg.credentials.environmentFile;
  reader = cfg.credentials.readerPasswordFile;
  controller = pkgs.writeShellApplication {
    name = "postdata-instance";
    inheritPath = false;
    runtimeInputs = [
      config.virtualisation.docker.package
      pkgs.coreutils
      pkgs.glibc.getent
      pkgs.diffutils
      pkgs.findutils
      pkgs.util-linux
      pkgs.gnugrep
      pkgs.systemd
    ];
    text = ''
      readonly state=${state} run=${run} image=${lib.escapeShellArg cfg.image}
      readonly env_source=${lib.escapeShellArg (lib.defaultTo "" envFile)} reader_source=${lib.escapeShellArg (lib.defaultTo "" reader)}
      readonly deadline=${toString cfg.startupTimeoutSec}
      dirs=(${lib.escapeShellArgs dirs})
      mounts=(${lib.escapeShellArgs cfg.storage.mountPoints})
      ${builtins.readFile ../db2/instance.sh}
    '';
  };
  ctl = "${controller}/bin/postdata-instance";
  # Docker --mount refuses missing source directories. -v would create them.
  bind =
    src: dst: ro:
    "--mount=type=bind,src=${src},dst=${dst}${lib.optionalString ro ",readonly"}";
  hook =
    name:
    pkgs.writeTextFile {
      inherit name;
      executable = true;
      text = builtins.readFile (../db2 + "/${name}.sh");
    };
in
{
  key = "swiss-address/modules/db2";
  options.services.swiss-address-db2 = {
    enable = lib.mkEnableOption "the standalone IBM Db2 instance";
    acceptLicense =
      option types.bool false
        "Confirm operator acceptance of the selected IBM server image terms.";
    profile = option (types.enum [
      "community-12.1.5"
    ]) "community-12.1.5" "Qualified image family and instance layout (non-production).";
    image =
      option types.str image
        "Exact amd64 manifest reference for the selected profile. Preload before startup.";
    imagePolicy = option (types.enum [
      "preloaded"
    ]) "preloaded" "Require the pinned registry digest in the local Docker engine.";
    listenAddress = option (types.addCheck types.str (
      s: (import ./ip-address.nix lib) s != null
    )) "127.0.0.1" "Numeric host address for Docker port publication.";
    allowExternal = lib.mkEnableOption "publishing the Db2 port beyond loopback";
    port =
      option (types.ints.between 1 65535) 50000
        "Host TCP port mapped to the profile's internal port 50000.";
    storage =
      lib.genAttrs (map (n: n + "Directory") storageNames) (
        key:
        let
          name = lib.removeSuffix "Directory" key;
        in
        option absolute ("/srv/postdata/" + name) "Persistent host directory bound to /${name}."
      )
      // {
        mountPoints = option (types.listOf (types.either (types.enum [ "/" ]) absolute)) [
          "/"
        ] "Expected backing mountpoints. Each storage path must reside on its nearest listed mount.";
      };
    credentials = {
      environmentFile = optionalFile "Protected runtime file containing the profile bootstrap environment.";
      readerPasswordFile = optionalFile "Protected runtime password file for the container reader identity hook.";
    };
    resources = {
      cpus = option types.ints.positive 4 "Docker CPU quota in CPUs.";
      memoryMiB = option types.ints.positive 6144 "Container memory and memory-plus-swap limit in MiB.";
      shmMiB = option types.ints.positive 1024 "Size of container shared memory in MiB.";
    };
    health = {
      intervalSec = option (types.ints.between 1 3600) 30 "Seconds between instance health probes.";
      timeoutSec = option (types.ints.between 1 600) 10 "Deadline for one instance health probe.";
      startPeriodSec =
        option (types.ints.between 0 3600) 180
          "Grace period for the container health probe.";
      retries =
        option (types.ints.between 1 100) 3
          "Failed probes before Docker marks the instance unhealthy.";
    };
    startupTimeoutSec =
      option (types.ints.between 1 7200) 600
        "Total systemd startup deadline including instance health and identity checks.";
  };
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.acceptLicense;
        message = "Review IBM's image terms and explicitly set services.swiss-address-db2.acceptLicense.";
      }
      {
        assertion = cfg.image == image && pkgs.stdenv.hostPlatform.system == "x86_64-linux";
        message = "The community-12.1.5 profile requires the qualified amd64 manifest digest and x86_64-linux.";
      }
      {
        assertion = envFile != null && reader != null && envFile != reader;
        message = "Supply separate instance environmentFile and readerPasswordFile runtime paths.";
      }
      {
        assertion = cfg.allowExternal || loopback;
        message = "Non-loopback Db2 binding requires allowExternal and host-controlled Docker forwarding policy.";
      }
      {
        assertion = cfg.resources.shmMiB <= cfg.resources.memoryMiB;
        message = "Db2 shared memory must fit within the memory limit.";
      }
      {
        assertion = cfg.health.startPeriodSec + cfg.health.timeoutSec < cfg.startupTimeoutSec;
        message = "Db2 startupTimeoutSec must allow the health start period and a probe.";
      }
      {
        assertion = lib.all (
          a:
          lib.count (b: overlap a b) dirs == 1
          && lib.all (p: !overlap a p) (
            [
              state
              run
            ]
            ++ lib.filter (x: x != null) [
              envFile
              reader
            ]
          )
          && builtins.match "/(srv|mnt|data|var/lib)/.+" a != null
          && a != "/var/lib/docker"
          && !lib.hasPrefix "/var/lib/docker/" a
        ) dirs;
        message = "Use separate non-overlapping data paths below /srv, /mnt, /data or /var/lib, outside credentials, Docker and controller state.";
      }
      {
        assertion =
          cfg.storage.mountPoints != [ ]
          && lib.all (
            d: lib.any (m: m == "/" || m == d || lib.hasPrefix (m + "/") d) cfg.storage.mountPoints
          ) dirs;
        message = "Declare the expected backing mountPoints for every Db2 storage directory.";
      }
    ];
    environment.etc."postdata-tools/client-libraries".text = runtime.libraryPath;
    environment.systemPackages = [
      controller
      runtime.role
    ];
    systemd.tmpfiles.rules = [
      "d ${state} 0700 root root -"
      "d ${run} 0700 root root -"
    ];
    virtualisation.oci-containers = {
      backend = "docker";
      containers.postdata = {
        inherit (cfg) image;
        pull = "never";
        hostname = "postdb2";
        privileged = true;
        autoRemoveOnStop = true;
        log-driver = "local";
        environmentFiles = [ "${run}/bootstrap.env" ];
        ports = [ "${addr}:${toString cfg.port}:50000" ];
        extraOptions = map (n: bind (directory n) ("/" + n) (n == "incoming")) storageNames ++ [
          (bind "${run}/reader" "/run/postdata-reader" true)
          (bind (hook "identities") "/var/custom/10-identities" true)
          (bind (hook "statistics-owner") "/usr/local/sbin/postdata-owner-statistics" true)
          (bind (hook "statistics-writer") "/usr/local/sbin/postdata-writer-statistics" true)
          (bind ini "/etc/odbc.ini" true)
          (bind runtime.store "/nix/store" true)
          (bind "${product}/bin/swiss-address" "/usr/local/bin/swiss-address" true)
          "--cidfile=${run}/container-id"
          "--health-cmd=su - db2inst1 -c 'db2gcf -s' | grep -q 'DB2 State : Available'"
          "--health-interval=${toString cfg.health.intervalSec}s"
          "--health-timeout=${toString cfg.health.timeoutSec}s"
          "--health-start-period=${toString cfg.health.startPeriodSec}s"
          "--health-retries=${toString cfg.health.retries}"
          "--ulimit=core=0:0"
          "--stop-timeout=110"
          "--cpus=${toString cfg.resources.cpus}"
          "--memory=${toString cfg.resources.memoryMiB}m"
          "--memory-swap=${toString cfg.resources.memoryMiB}m"
          "--shm-size=${toString cfg.resources.shmMiB}m"
          "--log-opt=max-size=10m"
          "--log-opt=max-file=3"
        ];
      };
    };
    systemd.services.docker-postdata = {
      # Docker starts this unit. Require a live engine without requesting a
      # reciprocal activation during the daemon's restart backoff.
      environment.DOCKER_HOST = "unix:///run/docker.sock";
      requisite = [ "docker.service" ];
      partOf = [ "docker.service" ];
      # Requeue the guarded start if Docker's first boot activation fails and
      # systemd subsequently recovers the daemon.
      wantedBy = [ "docker.service" ];
      wants = lib.mkForce online;
      after = lib.mkForce (
        [
          "docker.service"
          "docker.socket"
          "systemd-tmpfiles-setup.service"
        ]
        ++ online
      );
      unitConfig = {
        JobTimeoutSec = cfg.startupTimeoutSec + 120; # Allow the full stop grace in restart jobs.
        RequiresMountsFor = dirs ++ [ state ];
        ConditionPathExists = [
          "|${state}/ready"
          "|${run}/permit"
        ];
      };
      # Hold the database directory lock until the attached Docker client exits.
      script = lib.mkBefore ''
        exec 9<${lib.escapeShellArg (directory "database")}
        ${pkgs.util-linux}/bin/flock -n 9 || { echo 'Db2 storage is already locked.' >&2; exit 1; }
        ${ctl} start || exit 1
      '';
      preStop = lib.mkForce "${ctl} stop";
      postStop = lib.mkForce "${ctl} cleanup";
      serviceConfig = {
        UnsetEnvironment = [ "DOCKER_CONTEXT" ];
        LimitCORE = 0;
        ExecStartPre = lib.mkForce [ ];
        ExecStartPost = "${ctl} healthy";
        LoadCredential =
          lib.optional (envFile != null) "environment:${envFile}"
          ++ lib.optional (reader != null) "reader:${reader}";
        TimeoutStartSec = lib.mkForce cfg.startupTimeoutSec;
        Restart = lib.mkForce "no";
        UMask = "0077";
      };
    };
  };
}
