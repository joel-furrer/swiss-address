# Executed by the explicit provisioning unit on the guarded Community host.
die() { echo "$*" >&2; exit 1; }
as_instance() { docker exec -i "$cid" "$with_maintenance_lock" su - db2inst1 -c "$1"; }
state=$STATE_DIRECTORY
# Retain the old Greenfield receipt and lock as additional collision guards.
if [[ -d /var/lib/postdata-private ]]; then
    exec 8</var/lib/postdata-private
    flock -n 8 || die "Another Greenfield administrative operation is running."

fi
[[ ! -e $state/pending ]] || die "Incomplete provisioning. Inspect the pending receipt and database before continuing."
if [[ -e $state/created || -e /var/lib/postdata-private/created ]]; then
    as_instance 'exec bash -s -- POSTDATA' < "$classification"
    die "Existing compatible manifest. Provisioning replay refused."
fi
as_instance 'test "$(id -un)" = db2inst1 && test "$DB2INSTANCE" = db2inst1 && test "$(hostname -s)" = postdb2' || die "Unexpected Db2 instance, identity or host."
catalog=$(as_instance 'LC_ALL=C db2 list db directory' 2>&1) || {
    [[ $catalog == *SQL1057W* || $catalog == *SQL1031N* ]] || die "Cannot verify the database directory."
}
if grep -Eiq 'Database (name|alias)[[:space:]]*=' <<< "$catalog"; then
    die "Existing catalog entry. Provisioning requires a dedicated empty instance."
fi
entry=$(docker exec "$cid" find /database/data -mindepth 1 -print -quit)
[[ -z $entry ]] || die "Database storage already contains files."
test -s "$product/share/swiss-address/db/authorize.sh"
printf '%s\n' 'postdb2 db2inst1 POSTDATA /database/data' > "$state/pending"
sync -f "$state"
as_instance "db2 'CREATE DATABASE POSTDATA ON /database/data DBPATH ON /database/data USING CODESET UTF-8 TERRITORY CH RESTRICTIVE AUTOCONFIGURE APPLY NONE'"
count=$(as_instance "db2 connect to POSTDATA >/dev/null && db2 -x \"select count(*) from syscat.schemata where schemaname='CHADDR'\"")
[[ $count =~ ^[[:space:]]*0[[:space:]]*$ ]] || die "Unexpected project schema in newly created database."
as_instance 'export SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA; exec bash -s -- POSTDATA' < "$product/share/swiss-address/db/authorize.sh"
as_instance 'db2 update db cfg for POSTDATA using LOGFILSIZ 4096 LOGPRIMARY 8 LOGSECOND 24'
as_instance 'db2 connect to POSTDATA >/dev/null && db2 "ALTER BUFFERPOOL IBMDEFAULTBP IMMEDIATE SIZE 131072" && db2 terminate'
mv -T "$state/pending" "$state/created"
sync -f "$state"
