# Build a project-only QEMU VM using a public CA, a reviewed seed manifest and
# public runner UUID. Supply the token to QEMU at runtime through fw_cfg.
{
  runnerUuid,
  publicCaFile,
  seedManifest,
  launcherDigest ? "sha256:" + builtins.concatStringsSep "" (builtins.genList (_: "0") 64),
  relayName ? "forgejo.swiss-address.invalid",
  relayPort ? 34443,
  softwareEmulation ? false,
  project ? builtins.getFlake ("git+file://" + toString ../..),
}:
let
  pkgs = project.inputs.nixpkgs.legacyPackages.x86_64-linux;
  guest = project.inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      (project.inputs.nixpkgs + "/nixos/modules/virtualisation/qemu-vm.nix")
      (import ./guest.nix {
        inherit runnerUuid publicCaFile;
        forgejoUrl = "https://${relayName}";
        launcherImage = "localhost/swiss-address-launcher@${launcherDigest}";
        repositoryCheck = project.packages.x86_64-linux.repository-check;
      })
      (import ./restricted-network.nix {
        inherit relayName relayPort;
        seedPaths = map builtins.storePath (builtins.fromJSON (builtins.readFile seedManifest));
      })
      ({ config, lib, ... }: {
        networking.hostName = "swiss-address-runner";
        system.stateVersion = "26.05";
        users.users.root.hashedPassword = "!";
        virtualisation.graphics = false;
        virtualisation.qemu.options = lib.optional softwareEmulation "-machine accel=tcg";
        boot.kernelModules = [ "qemu_fw_cfg" ];
        systemd.services.swiss-address-qemu-provision = {
          after = [
            "systemd-modules-load.service"
            "user@970.service"
          ];
          requires = [ "user@970.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "120s";
            UMask = "0077";
          };
          path = [
            pkgs.coreutils
            pkgs.podman
          ];
          script = ''
            set -eu
            source=/sys/firmware/qemu_fw_cfg/by_name/opt/swiss-address-token/raw
            test -r "$source"
            install -d -m 0700 /run/secrets
            install -m 0400 "$source" /run/secrets/swiss-address-runner
            test -s /run/secrets/swiss-address-runner
            socket=/run/user/970/podman/podman.sock
            for _ in $(seq 1 60); do
              test -S "$socket" && break
              sleep 1
            done
            podman --remote --url "unix://$socket" load --input ${config.system.build.swissRunnerImage}
          '';
        };
        systemd.services.swiss-address-preflight = {
          requires = [ "swiss-address-qemu-provision.service" ];
          after = [ "swiss-address-qemu-provision.service" ];
        };
        systemd.services.swiss-address-runner.wantedBy = [ "multi-user.target" ];
      })
    ];
  };
in
{
  inherit (guest.config.system.build) vm;
  image = guest.config.system.build.swissRunnerImage;
}
