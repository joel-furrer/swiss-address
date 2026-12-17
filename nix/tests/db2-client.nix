# Private loader probe for an independently supplied candidate package.
# The operator controls builder and cache policy for the entire closure.
{ pkgs, client }:
pkgs.runCommand "swiss-address-private-db2-loader"
  {
    preferLocalBuild = true;
    allowSubstitutes = false;
    meta = {
      license = pkgs.lib.licenses.unfree;
      hydraPlatforms = [ ];
      platforms = [ "x86_64-linux" ];
    };
  }
  ''
    set -eu
    adapter=${client}/lib/libdb2o.so
    test -f "$adapter"
    ${pkgs.binutils}/bin/readelf -hW "$adapter" > header
    grep -Eq 'Class: +ELF64' header
    grep -Eq 'Machine: +Advanced Micro Devices X86-64' header
    mkdir -m 700 home state
    cd state
    env -i HOME="$TMPDIR/home" LC_ALL=C ${pkgs.python3}/bin/python3 -I - "$adapter" <<'PY'
    import ctypes, os, sys
    driver = ctypes.CDLL(sys.argv[1], mode=os.RTLD_NOW | os.RTLD_LOCAL)
    for symbol in ("SQLAllocHandle", "SQLConnect", "SQLGetData", "SQLFreeHandle"):
        getattr(driver, symbol)
    PY
    touch "$out"
  ''
