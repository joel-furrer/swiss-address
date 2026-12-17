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
    image-state)
        # Observe the exact process image and database contents on each side of an approved upgrade.
        expected=${SWISS_ADDRESS_EXPECTED_IMAGE:?supply the reviewed image with its registry digest}
        [[ $expected =~ ^[a-zA-Z0-9./:_-]+@sha256:[a-f0-9]{64}$ ]]
        export DOCKER_HOST=unix:///run/docker.sock
        unset DOCKER_CONTEXT
        cid=$(cat /run/swiss-address-db2/container-id)
        [[ $cid =~ ^[a-f0-9]{64}$ ]]
        image=$(timeout 10 docker image inspect --format '{{.Id}}' "$expected")
        actual=$(timeout 10 docker inspect --format '{{.Name}} {{.Config.Hostname}} {{.Config.Image}} {{.Image}} {{.State.Health.Status}}' "$cid")
        [[ $actual == "/postdata postdb2 $expected $image healthy" ]]
        snapshot=$(timeout 120 docker exec -i "$cid" su - db2inst1 -c 'bash -se' <<'SQL' | sha256sum
set -euo pipefail
export LC_ALL=C
unset DB2DBDFT DB2OPTIONS
db2 connect to POSTDATA >/dev/null
trap 'db2 terminate >/dev/null' EXIT
target=$(db2 -x "VALUES RTRIM(CURRENT SERVER) || ':' || RTRIM(SESSION_USER)")
[[ ${target//[[:space:]]/} == POSTDATA:DB2INST1 ]]
db2 -x 'select version,sha256 from chaddr.schema_migration order by version'
db2 -x 'select edition_id from chaddr.publication order by edition_id'
db2 -x "select attempt_id,archive_sha256,state,coalesce(char(retired_at),'') from chaddr.attempt where state='PUBLISHED' order by attempt_id"
for table in 00 01 02 03 04 05 06 07 08; do db2 -x "select count_big(*) from chaddr.v$table"; done
SQL
        )
        printf '%s\n' "$snapshot"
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
