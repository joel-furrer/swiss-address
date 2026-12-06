#!/usr/bin/env bash
# Run the read-only probe on a Rocky 9 x86_64 client with an existing IBM CLI installation.
set +x
set -euo pipefail
umask 077

: "${CHADDR_CLI_ROOT:?absolute path to the approved 64-bit IBM clidriver directory}"
: "${CHADDR_TLS_HOST:?certificate DNS name of the approved Db2 server}"
: "${CHADDR_TLS_PORT:?TLS listener port supplied by the Db2 administrator}"
: "${CHADDR_CA:?path to a verified CA or pinned self-signed server certificate}"
: "${SWISSADDRESS_TEST_USER:?dedicated unprivileged CHADDRT login}"
probe=${1:?path to the compiled read_only executable}
if [[ ! -x "$probe" || ! -r "$CHADDR_CA" || ! -r "$CHADDR_CLI_ROOT/lib/libdb2o.so" ||
      ! -x "$CHADDR_CLI_ROOT/bin/db2cli" || "$CHADDR_CLI_ROOT" != /* ||
      "$CHADDR_CLI_ROOT" == *$'\n'* || "$CHADDR_CLI_ROOT" == *$'\r'* ||
      ! "$CHADDR_TLS_HOST" =~ ^[[:alnum:]][[:alnum:].-]*$ ||
      ! "$CHADDR_TLS_PORT" =~ ^[1-9][0-9]{0,4}$ ]]; then
    echo "Check the probe, client directory, certificate, DNS name and port." >&2
    exit 2
fi
if (( CHADDR_TLS_PORT > 65535 )); then
    echo "TLS port exceeds 65535." >&2
    exit 2
fi

config_dir=$(mktemp -d /tmp/chaddrt-client.XXXXXXXX)
trap 'rm -rf -- "$config_dir"' EXIT
cp -- "$CHADDR_CA" "$config_dir/server.pem"
cat > "$config_dir/db2dsdriver.cfg" <<XML
<configuration>
    <dsncollection>
        <dsn alias="CHADDRT" name="CHADDRT" host="$CHADDR_TLS_HOST" port="$CHADDR_TLS_PORT">
            <parameter name="SecurityTransportMode" value="SSL"/>
            <parameter name="SSLServerCertificate" value="$config_dir/server.pem"/>
            <parameter name="SSLClientHostnameValidation" value="Basic"/>
        </dsn>
    </dsncollection>
    <databases>
        <database name="CHADDRT" host="$CHADDR_TLS_HOST" port="$CHADDR_TLS_PORT"/>
    </databases>
</configuration>
XML
touch "$config_dir/db2cli.ini"
printf '[CHADDRT]\nDriver=%s/lib/libdb2o.so\n' "$CHADDR_CLI_ROOT" > "$config_dir/odbc.ini"
export DB2DSDRIVER_CFG_PATH="$config_dir/db2dsdriver.cfg" DB2CLIINIPATH="$config_dir"
export ODBCSYSINI="$config_dir" ODBCINI="$config_dir/odbc.ini"
export DB2_CLI_DRIVER_INSTALL_PATH="$CHADDR_CLI_ROOT" LD_LIBRARY_PATH="$CHADDR_CLI_ROOT/lib:/usr/lib64"
export SWISSADDRESS_TEST_DSN=CHADDRT SWISSADDRESS_TEST_SERVER=CHADDRT
"$CHADDR_CLI_ROOT/bin/db2cli" validate -dsn CHADDRT
if [[ -z "${SWISSADDRESS_TEST_PASSWORD:-}" ]]; then
    IFS= read -rs -p "CHADDRT test account password: " SWISSADDRESS_TEST_PASSWORD
    echo >&2
    export SWISSADDRESS_TEST_PASSWORD
fi
# Use the Rocky loader and libraries even for a probe built in the Nix development shell.
/lib64/ld-linux-x86-64.so.2 --inhibit-cache --library-path "$LD_LIBRARY_PATH" "$probe"
