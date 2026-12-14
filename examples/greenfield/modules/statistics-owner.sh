#!/bin/bash
set -euo pipefail
test "$#" = 0
export DB2INSTANCE=db2inst1 DB2CODEPAGE=1208
export ODBCSYSINI=/etc ODBCINI=/etc/odbc.ini
export PATH=/opt/ibm/db2/V12.1/bin:/usr/bin:/bin
export LD_LIBRARY_PATH=/opt/ibm/db2/V12.1/lib64
export SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA
exec /usr/local/bin/swiss-address refresh-stats POSTDATA
