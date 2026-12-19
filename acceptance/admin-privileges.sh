#!/usr/bin/env bash
# Private test on a restricted, synthetic schema-008 CHADDRT. No password inputs.
set -euo pipefail
export LC_ALL=C
unset DB2OPTIONS DB2DBDFT
role=$(id -un)
[[ $# == 1 && $1 == CHADDRT && ( $role == chaddrr || $role == chaddrw ) ]] || exit 2
db2 connect to CHADDRT >/dev/null
trap 'db2 rollback >/dev/null; db2 terminate >/dev/null' EXIT
target=$(db2 -x "VALUES RTRIM(CURRENT SERVER)||':'||RTRIM(SESSION_USER)")
[[ ${target//[[:space:]]/} == "CHADDRT:${role^^}" ]]
denied() {
    local output
    # Keep the connected shell as the CLP parent across the diagnostic redirection.
    if output=$(exec db2 +c -x "$1" 2>&1); then echo "Unexpected database privilege for $role." >&2; exit 1; fi
    [[ $output == *SQLSTATE=42501* ]] || { echo "Expected privilege denial for $role." >&2; exit 1; }
}
if [[ $role == chaddrr ]]; then
    count=$(db2 -x 'SELECT COUNT(*) FROM chaddr.reader_manifest')
    [[ $count =~ ^[[:space:]]*8[[:space:]]*$ ]]
    denied 'SELECT * FROM chaddr.r00 FETCH FIRST ROW ONLY'
    denied 'CALL chaddr.publish(0)'
else
    denied 'DELETE FROM chaddr.r00 WHERE 1=0'
    denied 'UPDATE chaddr.r01 SET onrp=onrp WHERE 1=0'
    denied 'CALL chaddr.manage_edition_at(NULL,NULL,NULL,NULL)'
fi
denied 'SELECT applied_at FROM chaddr.schema_migration FETCH FIRST ROW ONLY'
denied 'UPDATE chaddr.schema_migration SET sha256=sha256 WHERE 1=0'
denied 'UPDATE chaddr.publication SET edition_id=edition_id WHERE 1=0'
denied 'DELETE FROM chaddr.bulk_lease WHERE 1=0'
denied 'UPDATE chaddr.attempt SET state=state WHERE 1=0'
denied 'SELECT sha256 FROM chaddr.expected_migration FETCH FIRST ROW ONLY'
denied 'UPDATE chaddr.expected_migration SET sha256=sha256 WHERE 1=0'
denied 'CALL chaddr.lock_directory()'
