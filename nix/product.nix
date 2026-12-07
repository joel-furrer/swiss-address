{
  pkgs,
  application,
  service,
}:
pkgs.stdenvNoCC.mkDerivation {
  pname = "swiss-address";
  version = (builtins.fromTOML (builtins.readFile ../Cargo.toml)).package.version;
  dontUnpack = true;
  installPhase = ''
    mkdir -p $out/{bin,libexec,share/swiss-address/db}
    install -Dm644 ${../LICENSE} $out/share/doc/swiss-address/LICENSE
    install -m755 ${../cli/swiss-address.py} $out/libexec/cli.py
    substituteInPlace $out/libexec/cli.py --replace-fail '@version@' "$version"
    cat > $out/bin/swiss-address <<EOF
    #!${pkgs.runtimeShell}
    exec ${pkgs.python3}/bin/python3 -I "$out/libexec/cli.py" "\$@"
    EOF
    chmod +x $out/bin/swiss-address
    ln -s ${application}/bin/swiss-address $out/libexec/inspector
    ln -s ${service}/bin/{swiss-address-service,import-control} $out/libexec/
    cp ${../research/discovery/dictionary.tsv} $out/share/swiss-address/dictionary.tsv
    cp ${../ingest/import.py} $out/share/swiss-address/import.py
    cp -r ${../db/migrations} $out/share/swiss-address/db/migrations
    install -m755 ${../db/authorize.sh} $out/share/swiss-address/db/authorize.sh
    install -m755 ${../db/migrate.sh} $out/share/swiss-address/db/migrate.sh
    install -m755 ${../db/refresh-owned.sh} $out/share/swiss-address/db/refresh-owned.sh
    patchShebangs $out/share/swiss-address/db
  '';
  meta = {
    description = "Self-hosted Swiss postal address search, validation and archive importer for Db2";
    license = pkgs.lib.licenses.mit;
    mainProgram = "swiss-address";
    platforms = [ "x86_64-linux" ];
  };
}
