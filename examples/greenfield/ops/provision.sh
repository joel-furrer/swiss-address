readonly instance=db2inst1
readonly data=/database/data
as_instance() {
  docker exec -i postdata su - "$instance" -c "$1"
}
test "$(id -u)" = 0
exec 9</var/lib/postdata-private
flock -x 9
test -s /var/lib/postdata-private/db2.env
if ! test -f /var/lib/postdata-private/created; then
  # SQL1057W is Db2's empty system directory response.
  catalog=$(as_instance 'db2 list db directory' 2>&1) || {
    [[ $catalog == *SQL1057W* || $catalog == *SQL1031N* ]] || { echo "$catalog" >&2; exit 1; }
  }
  if grep -Eiq 'Database (name|alias)[[:space:]]*=' <<< "$catalog"; then
    echo 'Catalog already contains a database. Reconcile creation before retrying.' >&2
    exit 1
  fi
  entry=$(docker exec postdata find /database/data -mindepth 1 -print -quit)
  [[ -z $entry ]] || { echo 'Database storage already contains files. Reconcile before retrying.' >&2; exit 1; }
  as_instance "db2 'CREATE DATABASE POSTDATA ON $data DBPATH ON $data USING CODESET UTF-8 TERRITORY CH RESTRICTIVE AUTOCONFIGURE APPLY NONE'"
  schema_count=$(as_instance "db2 connect to POSTDATA >/dev/null && db2 -x \"select count(*) from syscat.schemata where schemaname='CHADDR'\"")
  [[ $schema_count =~ ^[[:space:]]*0[[:space:]]*$ ]]
  printf 'Pre-migration CHADDR schemas: 0\n'
  touch /var/lib/postdata-private/created
fi
pkg=$(dirname "$(dirname "$(readlink -f "$(command -v swiss-address)")")")
test -s "$pkg/share/swiss-address/db/authorize.sh"
as_instance "export SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA; bash $pkg/share/swiss-address/db/authorize.sh POSTDATA"
as_instance 'db2 update db cfg for POSTDATA using LOGFILSIZ 4096 LOGPRIMARY 8 LOGSECOND 24'
as_instance 'db2 connect to POSTDATA >/dev/null && db2 "ALTER BUFFERPOOL IBMDEFAULTBP IMMEDIATE SIZE 131072" && db2 terminate'
