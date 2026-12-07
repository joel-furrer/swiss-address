{ pkgs }:
let
  python = pkgs.python3.withPackages (p: [ p.jsonschema ]);
in
pkgs.runCommand "swiss-address-api-contract" { } ''
  mkdir -p "$out"/{bin,acceptance,docs}
  cp ${../acceptance/api_contract.py} "$out/acceptance/api_contract.py"
  cp ${../docs/openapi.json} "$out/docs/openapi.json"
  cat > "$out/bin/verify-api" <<EOF
  #!${pkgs.runtimeShell}
  exec ${python}/bin/python3 -I "$out/acceptance/api_contract.py" "\$@"
  EOF
  chmod +x "$out/bin/verify-api"
''
