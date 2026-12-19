#!/usr/bin/env bash
# Recompute evidence from installed NARs, including every runtime dependency.
set -euo pipefail
export LC_ALL=C
out=$1
pairs=$2
mapfile -t roots < <(cut -f1 "$pairs")
test "${#roots[@]}" = 5
manifest() {
    nix path-info --offline --recursive --json --json-format 1 "$@" |
        jq -r 'to_entries[]|[.key,.value.narHash]|@tsv' | sort
}
manifest "${roots[@]}" > "$out/closure.tsv"
while IFS=$'\t' read -r path hash; do
    [[ $(nix hash path --type sha256 --sri "$path") == "$hash" ]] ||
        { echo "On-disk NAR differs at $path" >&2; exit 1; }
done < "$out/closure.tsv"
while IFS=$'\t' read -r path drv; do
    manifest "$path" > "$out/root-${path##*/}.tsv"
    hash=$(nix hash path --type sha256 --sri "$path")
    printf '%s\t%s\t%s\n' "$path" "$drv" "$hash"
done < "$pairs" > "$out/identities.tsv"
sha256sum "$out/identities.tsv" "$out/closure.tsv"
