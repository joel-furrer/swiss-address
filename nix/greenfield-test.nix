{ pkgs, self }:
pkgs.testers.runNixOSTest {
  name = "swiss-address-first-install";
  globalTimeout = 300;
  requiredFeatures.kvm = false;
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
      virtualisation = {
        vlans = lib.mkForce [ ];
        qemu.networkingOptions = lib.mkOverride 40 [ "-nic none" ];
        qemu.options = [ "-machine accel=tcg" ];
      };
    };

  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    for unit in ["docker-postdata", "postdata-client-registry", "swiss-address"]:
        machine.succeed(f"test $(systemctl show {unit} -p ConditionResult --value) = no")
    machine.succeed("test $(stat -c %u:%g:%a /var/lib/postdata-private) = 0:0:700")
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
    machine.succeed("test -z \"$(docker image ls -q)\"")
  '';
}
