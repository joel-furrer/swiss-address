#!/usr/bin/env bash
# Run in the full checkout on NixOS. Only project-owned release paths on Rocky are updated.
set -euo pipefail
cd "$(dirname "$0")/.."
target=swiss-address-vm-admin
opts=(-F "$HOME/.ssh/config" -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ConnectTimeout=8)
inspector=$(nix build --no-update-lock-file --no-link --print-out-paths .#rocky-inspector)
service=$(nix build --no-update-lock-file --no-link --print-out-paths .#rocky-service)
bundle=$(mktemp -d)
trap 'rm -rf -- "$bundle"' EXIT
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
install -m644 research/discovery/dictionary.tsv "$bundle/share"
install -m755 ingest/{import,test_interruption,verify_edition}.py "$bundle/ingest"
install -m755 db/{authorize,migrate,provision}.sh "$bundle/db"
install -m644 db/migrations/*.sql "$bundle/db/migrations"
cp -l "$bundle"/share/dictionary.tsv "$bundle"/ingest/import.py "$bundle/share/swiss-address/"
cp -l "$bundle/db/"{authorize,migrate}.sh "$bundle/share/swiss-address/db/"
cp -l "$bundle"/db/migrations/*.sql "$bundle/share/swiss-address/db/migrations/"
(cd "$bundle"; find bin libexec deploy share ingest db -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > SHA256SUMS)
release=$(sha256sum "$bundle/SHA256SUMS" | cut -d' ' -f1)
incoming=$(ssh "${opts[@]}" "$target" 'mktemp -d /tmp/swiss-address-release.XXXXXXXX')
[[ $incoming =~ ^/tmp/swiss-address-release\.[[:alnum:]]{8}$ ]]
scp -q -r "${opts[@]}" "$bundle/." "$target:$incoming/"
ssh "${opts[@]}" "$target" sudo -n bash -s -- "$incoming" "$release" <<'REMOTE'
set -euo pipefail
incoming=$1
release=$2
[[ $(hostname -s) == BBW141VB01 && $release =~ ^[0-9a-f]{64}$ ]]
[[ $incoming =~ ^/tmp/swiss-address-release\.[[:alnum:]]{8}$ ]]
base=/opt/swiss-address
getent passwd chaddrr >/dev/null
test -r /opt/ibm/db2/V12.1/lib64/libdb2o.so
test ! -L "$base"
install -d -m0755 "$base/releases"
stage=$(mktemp -d "$base/releases/.incoming.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cp -R --no-preserve=ownership "$incoming/." "$stage"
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
(
    helper_dir="$base/libexec"
    helper="$helper_dir/refresh-stats.py"
    policy=/etc/sudoers.d/swiss-address-runstats
    [[ $(stat -c '%u:%g:%a' "$base") == 0:0:755 ]]
    [[ ! -L $helper_dir && ! -L $helper && ! -L $policy ]]
    if [[ -d $helper_dir ]]; then
        [[ $(stat -c '%u:%g:%a' "$helper_dir") == 0:0:755 ]]
    else
        install -d -m0755 -o root -g root "$helper_dir"
    fi
    if [[ -e $helper ]]; then
        [[ -f $helper && $(stat -c '%u:%g:%a' "$helper") == 0:0:755 ]]
        cmp -s db/refresh-stats.py "$helper" ||
            { [[ -n $old ]] && cmp -s "$base/$old/db/refresh-stats.py" "$helper"; }
    fi
    if [[ -e $policy ]]; then
        [[ -f $policy && $(stat -c '%u:%g:%a' "$policy") == 0:0:440 ]]
        cmp -s deploy/swiss-address-runstats.sudoers "$policy"
    fi
    helper_tmp=$(mktemp "$helper_dir/.refresh-stats.XXXXXXXX")
    trap 'rm -f -- "$helper_tmp" "${policy_tmp:-}"' EXIT
    policy_tmp=$(mktemp /etc/sudoers.d/.swiss-address-runstats.XXXXXXXX)
    install -m0755 -o root -g root db/refresh-stats.py "$helper_tmp"
    install -m0440 -o root -g root deploy/swiss-address-runstats.sudoers "$policy_tmp"
    /usr/sbin/visudo -cf "$policy_tmp"
    mv -Tf "$helper_tmp" "$helper"
    mv -Tf "$policy_tmp" "$policy"
)
install -d -m0755 /etc/swiss-address
install -m0644 deploy/{runtime.env,odbc.ini} /etc/swiss-address/
install -m0644 deploy/swiss-address.service /etc/systemd/system/swiss-address.service
ln -s "releases/$release" "$stage.link"
mv -Tf "$stage.link" "$base/current"
systemctl daemon-reload
systemctl enable swiss-address.service
ready() {
    curl -fsS --retry 5 --retry-connrefused --retry-delay 1 --max-time 15 http://127.0.0.1:8786/api/v1/ready |
        python3 -c 'import json,sys; s=json.load(sys.stdin); sys.exit(0 if s["database"]=="CHADDR" and s["ready"] is True else 1)'
}
if ! systemctl restart swiss-address.service || ! ready; then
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
