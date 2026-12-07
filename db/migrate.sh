#!/usr/bin/env bash
# Invoke as chaddrm with the project database name and a reviewed release directory.
set -euo pipefail
export LC_ALL=C
if [[ -z ${SWISS_ADDRESS_ADMIN_DATABASE+x} ]]; then
    export DB2INSTANCE=db2inst1 PATH=/opt/ibm/db2/V12.1/bin:$PATH
fi
unset DB2DBDFT DB2OPTIONS
database=${1:-}
[[ $(id -un) == chaddrm && $database =~ ^[A-Z][A-Z0-9_]{0,7}$ ]] || exit 2
if [[ -n ${SWISS_ADDRESS_ADMIN_DATABASE+x} ]]; then
    [[ $database == "$SWISS_ADDRESS_ADMIN_DATABASE" ]] || exit 2
else
    [[ $database == CHADDRT || $database == CHADDR ]] || exit 2
fi
migration_dir=$(cd "$(dirname "$0")/migrations" && pwd)
db2 connect to "$database" >/dev/null
trap 'db2 rollback >/dev/null; db2 connect reset >/dev/null' EXIT
actual=$(db2 -x 'VALUES CURRENT SERVER')
[[ $actual =~ ^[[:space:]]*$database[[:space:]]*$ ]]
identity=$(db2 -x "SELECT RTRIM(SESSION_USER) || '/' || RTRIM(owner) FROM syscat.schemata WHERE schemaname='CHADDR'")
[[ $identity =~ ^[[:space:]]*CHADDRM/CHADDRM[[:space:]]*$ ]] || { echo "Expected a dedicated CHADDR schema owned by CHADDRM" >&2; exit 1; }
if ! result=$(db2 -x 'SELECT COUNT(*) FROM chaddr.schema_migration'); then
    if [[ $result != *SQL0204N* || $result != *CHADDR.SCHEMA_MIGRATION* ]]; then
        echo "$result" >&2
        exit 1
    fi
    db2 'CREATE TABLE chaddr.schema_migration (version INTEGER NOT NULL PRIMARY KEY, sha256 CHAR(64) NOT NULL, applied_at TIMESTAMP NOT NULL DEFAULT CURRENT TIMESTAMP)'
fi
for file in "$migration_dir"/*.sql; do
    name=${file##*/}
    [[ $name =~ ^([0-9]{3})_[a-z_]+\.sql$ ]]
    version=$((10#${BASH_REMATCH[1]}))
    digest=$(sha256sum "$file" | cut -d' ' -f1)
    db2 +c 'LOCK TABLE chaddr.schema_migration IN EXCLUSIVE MODE' >/dev/null
    applied=$(db2 +c -x "SELECT COALESCE(MAX(sha256),'ABSENT') FROM chaddr.schema_migration WHERE version=$version")
    if [[ $applied =~ ^[[:space:]]*$digest[[:space:]]*$ ]]; then
        db2 commit >/dev/null
        echo "Verified applied migration $name"
        continue
    fi
    if [[ ! $applied =~ ^[[:space:]]*ABSENT[[:space:]]*$ ]]; then
        echo "Migration checksum differs for $name" >&2
        exit 1
    fi
    db2 +c -s -td@ -f "$file"
    db2 +c "INSERT INTO chaddr.schema_migration (version,sha256) VALUES ($version,'$digest')"
    db2 commit
    echo "Applied $name"
done
