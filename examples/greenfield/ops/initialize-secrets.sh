umask 077
test "$(id -u)" = 0
test "${1:-}" = --accept-ibm-license || { echo 'Supply --accept-ibm-license after reviewing the selected IBM terms.' >&2; exit 2; }
private=/var/lib/postdata-private
exec 9<"$private"
flock -x 9
if [[ -s "$private/db2.env" && -s "$private/reader" ]]; then
    for file in "$private/db2.env" "$private/reader"; do
        [[ -f "$file" && ! -L "$file" && $(stat -c '%u:%a' "$file") == 0:600 ]]
    done
    echo 'Existing credentials retained.'
    exit 0
fi
test ! -e "$private/db2.env" && test ! -e "$private/reader" || { echo 'Incomplete credential pair. Reconcile the existing files first.' >&2; exit 1; }
secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; echo; }
staging=$(mktemp -d "$private/credentials.XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT
{
    printf 'LICENSE=accept\nDB2INSTANCE=db2inst1\nDB2INST1_PASSWORD='
    secret
    printf '%s\n' 'DBNAME=' TO_CREATE_SAMPLEDB=false REPODB=false PERSISTENT_HOME=true BLU=false UPDATEAVAIL=NO
} > "$staging/db2.env"
secret > "$staging/reader"
ln "$staging/db2.env" "$private/db2.env"
ln "$staging/reader" "$private/reader"
