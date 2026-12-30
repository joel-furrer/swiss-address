#!/usr/bin/env bash
# Run from a reviewed checkout. Compare the two digest lines across builders.
set -euo pipefail
export LC_ALL=C
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
targets=(
    .#swiss-address .#swiss-address-headless
    .#swiss-address-sqlite .#swiss-address-sqlite-headless
    .#swiss-address-postgres .#swiss-address-postgres-headless
    .#rocky-service .#checks.x86_64-linux.rocky-loader .#db2-client-installer
)
nix build --no-link --no-update-lock-file --print-out-paths "${targets[@]}" > "$work/roots"
sort -u -o "$work/roots" "$work/roots"
mapfile -t roots < "$work/roots"
[[ ${#roots[@]} == ${#targets[@]} ]]
nix path-info --offline --recursive --json --json-format 1 "${roots[@]}" |
    jq -er 'to_entries[] | [.key, .value.narHash] | @tsv' | sort > "$work/closure"
while IFS=$'\t' read -r path hash; do
    [[ $(nix hash path --type sha256 --sri "$path") == "$hash" ]] ||
        { echo "NAR checksum mismatch for $path" >&2; exit 1; }
done < "$work/closure"
cd "$work"
join -t $'\t' roots closure > products
[[ $(wc -l < products) == ${#targets[@]} ]]
cat products
sha256sum products closure
