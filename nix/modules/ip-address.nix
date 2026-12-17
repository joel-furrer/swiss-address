# Return a comparable numeric address, or null for malformed input.
lib: address:
let
  matches = pattern: text: builtins.match pattern text != null;
  ipv4 =
    text:
    let
      parts = lib.splitString "." text;
    in
    builtins.length parts == 4
    && lib.all (part: matches "(0|[1-9][0-9]{0,2})" part && lib.toInt part <= 255) parts;
  tail = lib.last (lib.splitString ":" address);
  octets = map lib.toInt (lib.splitString "." tail);
  group =
    offset: lib.toHexString (builtins.elemAt octets offset * 256 + builtins.elemAt octets (offset + 1));
  # nixpkgs expects hexadecimal groups, including the last 32 bits.
  hex = if ipv4 tail then lib.removeSuffix tail address + "${group 0}:${group 2}" else address;
  parsed = builtins.tryEval (lib.network.ipv6.fromString hex).address;
in
if builtins.stringLength address > 45 then
  null
else if ipv4 address then
  address
else if
  lib.hasInfix ":" address
  && matches "[0-9a-fA-F:]+" hex
  && lib.all (part: builtins.stringLength part <= 4) (lib.splitString ":" hex)
  && parsed.success
then
  parsed.value
else
  null
