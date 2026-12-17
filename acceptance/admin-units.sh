#!/usr/bin/env bash
# Run one approved drill per invocation on a disposable Community-profile guest.
set -euo pipefail
[[ $# == 2 && $2 =~ ^[a-f0-9]{32}$ && $(cat /etc/machine-id) == "$2" ]] ||
    { echo 'Supply a drill and the independently verified disposable guest machine ID.' >&2; exit 2; }
[[ $(id -u) == 0 ]] || exit 2
export SWISS_ADDRESS_API_URL=http://127.0.0.1:8786/api/v1
start() { systemctl start "swiss-address-$1.service"; }
reject() {
    if start "$1"; then echo "Unexpected success of $1" >&2; exit 1; fi
    local invocation
    invocation=$(systemctl show --property=InvocationID --value "swiss-address-$1.service")
    [[ $invocation =~ ^[a-f0-9]{32}$ ]]
    journalctl --no-pager "_SYSTEMD_INVOCATION_ID=$invocation" | grep -E "$2" >/dev/null
}
case "$1" in
    fresh-provision)
        start provision
        reject provision "already provisioned|Existing compatible manifest|Incomplete provisioning|Existing catalog entry|storage already contains files"
        start migrate
        start migrate
        ;;
    existing-target) reject provision "already provisioned|Existing compatible manifest|Incomplete provisioning|Existing catalog entry|storage already contains files" ;;
    import-replay)
        start import
        first=$(swiss-address edition)
        start import
        second=$(swiss-address edition)
        [[ $first == "$second" ]]
        ;;
    authenticated-restart)
        first=$(swiss-address edition)
        trap 'systemctl start docker-postdata.service' EXIT
        systemctl stop docker-postdata.service
        curl -fsS --max-time 10 http://127.0.0.1:8786/api/v1/live >/dev/null
        [[ $(curl -sS -o /dev/null --max-time 45 -w '%{http_code}' http://127.0.0.1:8786/api/v1/ready) == 503 ]]
        systemctl start docker-postdata.service
        trap - EXIT
        timeout 120 bash -c 'until swiss-address health >/dev/null 2>&1; do sleep 1; done'
        [[ $(swiss-address edition) == "$first" ]]
        ;;
    offline-backup)
        before=$(systemctl show -p ActiveState --value swiss-address.service)
        start backup
        [[ $(systemctl show -p ActiveState --value swiss-address.service) == "$before" ]]
        ;;
    backup-refusal)
        # Operator keeps another Db2 session connected during this drill.
        before=$(systemctl show -p ActiveState --value swiss-address.service)
        reject backup "Other sessions are connected"
        [[ $(systemctl show -p ActiveState --value swiss-address.service) == "$before" ]]
        ;;
    isolated-restore)
        start restore-database
        reject restore-database "Restore drill requires an isolated empty instance"
        ;;
    *) echo 'Unknown administrative qualification drill.' >&2; exit 2 ;;
esac
