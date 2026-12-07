#!/usr/bin/env bash
# Assemble an immutable Rocky release in an existing empty directory.
set -euo pipefail
bundle=$(realpath -- "${1:?provide an empty output directory}")
[[ -d $bundle && -z $(find "$bundle" -mindepth 1 -print -quit) ]]
cd "$(dirname "$0")/.."
inspector=$(nix build --no-update-lock-file --no-link --print-out-paths .#rocky-inspector)
service=$(nix build --no-update-lock-file --no-link --print-out-paths .#rocky-service)
mkdir -p "$bundle"/{bin,libexec,deploy,share/swiss-address/db/migrations,ingest,db/migrations}
install -m755 "$inspector/bin/swiss-address" "$bundle/libexec/inspector"
install -m755 "$service/bin/"{swiss-address-service,import-control} "$bundle/bin"
cp -l "$bundle/bin/"{swiss-address-service,import-control} "$bundle/libexec/"
version=$(nix eval --raw .#swiss-address.version)
sed "s/@version@/$version/" cli/swiss-address.py > "$bundle/libexec/cli.py"
cat > "$bundle/bin/swiss-address" <<'LAUNCH'
#!/usr/bin/env bash
exec /usr/bin/python3 -I "$(dirname "$(readlink -f "$0")")/../libexec/cli.py" "$@"
LAUNCH
chmod 0755 "$bundle/bin/swiss-address"
install -m644 deploy/{odbc.ini,runtime.env,swiss-address.service} "$bundle/deploy"
install -m644 deploy/swiss-address-runstats.sudoers "$bundle/deploy"
install -m755 db/refresh-stats.py "$bundle/db"
install -Dm644 LICENSE "$bundle/share/doc/swiss-address/LICENSE"
install -m644 research/discovery/dictionary.tsv "$bundle/share"
install -m755 ingest/{import,test_interruption,verify_edition}.py "$bundle/ingest"
install -m755 db/{authorize,migrate,provision,refresh-owned}.sh "$bundle/db"
install -m644 db/migrations/*.sql "$bundle/db/migrations"
cp -l "$bundle"/share/dictionary.tsv "$bundle"/ingest/import.py "$bundle/share/swiss-address/"
cp -l "$bundle/db/"{authorize,migrate,refresh-owned}.sh "$bundle/share/swiss-address/db/"
cp -l "$bundle"/db/migrations/*.sql "$bundle/share/swiss-address/db/migrations/"
(cd "$bundle"; find bin libexec deploy share ingest db -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > SHA256SUMS)
