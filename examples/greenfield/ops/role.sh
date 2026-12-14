case ${1:-} in
  chaddrm|chaddrw|chaddrr) account=$1; shift ;;
  *) exit 2 ;;
esac
if [[ ${1:-} == swiss-address ]]; then
    shift
    # Keep the Nix adapter dependencies local to the Rust process. IBM CLP
    # children run under the image's own ELF interpreter and system libraries.
    loader=$(patchelf --print-interpreter "$(command -v swiss-address)")
    libraries=$(systemctl show swiss-address -p Environment --value | tr ' ' '\n' | sed -n 's/^LD_LIBRARY_PATH=//p')
    test -x "$loader"
    test -n "$libraries"
    set -- "$loader" --library-path "$libraries" /usr/local/bin/swiss-address "$@"
fi
exec docker exec -i --user "$account" -w "/home/$account" \
    -e "HOME=/home/$account" -e DB2INSTANCE=db2inst1 -e DB2CODEPAGE=1208 \
    -e ODBCSYSINI=/etc -e ODBCINI=/etc/odbc.ini \
    -e SWISS_ADDRESS_ADMIN_DATABASE=POSTDATA \
    -e SWISS_ADDRESS_STATS_HELPER=/usr/local/sbin/postdata-writer-statistics \
    -e LD_LIBRARY_PATH=/opt/ibm/db2/V12.1/lib64 \
    -e PATH=/opt/ibm/db2/V12.1/bin:/usr/local/bin:/usr/bin:/bin \
    postdata "$@"
