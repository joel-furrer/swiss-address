export DOCKER_HOST=unix:///run/docker.sock
unset DOCKER_CONTEXT
case ${1:-} in
  chaddrm|chaddrw|chaddrr) account=$1; shift ;;
  *) exit 2 ;;
esac
if [[ ${1:-} == swiss-address ]]; then
    shift
    # Keep the Nix adapter dependencies local to the Rust process. IBM CLP
    # children run under the image's own ELF interpreter and system libraries.
    set -- "$POSTDATA_LOADER" --library-path "$POSTDATA_LIBRARIES" /usr/local/bin/swiss-address "$@"
fi
# Managed administration keeps its nonblocking lock inside the container,
# even when the host-side docker exec client exits.
if [[ -n ${POSTDATA_CONTAINER_ID:-} && $account != chaddrr ]]; then
    set -- "$POSTDATA_WITH_MAINTENANCE_LOCK" "$@"
fi
job_env=()
if [[ $account == chaddrw && -n ${SWISS_ADDRESS_IMPORT_MARKER:-} ]]; then
    job_env=(-e "SWISS_ADDRESS_IMPORT_MARKER=$SWISS_ADDRESS_IMPORT_MARKER")
fi
exec docker exec -i "${job_env[@]}" --user "$account" -w "/home/$account" \
    -e "HOME=/home/$account" -e DB2INSTANCE=db2inst1 -e DB2CODEPAGE=1208 \
    -e ODBCSYSINI=/etc -e ODBCINI=/etc/odbc.ini \
    -e SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA \
    -e SWISS_ADDRESS_STATS_HELPER=/usr/local/sbin/postdata-writer-statistics \
    -e LD_LIBRARY_PATH=/opt/ibm/db2/V12.1/lib64 \
    -e PATH=/opt/ibm/db2/V12.1/bin:/usr/local/bin:/usr/bin:/bin \
    "${POSTDATA_CONTAINER_ID:-postdata}" "$@"
