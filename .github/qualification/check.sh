#!/usr/bin/env bash
# Run from the clean product checkout. Keep unfiltered command logs ephemeral.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
work=${1:?private scratch directory}
revision=$(git rev-parse HEAD)
tree=$(git rev-parse 'HEAD^{tree}')
[[ $revision = 05ff4b41c03fa9a3a6b522015b03d433710b8c49 ]]
[[ $tree = a84ec92e266b1debabab37781e8fdc4fc9a9e004 ]]
[[ $(git rev-parse --is-shallow-repository) = false && -z $(git status --porcelain) ]]
echo "Candidate $revision, tree $tree"
sha256sum -c "$here/locks.sha256"
cat "$here/locks.sha256"
nix --version
for key in sandbox sandbox-fallback system-features max-jobs cores builders require-sigs substituters; do
    echo "$key = $(nix config show "$key")"
done
[[ $NIX_REMOTE = daemon && -z $(nix config show builders) ]]
[[ $(nix config show sandbox) = true && $(nix config show sandbox-fallback) = false ]]
[[ $(nix config show require-sigs) = true && $(nix config show max-jobs) = 1 && $(nix config show cores) = 2 ]]
if [[ $TASK = *-kvm ]]; then
    [[ " $(nix config show system-features) " = *' kvm '* ]] ||
        { echo 'Nix does not advertise KVM.' >&2; exit 1; }
fi
export PIN="git+file://$PWD?rev=$revision"
step() {
    local label=$1 start=$SECONDS
    shift
    echo "Starting $label"
    if "$@" > "$work/$label.out" 2> "$work/$label.log"; then
        echo "Passed $label in $((SECONDS - start))s"
    else
        local status=$?
        echo "Failed $label after $((SECONDS - start))s, exit $status. Raw logs withheld." >&2
        # Only emit known classifications. Traces can contain HTTP or process details.
        if [[ $TASK = browser ]] && grep -Fq "error while loading shared libraries" "$work/$label.log"; then
            echo "Diagnostic match: error while loading shared libraries" >&2
        fi
        for signal in 'No space left on device' 'Operation not permitted' 'Permission denied' \
            'timed out' 'exceeded timeout' 'hash mismatch' 'differs from' 'HTTP error 403' \
            'HTTP error 429' 'out of memory' 'killed by signal'; do
            if grep -Fiq -- "$signal" "$work/$label.log" "$work/$label.out"; then
                echo "Diagnostic match: $signal" >&2
            fi
        done
        exit 1
    fi
}
step locked-inputs nix flake archive --no-update-lock-file --json "$PIN"
build=(nix build --no-link --no-update-lock-file --print-out-paths)
case "$TASK" in
    probe)
        # A unique host canary prevents substituting or reusing this test.
        export CANARY="$work/canary"
        touch "$CANARY"
        # shellcheck disable=SC2016  # Expand marker and out only in the sandbox.
        step sandbox "${build[@]}" --impure --expr '
            let p = (builtins.getFlake (builtins.getEnv "PIN")).inputs.nixpkgs.legacyPackages.x86_64-linux;
            in p.runCommand "qualification-sandbox" { marker = builtins.getEnv "CANARY"; } "
                test ! -e \"$marker\"
                test \"$(tail -n +3 /proc/net/dev | cut -d: -f1 | xargs)\" = lo
                touch \"$out\"
            "'
        step qemu "${build[@]}" --inputs-from . nixpkgs#qemu_test
        qemu=$(cat "$work/qemu.out")
        "$qemu/bin/qemu-system-x86_64" --version
        "$qemu/bin/qemu-system-x86_64" -accel help
        ;;
    ci)
        # Together with the consumers job, these are all parts of just ci.
        step repository-and-flake nix develop --no-update-lock-file -c just check
        # A warm flake check reports only outstanding builds. Confirm all pinned results.
        step check-outputs "${build[@]}" --offline --no-substitute --impure --expr \
            'builtins.attrValues (builtins.getFlake (builtins.getEnv "PIN")).checks.x86_64-linux'
        [[ $(sort -u "$work/check-outputs.out" | wc -l) = 21 ]]
        echo 'All 21 pinned public check outputs are present.'
        step rocky-bundle nix develop --no-update-lock-file -c just rocky-bundle
        step history nix develop --no-update-lock-file -c repository-check history
        ;;
    consumers)
        step independent-flake nix develop --no-update-lock-file -c just consumer
        ;;
    browser)
        step node "${build[@]}" --inputs-from . nixpkgs#nodejs
        step playwright "${build[@]}" --inputs-from . nixpkgs#playwright-driver
        step chromium "${build[@]}" --inputs-from . nixpkgs#chromium
        node=$(cat "$work/node.out")/bin/node
        PLAYWRIGHT_DRIVER=$(cat "$work/playwright.out")
        CHROMIUM=$(cat "$work/chromium.out")/bin/chromium
        export PLAYWRIGHT_DRIVER CHROMIUM
        step node-runtime "$node" --version
        step chromium-executable test -x "$CHROMIUM"
        step chromium-runtime "$CHROMIUM" --version
        "$node" "$here/browser.cjs" 3>&1 > "$work/browser.out" 2> "$work/browser.log"
        ;;
    reproduce)
        step nine-forced-rebuilds bash "$here/reproduce.sh" "$work/proof" 3>&1
        ;;
    smoke)
        step offline-two-boot "${build[@]}" --impure --file infra/runner/pilot-check.nix smoke
        ;;
    module-test|remote-transport-test|greenfield-test|db2-lifecycle-test|portable-test|\
    module-test-kvm|remote-transport-test-kvm|greenfield-test-kvm|db2-lifecycle-test-kvm|portable-test-kvm)
        step "$TASK" "${build[@]}" "$PIN#$TASK"
        ;;
    *) exit 1 ;;
esac
[[ -z $(git status --porcelain) ]]
