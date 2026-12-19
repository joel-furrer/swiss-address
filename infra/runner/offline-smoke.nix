# Optional offline check: nix build --impure --no-link --file infra/runner/pilot-check.nix smoke
{ pkgs, guestModule }:
pkgs.testers.runNixOSTest {
  name = "swiss-address-runner-offline";
  globalTimeout = 360;
  requiredFeatures.kvm = false;
  nodes.pilot =
    { config, lib, ... }:
    {
      imports = [
        guestModule
        (import ./restricted-network.nix {
          relayPort = 34443;
          relayName = "unused.invalid";
          seedPaths = [ ];
        })
      ];
      virtualisation = {
        vlans = lib.mkForce [ ];
        # Exercise the actual stock storage settings with all network interfaces absent.
        qemu.networkingOptions = lib.mkOverride 40 [ "-nic none" ];
        # Keep the restricted guest reproducible on software-only builders.
        qemu.options = [ "-machine accel=tcg" ];
        memorySize = lib.mkForce 2048;
      };
      environment.etc."pilot-launcher-image".source = config.system.build.swissRunnerImage;
      networking.interfaces = lib.mkForce { };
      environment.etc."pilot-test-build.nix".text = ''
        derivation {
          name = "swiss-address-offline-isolation-probe";
          system = "x86_64-linux";
          builder = (builtins.storePath "${pkgs.bash}") + "/bin/bash";
          args = [ "-eu" "-c" "test ! -e /run/swiss-pilot-canary && echo isolated > $out" ];
        }
      '';
    };
  testScript = ''
    pilot.wait_for_unit("multi-user.target")
    assert not pilot.succeed("ip -4 route show default").strip()
    assert not pilot.succeed("ip -6 route show default").strip()
    mounts = pilot.succeed("cat /proc/self/mountinfo")
    assert " - 9p " not in mounts and " - virtiofs " not in mounts
    assert pilot.succeed("systemctl show --property=LoadState --value swiss-address-runner").strip() == "loaded"
    pilot.succeed('test "$(systemctl is-active swiss-address-runner || :)" = inactive')
    pilot.succeed("test ! -e /run/secrets/swiss-address-runner && test ! -S /run/podman/podman.sock")
    pilot.wait_until_succeeds("test -S /run/user/970/podman/podman.sock")
    pilot.succeed('test "$(nix config show sandbox)" = true && test "$(nix config show sandbox-fallback)" = false')
    pilot.succeed("touch /run/swiss-pilot-canary && install -d -m0700 -o ci-job /tmp/pilot-client")
    result = pilot.succeed(
        "runuser -u ci-job -- env HOME=/tmp/pilot-client NIX_REMOTE=daemon "
        "nix build --impure --offline --no-link --print-out-paths --file /etc/pilot-test-build.nix"
    ).strip()
    assert pilot.succeed(f"cat {result}").strip() == "isolated"

    # Exercise the guest-local rootless API with the same namespace boundary as a real job.
    engine = "podman --remote --url unix:///run/user/970/podman/podman.sock"
    pilot.succeed(f"{engine} load --input /etc/pilot-launcher-image")
    digest = pilot.succeed(
        engine + " image inspect localhost/swiss-address-launcher:pilot --format '{{.Digest}}'"
    ).strip()
    image = "localhost/swiss-address-launcher@" + digest
    pilot.succeed(f"{engine} image exists {image}")
    pilot.succeed(
        f"{engine} run --rm --network none --pull=never --security-opt=no-new-privileges "
        f"--env FORGEJO_TOKEN=synthetic --pids-limit=256 {image} /bin/swiss-address-verify --probe"
    )
    pilot.fail(
        f"{engine} run --rm --network none --pull=never {image} /bin/swiss-address-verify"
    )
    assert not pilot.succeed(f"{engine} ps -aq").strip()
    pilot.shutdown()
    pilot.start()
    pilot.wait_for_unit("multi-user.target")
    pilot.succeed(f"nix-store --check-validity {result}")
    assert pilot.succeed(f"cat {result}").strip() == "isolated"
  '';
}
