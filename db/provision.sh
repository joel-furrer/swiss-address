#!/usr/bin/env bash
# Run on the approved Rocky VM as root. Database and user names are fixed.
set -euo pipefail
database=${1:-}
[[ $(id -u) == 0 && $(hostname -s) == BBW141VB01 && ( $database == CHADDRT || $database == CHADDR ) ]] || exit 2
instance=db2inst1
storage=/data/dbstorage/swiss-address
state=/var/lib/swiss-address/db-setup
sudo -nu "$instance" test -d /opt/ibm/db2/V12.1
guarded_create() {
    sudo -n -iu "$instance" bash -s -- "$database" "$storage" "$1" <<'INSTANCE'
set -eo pipefail
. "$HOME/sqllib/db2profile"
db=$1
dir=$2
[[ $DB2INSTANCE == db2inst1 && $(id -un) == db2inst1 ]]
catalog=$(LC_ALL=C db2 list db directory 2>&1) || {
    [[ $catalog == *SQL1057W* || $catalog == *SQL1031N* ]] || { echo "Cannot verify the instance catalog." >&2; exit 1; }
}
if grep -Eiq "(Database (name|alias))[[:space:]]*=[[:space:]]*$db[[:space:]]*$" <<< "$catalog"; then
    echo "$db is already catalogued without a project creation receipt" >&2
    exit 1
fi
[[ $3 == check ]] && exit 0
[[ $3 == create ]]
db2 "CREATE DATABASE $db ON $dir DBPATH ON $dir USING CODESET UTF-8 TERRITORY CH RESTRICTIVE AUTOCONFIGURE APPLY NONE"
INSTANCE
}
# An occupied target must fail before creating service identities or storage.
[[ ! -L "$state/$database" ]]
if [[ ! -e "$state/$database" ]]; then guarded_create check; fi
if [[ ! -e "$state" ]]; then
    for account in chaddrm chaddrw chaddrr chaddrv; do
        if getent passwd "$account" >/dev/null || getent group "$account" >/dev/null; then
            echo "Service identity collision: $account" >&2
            exit 1
        fi
    done
    [[ ! -e "$storage" && ! -L "$storage" ]]
    [[ ! -L /var/lib/swiss-address ]]
    [[ -d /var/lib/swiss-address ]] || install -d -m 0755 /var/lib/swiss-address
    install -d -m 0700 "$state"
    [[ ! -e /var/lib/swiss-address/db-users && ! -L /var/lib/swiss-address/db-users ]]
    install -d -m 0755 /var/lib/swiss-address/db-users
    install -d -m 0700 -o "$instance" -g db2iadm1 "$storage"
fi
[[ ! -L "$state" && $(stat -c '%U:%a' "$state") == root:700 ]]
for account in chaddrm chaddrw chaddrr chaddrv; do
    account_home=/var/lib/swiss-address/db-users/$account
    if ! getent passwd "$account" >/dev/null; then
        useradd --system --user-group --create-home --home-dir "$account_home" --shell /sbin/nologin "$account"
    fi
    [[ $(getent passwd "$account" | cut -d: -f6-7) == "$account_home:/sbin/nologin" ]]
    [[ $(id -Gn "$account") == "$account" ]]
done
[[ $(stat -c '%U:%G' "$storage") == "$instance:db2iadm1" ]]
# Local Db2 clients read the instance-maintained directory below this parent.
# Grant traversal to the project users without exposing directory listings.
setfacl -m u:chaddrm:--x,u:chaddrw:--x,u:chaddrr:--x,u:chaddrv:--x "$storage"
if [[ ! -e "$state/$database" ]]; then
    [[ $(df -Pm "$storage" | awk 'NR==2 {print $4}') -ge 8192 ]]
    guarded_create create
    touch "$state/$database"
fi
# Feed the reviewed script on stdin even when the staging directory is private to root.
authorize=$(cd "$(dirname "$0")" && pwd)/authorize.sh
sudo -n -iu "$instance" bash -c '
    set -eo pipefail
    . "$HOME/sqllib/db2profile"
    export SWISS_ADDRESS_ADMIN_DATABASE="$1"
    exec bash -s -- "$1"
' bash "$database" < "$authorize"
