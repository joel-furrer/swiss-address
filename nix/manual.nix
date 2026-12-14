{
  pkgs,
  self,
  product,
}:
let
  lib = pkgs.lib;
  host = pkgs.nixos {
    imports = [ self.nixosModules.default ];
  };
  options = lib.collect lib.isOption host.options.services.swiss-address;
  describe = opt: {
    name = lib.concatStringsSep "." opt.loc;
    inherit (opt) description;
    type = opt.type.description;
    default = if lib.isDerivation opt.default then opt.default.name else opt.default;
  };
  tools = pkgs.python3.withPackages (p: [
    p.mkdocs-material
    p.markdown-it-py
  ]);
in
pkgs.runCommand "swiss-address-manual-${product.version}"
  {
    documentationRevision = self.rev or (self.dirtyRev or "worktree");
    documentationTimestamp = toString (self.lastModified or 1);
    nativeBuildInputs = [
      tools
      product
      pkgs.fakeroot
      pkgs.jq
    ];
    optionData = pkgs.writeText "swiss-address-options.json" (builtins.toJSON (map describe options));
  }
  ''
    export HOME=$TMPDIR SOURCE_DATE_EPOCH=$documentationTimestamp
    python -B ${../scripts/check-docs.py} ${self}
    python -B ${../scripts/check-operator-examples.py} ${self}
    python -B ${../scripts/build-manual.py} ${self} "$optionData" "$out"
  ''
