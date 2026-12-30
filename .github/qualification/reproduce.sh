#!/usr/bin/env bash
# Public equivalent of the desktop transfer kit. Never use the kit or its archive on CI.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd -P)
out=${1:?provide a new directory outside the Git checkout}
[[ $out = /* && $out != "$PWD"/* ]]
mkdir -m 700 "$out"
[[ $(git rev-parse HEAD) = 6e970a59883b04601518c8cf62d76d4e3b80a7e0 ]]
[[ -z $(git status --porcelain) && -z $(nix config show builders) ]]
sha256sum -c "$here/locks.sha256"
PIN="git+file://$PWD?rev=$(git rev-parse HEAD)"
export PIN

# Compare the dependency graph before spending time on builds.
nix eval --offline --no-update-lock-file --impure --json \
    --expr 'builtins.getFlake (builtins.getEnv "PIN")' \
    --apply 'f: let p = f.packages.x86_64-linux; in map (d: [d.outPath d.drvPath]) [
        p.default p.swiss-address-headless
        p.swiss-address-sqlite p.swiss-address-sqlite-headless
        p.swiss-address-postgres p.swiss-address-postgres-headless p.rocky-service
        f.checks.x86_64-linux.rocky-loader p.db2-client-installer
    ]' | jq -r '.[]|@tsv' | sort > "$out/pairs"
cut -f1,2 "$here/identities.tsv" > "$out/expected"
cmp "$out/expected" "$out/pairs"
echo 'All nine derivations and output paths match the pin.' >&3
mapfile -t drvs < <(cut -f2 "$out/pairs")
mapfile -t roots < <(cut -f1 "$out/pairs")
[[ ${#roots[@]} == 9 ]]
cut -f2 "$out/pairs" > "$out/excluded"
nix derivation show --offline "${drvs[@]}" |
    jq -r '.derivations[].inputs.drvs|to_entries[]|.key as $k|.value.outputs[]|"/nix/store/"+$k+"^"+.' |
    sort -u | grep -Fv -f "$out/excluded" > "$out/deps"
mapfile -t deps < "$out/deps"
(( ${#deps[@]} > 0 ))
cut -d'^' -f1 "$out/deps" | xargs nix-store -qR > "$out/dep-graph"
if grep -Fxf "$out/excluded" "$out/dep-graph"; then
    echo 'A candidate is reachable via the substitutable dependency graph.' >&2
    exit 1
fi

# No remote builders. Only ordinary dependencies may use cache.nixos.org.
build=(nix build --no-link --no-update-lock-file --print-out-paths --max-jobs 1 --cores 2 --builders '')
"${build[@]}" "${deps[@]}" > "$out/deps.out"
echo 'Dependencies prepared. Building locally without substitution.' >&3
targets=("${drvs[@]/%/^out}")
"${build[@]}" --offline --no-substitute "${targets[@]}" > "$out/initial"
echo 'Starting forced offline comparison.' >&3
"${build[@]}" --offline --no-substitute --rebuild "${targets[@]}" \
    > "$out/forced" 2> "$out/rebuild.log"
cmp "$out/initial" "$out/forced"
cmp <(cut -f1 "$out/expected") <(sort "$out/forced")
for drv in "${drvs[@]}"; do
    grep -Fq "checking outputs of '$drv'" "$out/rebuild.log"
    printf "checking outputs of '%s'\n" "$drv"
done > "$out/events"
echo 'Nine local rebuild events matched. Rehashing the runtime closure.' >&3

bash "$here/measure.sh" "$out" "$out/pairs"
cmp "$here/identities.tsv" "$out/identities.tsv"
(cd "$out" && sha256sum --strict -c "$here/manifests.sha256")
[[ -z $(git status --porcelain) ]]
# Publish only the nine validated events, identities and matched public manifests.
{
    echo '### Forced offline comparison with the desktop reference'
    echo '~~~text'
    cat "$out/events" "$out/identities.tsv" "$here/manifests.sha256" "$out/closure.tsv"
    echo '~~~'
} >> "${GITHUB_STEP_SUMMARY:?}"
