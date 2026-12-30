#!/usr/bin/env bash
# From the repository root. No credential, server or licensed data required.
set -euo pipefail
umask 077

package() {
    nix build --no-update-lock-file --no-link --print-out-paths --inputs-from . "nixpkgs#$1"
}
node="$(package nodejs)/bin/node"
PLAYWRIGHT_DRIVER=$(package playwright-driver)
CHROMIUM="$(package chromium)/bin/chromium"
export PLAYWRIGHT_DRIVER CHROMIUM
"$node" .github/qualification/browser.cjs 3>&1

# Deque axe-core (MPL-2.0) is a test input only. Keep its notice intact.
archive=$(nix eval --raw --expr 'builtins.fetchurl {
    url = "https://registry.npmjs.org/axe-core/-/axe-core-4.14.1.tgz";
    sha256 = "sha256-5rDOArhNiS4uM+QDSF5/PWwp4r5t9l2vRNibpWQTl0U=";
}')
axe=$(mktemp)
trap 'rm -f -- "$axe"' EXIT
tar -xOzf "$archive" package/axe.min.js > "$axe"
"$node" acceptance/accessibility.cjs "$axe"
