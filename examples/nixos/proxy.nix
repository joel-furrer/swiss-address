{ config, lib, ... }:
let
  api = config.services.swiss-address;
in
{
  # Add to a reader. TLS terminates on this dedicated proxy.
  services.swiss-address = {
    listen.address = "127.0.0.1";
    openFirewall = false;
  };
  assertions = [
    {
      assertion =
        api.enable && api.listen.port != 0 && api.listen.address == "127.0.0.1" && !api.openFirewall;
      message = "The SwissAddress proxy requires an enabled loopback reader on a fixed private port.";
    }
  ];
  services.nginx = {
    enable = true;
    recommendedTlsSettings = true;
    virtualHosts."swiss-address.example.test" = {
      listenAddresses = lib.mkDefault [ "127.0.0.1" ];
      onlySSL = lib.mkDefault true;
      sslCertificate = "/var/lib/swiss-address-tls/fullchain.pem";
      sslCertificateKey = "/var/lib/swiss-address-tls/key.pem";
      extraConfig = ''
        access_log off;
        error_log stderr crit;
        client_max_body_size 1k;
        client_header_timeout 10s;
        client_body_timeout 10s;
        send_timeout 35s;
        add_header Referrer-Policy no-referrer always;
      '';
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString api.listen.port}";
        recommendedProxySettings = false;
        extraConfig = ''
          allow 127.0.0.1;
          deny all;
          limit_except GET { deny all; }
          proxy_connect_timeout 3s;
          proxy_send_timeout 10s;
          proxy_read_timeout ${toString (api.settings.request_seconds + 5)}s;
          proxy_pass_request_headers off;
          proxy_pass_request_body off;
          proxy_set_header Content-Length "";
          proxy_set_header Host $server_name;
          proxy_set_header X-Forwarded-Proto https;
          proxy_cache off;
        '';
      };
    };
  };
}
