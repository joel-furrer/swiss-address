#!/usr/bin/env bash
# Install under the migration owner's control. Invoke with its trusted Db2 profile.
set -euo pipefail
export LC_ALL=C
database=${1:-}
[[ $# == 1 && $(id -un) == chaddrm && $database =~ ^[A-Z][A-Z0-9_]{0,7}$ ]]
[[ $database == "${SWISS_ADDRESS_ADMIN_DATABASE:?set the dedicated database in the owner environment}" ]]
unset DB2OPTIONS DB2DBDFT
db2 "connect to $database" >/dev/null
trap 'db2 terminate >/dev/null' EXIT
identity=$(db2 -x "VALUES RTRIM(CURRENT SERVER) || '/' || RTRIM(SESSION_USER)")
[[ $identity =~ ^[[:space:]]*$database/CHADDRM[[:space:]]*$ ]]
db2 'SET CURRENT LOCK TIMEOUT 15'
for kind in 00 01 02 03 04 05 06 07 08; do
    db2 "RUNSTATS ON TABLE CHADDR.R$kind AND INDEXES ALL ALLOW WRITE ACCESS"
done
