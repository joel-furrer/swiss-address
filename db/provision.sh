#!/usr/bin/env bash
# Run on the approved Rocky VM as root. Database and user names are fixed.
set -euo pipefail
database=${1:-}
[[ $(id -u) == 0 && $(hostname -s) == BBW141VB01 && ( $database == CHADDRT || $database == CHADDR ) ]] || exit 2
instance=db2inst1
storage=/data/dbstorage/swiss-address
state=/var/lib/swiss-address/db-setup
sudo -nu "$instance" test -d /opt/ibm/db2/V12.1
if [[ ! -e "$state" ]]; then
    for account in chaddrm chaddrw chaddrr; do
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
for account in chaddrm chaddrw chaddrr; do
    account_home=/var/lib/swiss-address/db-users/$account
    if ! getent passwd "$account" >/dev/null; then
        useradd --system --user-group --create-home --home-dir "$account_home" --shell /sbin/nologin "$account"
    fi
    [[ $(getent passwd "$account" | cut -d: -f6-7) == "$account_home:/sbin/nologin" ]]
    [[ $(id -Gn "$account") == "$account" ]]
done
[[ $(stat -c '%U:%G' "$storage") == "$instance:db2iadm1" ]]
# Local Db2 clients read the instance-maintained directory below this parent.
# Grant traversal to the three project users without exposing directory listings.
setfacl -m u:chaddrm:--x,u:chaddrw:--x,u:chaddrr:--x "$storage"
if [[ ! -e "$state/$database" ]]; then
    [[ $(df -Pm "$storage" | awk 'NR==2 {print $4}') -ge 8192 ]]
    sudo -n -iu "$instance" bash -s -- "$database" "$storage" <<'INSTANCE'
set -eo pipefail
. "$HOME/sqllib/db2profile"
db=$1
dir=$2
[[ $DB2INSTANCE == db2inst1 ]]
catalog=$(LC_ALL=C db2 list db directory)
if grep -Eiq "(Database (name|alias))[[:space:]]*=[[:space:]]*$db[[:space:]]*$" <<< "$catalog"; then
    echo "$db is already catalogued without a project creation receipt" >&2
    exit 1
fi
db2 "CREATE DATABASE $db ON $dir DBPATH ON $dir USING CODESET UTF-8 TERRITORY CH RESTRICTIVE AUTOCONFIGURE APPLY NONE"
INSTANCE
    touch "$state/$database"
fi
sudo -n -iu "$instance" bash -s -- "$database" <<'INSTANCE'
set -eo pipefail
. "$HOME/sqllib/db2profile"
db=$1
db2 -s -td@ -f /dev/stdin <<SQL
CONNECT TO $db@
BEGIN ATOMIC
    IF CURRENT SERVER <> '$db' THEN SIGNAL SQLSTATE '75001' SET MESSAGE_TEXT='Expected project database'; END IF;
END@
GRANT CONNECT, CREATETAB, BINDADD ON DATABASE TO USER CHADDRM@
GRANT CONNECT ON DATABASE TO USER CHADDRW@
GRANT CONNECT ON DATABASE TO USER CHADDRR@
GRANT USAGE ON WORKLOAD SYSDEFAULTUSERWORKLOAD TO USER CHADDRM, USER CHADDRW, USER CHADDRR@
GRANT USE OF TABLESPACE USERSPACE1 TO USER CHADDRM@
GRANT EXECUTE ON PACKAGE NULLID.SQLC2Q32 TO USER CHADDRM, USER CHADDRW, USER CHADDRR@
GRANT EXECUTE ON PACKAGE NULLID.SQLUAQ23 TO USER CHADDRW@
GRANT EXECUTE ON PACKAGE NULLID.SQLUFQ18 TO USER CHADDRW@
GRANT EXECUTE ON PACKAGE NULLID.SQLUOQ02 TO USER CHADDRW@
GRANT EXECUTE ON PACKAGE NULLID.SQLUKQ0D TO USER CHADDRW@
GRANT EXECUTE ON PACKAGE NULLID.SQLUPQ01 TO USER CHADDRW@
GRANT EXECUTE ON PACKAGE NULLID.SQLUBQ06 TO USER CHADDRW@
GRANT EXECUTE ON PACKAGE NULLID.SQLUCQ0A TO USER CHADDRW@
GRANT SELECT ON SYSCAT.PACKAGES TO USER CHADDRW@
GRANT SELECT ON SYSCAT.FUNCTIONS TO USER CHADDRW@
GRANT SELECT ON SYSCAT.DATAPARTITIONS TO USER CHADDRW@
GRANT SELECT ON SYSIBM.SYSCOLUMNS TO USER CHADDRW@
GRANT EXECUTE ON SPECIFIC FUNCTION SYSPROC.BASE_TABLE TO USER CHADDRW@
GRANT SELECT ON SYSCAT.TABLES TO USER CHADDRW@
GRANT EXECUTE ON PACKAGE NULLID.SYSSTAT TO USER CHADDRM, USER CHADDRW, USER CHADDRR@
GRANT EXECUTE ON PACKAGE NULLID.SYSSH200 TO USER CHADDRM, USER CHADDRW, USER CHADDRR@
GRANT EXECUTE ON PACKAGE NULLID.SYSSN200 TO USER CHADDRM, USER CHADDRW, USER CHADDRR@
CONNECT RESET@
SQL
db2 connect to "$db" >/dev/null
server=$(db2 -x 'VALUES CURRENT SERVER')
[[ $server =~ ^[[:space:]]*$db[[:space:]]*$ ]]
owner=$(db2 -x "SELECT COALESCE(MAX(OWNER),'ABSENT') FROM SYSCAT.SCHEMATA WHERE SCHEMANAME='CHADDR'")
if [[ $owner =~ ^[[:space:]]*ABSENT[[:space:]]*$ ]]; then
    db2 'CREATE SCHEMA CHADDR AUTHORIZATION CHADDRM'
elif [[ ! $owner =~ ^[[:space:]]*CHADDRM[[:space:]]*$ ]]; then
    echo "Project schema owner mismatch" >&2
    exit 1
fi
db2 connect reset
INSTANCE
