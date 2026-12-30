# Build the data-free driver first. Run it only through portable_vm.py.
# Neither a path to the delivery nor its contents belong in a Nix expression.
{ backend }:
assert builtins.elem backend [
  "sqlite"
  "postgres"
];
let
  # Use only the Git file set, even if the checkout has ignored build data.
  self = builtins.getFlake ("git+file://" + toString ../.);
  pkgs = self.inputs.nixpkgs.legacyPackages.x86_64-linux;
  pg = backend == "postgres";
  writer = if pg then "swiss-address-owner" else "swiss-address";
  silent.serviceConfig = {
    StandardOutput = "null";
    StandardError = "null";
  };
  probe = pkgs.writeText "probe.py" ''
    import hashlib, json, urllib.parse, urllib.request, zipfile
    from pathlib import Path

    def get(resource, **filters):
        url = "http://127.0.0.1:8786/api/v1/" + resource
        if filters:
            url += "?" + urllib.parse.urlencode(filters)
        with urllib.request.urlopen(url, timeout=35) as response:
            return json.load(response)

    path = Path("/srv/swiss-address/delivery.zip")
    assert get("ready")["published"]
    edition = get("edition")
    with path.open("rb") as archive:
        assert edition["id"] == hashlib.file_digest(archive, "sha256").hexdigest()
    # Independently count source rows after Rust has accepted this ZIP.
    with zipfile.ZipFile(path) as archive:
        member, = archive.namelist()
        with archive.open(member) as rows:
            assert sum(1 for row in rows if row.strip()) == edition["records"]
    # Public lookup inputs. The first supports the synthetic rehearsal.
    for postcode in ("1234", "8001", "3005", "1003"):
        result = get("search", postcode=postcode)
        assert result["edition"] == edition
        for address in result["addresses"]:
            if address["house"]:
                filters = {key: address[key] for key in ("postcode", "locality", "street", "house")}
                exact = get("validate", **filters)
                assert exact["edition"] == edition and address in exact["addresses"]
                raise SystemExit(0)
    raise RuntimeError("No validation sample found")
  '';
in
(pkgs.testers.runNixOSTest {
  name = "swiss-address-isolated-${backend}";
  globalTimeout = 7200;
  node.specialArgs.inputs.swiss-address = self;
  nodes.machine = { lib, ... }: {
    imports = [ (if pg then ../examples/nixos/postgres.nix else ../examples/nixos/sqlite.nix) ];
    virtualisation = {
      diskSize = 12288;
      memorySize = 4096;
      cores = 4;
      vlans = [ ];
      qemu.networkingOptions = lib.mkOverride 30 [ "-nic none" ];
      qemu.options = [ "-machine accel=kvm" ];
    };
    networking.useDHCP = false;
    system.switch.enable = true;
    specialisation.reconfigured.configuration.services.swiss-address.settings.workers = 3;
    systemd.services = {
      swiss-address = silent;
      swiss-address-import = silent;
      swiss-address-migrate = silent;
      postgresql = lib.mkIf pg silent;
    };
  };
  testScript = ''
    from pathlib import Path
    import time

    def phase(stage: str) -> None:
        Path("phase").write_text(stage)

    def probe() -> None:
        machine.wait_for_unit("swiss-address.service")
        machine.wait_for_open_port(8786)
        machine.succeed("${pkgs.python3}/bin/python ${probe} >/dev/null 2>&1")

    phase("boot")
    machine.start(allow_reboot=True)
    machine.wait_for_unit("swiss-address.service")
    machine.succeed("test \"$(ls /sys/class/net)\" = lo")
    phase("migrate")
    machine.succeed("systemctl start swiss-address-migrate")
    phase("stage")
    machine.copy_from_host("delivery.zip", "/run/delivery.zip")
    machine.succeed("install -d -m 0750 -g ${writer} /srv/swiss-address && "
                    "install -m 0640 -g ${writer} /run/delivery.zip /srv/swiss-address/delivery.zip")
    for step in ("import", "replay"):
        phase(step)
        start = time.monotonic()
        machine.succeed("systemctl start swiss-address-import", timeout=3300)
        Path(step).write_text(str(time.monotonic() - start))
        phase("probe")
        probe()
    phase("restart")
    machine.succeed("systemctl restart swiss-address")
    probe()
    phase("switch")
    machine.succeed("/run/current-system/specialisation/reconfigured/bin/switch-to-configuration test")
    probe()
    phase("reboot")
    machine.reboot()
    probe()
    phase("complete")
  '';
}).driver
