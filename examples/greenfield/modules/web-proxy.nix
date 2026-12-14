{ ... }:
let
  address = "192.168.56.109";
  interface = "enp0s3";
  workstation = "192.168.56.1/32";
in
{
  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    # Address searches include personal address data in the query string.
    # This dedicated proxy also suppresses access logs on the HTTP redirect.
    commonHttpConfig = "access_log off;";
    virtualHosts."swiss-address.example.test" = {
      listenAddresses = [ address ];
      forceSSL = true;
      sslCertificate = "/var/lib/swiss-address-tls/fullchain.pem";
      sslCertificateKey = "/var/lib/swiss-address-tls/key.pem";
      locations."/".proxyPass = "http://127.0.0.1:8786";
    };
  };

  systemd.services.nginx = {
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
  };

  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -i ${interface} -s ${workstation} -d ${address} \
      -p tcp -m multiport --dports 80,443 -j nixos-fw-accept
  '';
}
