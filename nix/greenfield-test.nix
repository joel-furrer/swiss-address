{
  pkgs,
  self,
  useKvm ? false,
}:
pkgs.testers.runNixOSTest {
  name = "swiss-address-first-install";
  globalTimeout = 300;
  requiredFeatures.kvm = useKvm;
  node.specialArgs.inputs.swiss-address = self;
  nodes.machine =
    { lib, ... }:
    {
      imports = [
        ../examples/greenfield/modules/admin.nix
        ../examples/greenfield/modules/db2.nix
        ../examples/greenfield/modules/ibm-client.nix
        ../examples/greenfield/modules/swiss-address.nix
      ];
      services.swiss-address-db2.acceptLicense = true; # Synthetic fixture with no IBM image.
      # Bounded guest-only sampling of dockerd's short-lived managed child.
      systemd.services.containerd-samples = {
        wantedBy = [ "docker.service" ];
        after = [ "docker.socket" ];
        path = [
          pkgs.procps
          pkgs.coreutils
        ];
        serviceConfig.StandardOutput = "journal+console";
        script = ''
          for sample in $(seq 1 30); do
            case "$sample" in
              1|10|20|30)
                echo "Docker startup sample $sample"
                cat /proc/uptime /proc/pressure/{cpu,io,memory}
                for counters in /sys/block/vd*/stat; do
                  if test -r "$counters"; then echo "$counters"; cat "$counters"; fi
                done
                systemctl show docker.service -p ActiveState -p SubState -p NRestarts
                ;;
            esac
            for pid in $(pgrep -x containerd || true); do
              if test -r "/proc/$pid/stat"; then
                echo "containerd sample PID $pid"
                cat "/proc/$pid/stat" "/proc/$pid/wchan" "/proc/$pid/io" || true
              fi
            done
            sleep 3
          done
        '';
      };
      # This fixture has no NIC. Waiting for a DHCP lease delayed Docker by 31–36 seconds.
      networking.useDHCP = false;
      virtualisation = {
        vlans = lib.mkForce [ ];
        qemu.networkingOptions = lib.mkOverride 40 [ "-nic none" ];
        cores = lib.mkDefault (if useKvm then 1 else 2);
        qemu.options = [ "-machine accel=${if useKvm then "kvm" else "tcg"}" ];
      };
    };

  testScript = ''
    machine.start()
    # Capture the boot state even if the global deadline later interrupts Docker.
    print(machine.execute("systemctl show docker.service -p ActiveState -p SubState -p NRestarts -p ExecMainStartTimestampMonotonic; cat /proc/pressure/{cpu,io,memory}"), flush=True)
    machine.wait_for_unit("multi-user.target")
    for unit in ["docker-postdata", "postdata-client-registry", "swiss-address"]:
        machine.succeed(f"test $(systemctl show {unit} -p ConditionResult --value) = no")
    machine.succeed("test $(stat -c %u:%g:%a /var/lib/postdata-private) = 0:0:700")
    machine.fail("test -d /srv/postdata/database")
    machine.succeed("postdata-instance prepare-storage")
    machine.succeed("test $(stat -c %u:%g:%a /srv/postdata/incoming) = 0:24002:750")
    machine.fail("postdata-initialize-secrets")
    machine.succeed("test -z \"$(ls -A /var/lib/postdata-private)\"")
    machine.fail("postdata-prepare-client")
    # Exercise credential creation in a disposable guest with no network or IBM image.
    machine.succeed("postdata-initialize-secrets --accept-ibm-license")
    machine.succeed("cd /var/lib/postdata-private && sha256sum reader db2.env >/run/first")
    machine.succeed("postdata-initialize-secrets --accept-ibm-license")
    machine.succeed("cd /var/lib/postdata-private && sha256sum --quiet -c /run/first")
    machine.succeed("mv /var/lib/postdata-private/reader /run/reader")
    machine.fail("postdata-initialize-secrets --accept-ibm-license")
    machine.succeed("test ! -e /var/lib/postdata-private/reader")
    try:
        machine.succeed("${pkgs.bash}/bin/bash ${./tests/empty-image-list.sh} docker")
    except Exception:
        print(machine.execute("timeout 5s systemd-analyze --no-pager critical-chain docker.service"), flush=True)
        raise
  '';
}
