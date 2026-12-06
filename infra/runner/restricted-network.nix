# Import in a local NixOS QEMU vmVariant together with the runner guest.
{
  relayPort,
  relayName,
  seedPaths,
}:
{ lib, pkgs, ... }:
let
  forward = pkgs.writeShellScript "swiss-address-tls-forward" ''
    exec ${pkgs.socat}/bin/socat STDIO TCP4:127.0.0.1:${toString relayPort}
  '';
in
{
  assertions = [
    {
      assertion =
        builtins.isInt relayPort
        && relayPort >= 1024
        && relayPort <= 65535
        && builtins.match "[a-zA-Z0-9.-]+" relayName != null;
      message = "Choose a guest TLS hostname and an unprivileged loopback listener port.";
    }
  ];
  virtualisation = {
    useNixStoreImage = true;
    mountHostNixStore = false;
    writableStore = true;
    # Keep built paths and their Nix database together across guest restarts.
    writableStoreUseTmpfs = false;
    useHostCerts = false;
    sharedDirectories = lib.mkForce { };
    qemu.networkingOptions = lib.mkForce [
      "-netdev user,id=runner,restrict=on,ipv6=off,guestfwd=tcp:10.0.2.100:443-cmd:${forward}"
      "-device virtio-net-pci,netdev=runner,mac=52:54:00:77:05:01"
    ];
    additionalPaths = seedPaths;
    cores = 2;
    memorySize = 6144;
    diskSize = 16384;
  };
  networking.useDHCP = false;
  networking.usePredictableInterfaceNames = false;
  networking.interfaces.eth0.ipv4.addresses = [
    {
      address = "10.0.2.15";
      prefixLength = 24;
    }
  ];
  networking.hosts."10.0.2.100" = [ relayName ];
}
