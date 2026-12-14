{ pkgs, ... }:
{
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  nix.settings.max-jobs = 2;
  nix.settings.cores = 2;
  nix.settings.sandbox = true;
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "";
  };
  programs.nix-ld.enable = true;
  services.openssh.openFirewall = false;
  services.openssh.settings = {
    PasswordAuthentication = false;
    KbdInteractiveAuthentication = false;
    PermitRootLogin = "no";
    AllowAgentForwarding = false;
    AllowTcpForwarding = "local";
    GatewayPorts = "no";
  };
  networking.firewall.interfaces.enp0s3.allowedTCPPorts = [ 22 ];
  virtualisation.docker.enable = true;
  environment.systemPackages = [
    pkgs.unixodbc
    pkgs.jq
  ];
  zramSwap.enable = true;
  zramSwap.memoryPercent = 25;
}
