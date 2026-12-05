# Proposal only. Apply to a fresh offline worker image, never the development host.
{ lib, pkgs, ... }:
{
  services.openssh.enable = false;
  networking.useDHCP = false;
  networking.firewall.enable = true;
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    sandbox = true;
    accept-flake-config = false;
    trusted-users = lib.mkForce [ "root" ];
    allowed-users = lib.mkForce [
      "root"
      "ci-job"
    ];
    substituters = lib.mkForce [ ];
    max-jobs = 1;
    cores = 2;
  };
  users.groups.ci-job = { };
  users.users.ci-job = {
    isSystemUser = true;
    group = "ci-job";
    home = "/var/lib/ci-job";
    createHome = true;
  };
  environment.systemPackages = [ pkgs.git ];
}
