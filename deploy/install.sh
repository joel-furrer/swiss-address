#!/usr/bin/env bash
# Run in the full checkout on NixOS. Only project-owned release paths on Rocky are updated.
set -euo pipefail
cd "$(dirname "$0")/.."
target=swiss-address-vm-admin
opts=(-F "$HOME/.ssh/config" -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ConnectTimeout=8)
bundle=$(mktemp -d)
trap 'rm -rf -- "$bundle"' EXIT
bash deploy/bundle.sh "$bundle"
release=$(sha256sum "$bundle/SHA256SUMS" | cut -d' ' -f1)
incoming=$(ssh "${opts[@]}" "$target" 'mktemp -d /tmp/swiss-address-release.XXXXXXXX')
[[ $incoming =~ ^/tmp/swiss-address-release\.[[:alnum:]]{8}$ ]]
scp -q -p -r "${opts[@]}" "$bundle/." "$target:$incoming/"
ssh "${opts[@]}" "$target" sudo -n bash -s -- "$incoming" "$release" <<'REMOTE'
set -euo pipefail
incoming=$1
release=$2
[[ $(hostname -s) == BBW141VB01 && $release =~ ^[0-9a-f]{64}$ ]]
[[ $incoming =~ ^/tmp/swiss-address-release\.[[:alnum:]]{8}$ ]]
base=/opt/swiss-address
command -v jq >/dev/null
getent passwd chaddrr >/dev/null
test -r /opt/ibm/db2/V12.1/lib64/libdb2o.so
test ! -L "$base"
install -d -m0755 "$base/releases"
exec 9<"$base/releases"
flock -n 9 || { echo "Another SwissAddress deployment is running" >&2; exit 1; }
stage=$(mktemp -d "$base/releases/.incoming.XXXXXXXX")
trap 'rm -rf -- "$stage"; rm -f -- "$stage.link" "${helper_tmp:-}" "${policy_tmp:-}"' EXIT
# Preserve service access even if the remote administrator uses umask 077.
# Keep the staging root private until the checksum check succeeds.
(umask 022; cp -R --no-preserve=ownership "$incoming/." "$stage")
cd "$stage"
test -z "$(find . -type l -print -quit)"
test "$(sha256sum SHA256SUMS | cut -d' ' -f1)" = "$release"
sha256sum --check --strict --status SHA256SUMS
chmod 0755 "$stage"
if test -d "$base/releases/$release"; then
    (cd "$base/releases/$release"; sha256sum --check --strict --status "$stage/SHA256SUMS")
else
    mv -T "$stage" "$base/releases/$release"
fi
cd "$base/releases/$release"
# Checksums alone cannot detect an inaccessible previously installed tree.
runuser -u chaddrr -- test -x "$PWD/bin/swiss-address" ||
    { echo "Release executable is inaccessible to chaddrr" >&2; exit 1; }
old=$(readlink "$base/current" || true)
[[ -z $old || $old =~ ^releases/[0-9a-f]{64}$ ]]
if [[ -n $old ]]; then
    test -d "$base/$old" && test -f "$base/$old/deploy/swiss-address.service"
else
    test ! -e "$base/current" && test ! -L "$base/current"
    test ! -e /etc/systemd/system/swiss-address.service
fi
# The only delegated operation has a fixed, root-owned executable and two exact targets.
# Validate collisions and both staged files before allowing the writer to execute it.
prepare_helper() {
    helper_dir="$base/libexec"
    helper="$helper_dir/swiss-address"
    policy=/etc/sudoers.d/swiss-address-native-runstats
    [[ $(stat -c '%u:%g:%a' "$base") == 0:0:755 ]]
    [[ ! -L $helper_dir && ! -L $helper && ! -L $policy ]]
    if [[ -d $helper_dir ]]; then
        [[ $(stat -c '%u:%g:%a' "$helper_dir") == 0:0:755 ]]
    else
        install -d -m0755 -o root -g root "$helper_dir"
    fi
    if [[ -e $helper ]]; then
        [[ -f $helper && $(stat -c '%u:%g:%a' "$helper") == 0:0:755 ]]
        cmp -s bin/swiss-address "$helper" ||
            { [[ -n $old ]] && cmp -s "$base/$old/bin/swiss-address" "$helper"; }
    fi
    existing_policy=false
    if [[ -e $policy ]]; then
        existing_policy=true
        [[ -f $policy && $(stat -c '%u:%g:%a' "$policy") == 0:0:440 ]]
        cmp -s deploy/swiss-address-runstats.sudoers "$policy"
    fi
    helper_tmp=$(mktemp "$helper_dir/.refresh-stats.XXXXXXXX")
    policy_tmp=$(mktemp /etc/sudoers.d/.swiss-address-runstats.XXXXXXXX)
    install -m0755 -o root -g root bin/swiss-address "$helper_tmp"
    install -m0440 -o root -g root deploy/swiss-address-runstats.sudoers "$policy_tmp"
    /usr/sbin/visudo -cf "$policy_tmp"
}
activate_helper() {
    # Replace the executable last so a failed readiness check keeps the prior helper.
    # The existing policy, when present, was verified byte for byte during preparation.
    mv -Tf "$policy_tmp" "$policy" || return 1
    if ! mv -Tf "$helper_tmp" "$helper"; then
        if [[ $existing_policy == false ]]; then
            cmp -s deploy/swiss-address-runstats.sudoers "$policy" && rm -- "$policy"
        fi
        return 1
    fi
}
prepare_helper
install -d -m0755 /etc/swiss-address
install -m0644 deploy/{runtime.env,odbc.ini} /etc/swiss-address/
install -m0644 deploy/swiss-address.service /etc/systemd/system/swiss-address.service
ln -s "releases/$release" "$stage.link"
mv -Tf "$stage.link" "$base/current"
systemctl daemon-reload
systemctl enable swiss-address.service
ready() {
    curl -fsS --retry 5 --retry-connrefused --retry-delay 1 --max-time 15 http://127.0.0.1:8786/api/v1/ready |
        jq -e '.database == "CHADDR" and .ready == true and .published == true' >/dev/null
}
if ! systemctl restart swiss-address.service || ! ready || ! activate_helper; then
    if test -n "$old"; then
        ln -s "$old" "$stage.link"
        mv -Tf "$stage.link" "$base/current"
        install -m0644 "$base/current/deploy/"{runtime.env,odbc.ini} /etc/swiss-address/
        install -m0644 "$base/current/deploy/swiss-address.service" /etc/systemd/system/
        systemctl daemon-reload
        systemctl restart swiss-address.service
    fi
    exit 1
fi
rm -rf -- "$incoming"
printf 'Installed release %s\n' "$release"
REMOTE
