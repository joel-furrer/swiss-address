#!/bin/bash
set -euo pipefail
test "$#" = 0
cd /
exec /usr/bin/env -i HOME=/home/chaddrv DB2INSTANCE=db2inst1 DB2CODEPAGE=1208 \
    ODBCSYSINI=/etc ODBCINI=/etc/odbc.ini \
    PATH=/opt/ibm/db2/V12.1/bin:/usr/bin:/bin \
    LD_LIBRARY_PATH=/opt/ibm/db2/V12.1/lib64 \
    SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA \
    @loader@ --library-path @libraries@ /usr/local/bin/swiss-address verify-publish POSTDATA
