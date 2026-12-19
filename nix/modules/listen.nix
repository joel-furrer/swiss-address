{
  config,
  lib,
  options,
  ...
}:
let
  cfg = config.services.swiss-address;
  opts = options.services.swiss-address;
  numericIP = import ./ip-address.nix lib;
  # Rust accepts leading zeros for ports and numeric IPv6 scope IDs.
  decimal =
    maximum: string:
    let
      digits = builtins.match "0*([1-9][0-9]*|0)" string;
      value = lib.toInt (builtins.head digits);
    in
    if
      digits != null
      && builtins.stringLength (builtins.head digits) <= builtins.stringLength (toString maximum)
      && value <= maximum
    then
      value
    else
      null;
  addressKey =
    address:
    let
      parts = lib.splitString "%" address;
      ip = numericIP (builtins.head parts);
      scope = if builtins.length parts == 1 then 0 else decimal 4294967295 (lib.last parts);
    in
    if
      ip == null
      || builtins.length parts > 2
      || scope == null
      || (builtins.length parts == 2 && !lib.hasInfix ":" ip)
    then
      null
    else
      { inherit ip scope; };
  legacy = opts.settings.listen;
  # Read the winning combined input before its public readback is formatted.
  raw = legacy.type.merge legacy.loc legacy.definitionsWithLocations;
  ipv6Socket = builtins.match "[[]([0-9A-Fa-f:.%]+)[]]:([0-9]+)" raw;
  parts = if ipv6Socket == null then builtins.match "([0-9.]+):([0-9]+)" raw else ipv6Socket;
  address = builtins.elemAt parts 0;
  port = decimal 65535 (builtins.elemAt parts 1);
  socket =
    if
      parts != null
      && addressKey address != null
      && port != null
      && (ipv6Socket == null || lib.hasInfix ":" address)
    then
      { inherit address port; }
    else
      throw "services.swiss-address.settings.listen requires an IPv4:port or [IPv6]:port socket with port 0–65535.";
  resolve =
    field: key: value:
    let
      priority = opts.listen.${field}.highestPrio;
    in
    if priority < legacy.highestPrio then
      value
    else if priority > legacy.highestPrio then
      socket.${field}
    else if key value == key socket.${field} then
      value
    else
      throw "services.swiss-address.listen.${field} conflicts with services.swiss-address.settings.listen at the same option priority. Set one spelling or make the values agree.";
in
{
  options.services.swiss-address = {
    listen.address = lib.mkOption {
      type = lib.types.addCheck lib.types.str (value: addressKey value != null);
      default = "127.0.0.1";
      apply = resolve "address" addressKey;
      description = "Numeric API bind address. Supply IPv6 without brackets, optionally with a numeric scope ID.";
      example = "::1";
    };
    listen.port = lib.mkOption {
      type = lib.types.port;
      default = 8786;
      apply = resolve "port" lib.id;
      description = "API TCP port. Zero lets the kernel assign an ephemeral port.";
    };
    settings.listen = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1:8786";
      apply =
        _:
        let
          ip = cfg.listen.address;
        in
        "${if lib.hasInfix ":" ip then "[${ip}]" else ip}:${toString cfg.listen.port}";
      description = "Combined Rust listen socket. Prefer listen.address and listen.port for new installations.";
    };
    openFirewall = lib.mkEnableOption "opening the API TCP port on the host firewall";
  };
  config = lib.mkIf (cfg.enable && cfg.openFirewall) {
    assertions = [
      {
        assertion = cfg.listen.port != 0;
        message = "services.swiss-address.openFirewall requires a fixed, nonzero API listen port.";
      }
    ];
    networking.firewall.allowedTCPPorts = lib.optional (cfg.listen.port != 0) cfg.listen.port;
  };
}
