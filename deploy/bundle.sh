#!/usr/bin/env bash
# Assemble an immutable Rocky release in an existing empty directory.
set -euo pipefail
bundle=$(realpath -- "${1:?provide an empty output directory}")
[[ -d $bundle && -z $(find "$bundle" -mindepth 1 -print -quit) ]]
cd "$(dirname "$0")/.."
product=$(nix build --no-update-lock-file --no-link --print-out-paths .#rocky-service)
# The caller's staging root stays private. Public release directories must
# remain traversable by the unprivileged service after extraction.
umask 022
mkdir -p "$bundle"/{bin,deploy,share,ingest,db/migrations}
install -m755 "$product/bin/swiss-address" "$bundle/bin/"
install -m644 deploy/{odbc.ini,runtime.env,swiss-address.service} "$bundle/deploy"
install -m644 deploy/swiss-address-runstats.sudoers "$bundle/deploy"
install -m755 deploy/verify-publish "$bundle/deploy"
install -Dm644 "$product/share/doc/swiss-address/third-party-notices.tar.gz" "$bundle/share/doc/swiss-address/third-party-notices.tar.gz"
install -Dm644 LICENSE "$bundle/share/doc/swiss-address/LICENSE"
install -m644 research/discovery/dictionary.tsv "$bundle/share"
install -m755 ingest/{test_interruption,verify_edition}.py "$bundle/ingest"
install -m755 db/{authorize,provision}.sh "$bundle/db"
install -m644 db/migrations/*.sql "$bundle/db/migrations"
(cd "$bundle"; find bin deploy share ingest db -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > SHA256SUMS)
