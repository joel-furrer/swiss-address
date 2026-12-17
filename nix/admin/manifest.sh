verify_ledger() {
    local result version digest extra i=0
    result=$(db2 -x 'select trim(char(version)),sha256 from chaddr.schema_migration order by version with RR')
    while read -r version digest extra; do
        [[ $i -lt ${#expected[@]} && $version == "$((i+1))" && $digest == "${expected[i]}" && -z $extra ]] ||
            die "Database migration manifest differs from the reviewed SQL."
        i=$((i+1))
    done <<< "$result"
    [[ $i == 6 || $i == 7 ]] || die "This operation requires a complete supported migration manifest."
}
