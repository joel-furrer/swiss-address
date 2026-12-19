{ ... }:
let
  address = "192.168.56.109";
  interface = "enp0s3";
  workstation = "192.168.56.1/32";
in
{
  services.swiss-address.listen.address = address;
  environment.variables.SWISS_ADDRESS_API_URL = "http://${address}:8786/api/v1";

  # The greenfield guest uses the NixOS iptables firewall.
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -i ${interface} -s ${workstation} -d ${address} \
      -p tcp --dport 8786 -j nixos-fw-accept
  '';
}
