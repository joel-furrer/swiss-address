# Read-only classification after verifying a project creation receipt.
set -euo pipefail
export LC_ALL=C
unset DB2OPTIONS DB2DBDFT
die() { echo "$*" >&2; exit 1; }
case "$1:$(hostname -s)" in
    CHADDR:BBW141VB01|CHADDRT:BBW141VB01|POSTDATA:postdb2) ;;
    *) die "Unexpected host or database for provisioning receipt." ;;
esac
[[ $(id -un) == db2inst1 && $DB2INSTANCE == db2inst1 ]] || die "Expected db2inst1 local authentication."
db2 connect to "$1" >/dev/null || die "Cannot connect to the receipted database. Check instance and storage."
trap 'db2 terminate >/dev/null' EXIT
target=$(db2 -x "VALUES RTRIM(CURRENT SERVER)||':'||RTRIM(SESSION_USER)")
[[ ${target//[[:space:]]/} == "$1:DB2INST1" ]] || die "Creation receipt conflicts with the connected server or authorization identity."
owner=$(db2 -x "SELECT COALESCE(MAX(OWNER),'ABSENT') FROM SYSCAT.SCHEMATA WHERE SCHEMANAME='CHADDR'")
case ${owner//[[:space:]]/} in
    ABSENT) die "Incomplete provisioning. The project schema is absent." ;;
    CHADDRM) ;;
    *) die "Incompatible existing project schema owner. Inspect the target." ;;
esac
ledger=$(db2 -x "SELECT COUNT(*) FROM SYSCAT.TABLES WHERE TABSCHEMA='CHADDR' AND TABNAME='SCHEMA_MIGRATION' AND TYPE='T'")
if [[ $ledger =~ ^[[:space:]]*0[[:space:]]*$ ]]; then
    die "Existing target already provisioned without a migration ledger. Verify grants and run the explicit migration."
fi
[[ $ledger =~ ^[[:space:]]*1[[:space:]]*$ ]] || die "Incompatible migration ledger object."
verify_ledger
