verify_ledger() {
    local result version digest extra i=0
    result=$(db2 -x 'select trim(char(version)),sha256 from chaddr.schema_migration order by version with RR')
    while read -r version digest extra; do
        [[ $i -lt ${#expected[@]} && $version == "$((i+1))" && $digest == "${expected[i]}" && -z $extra ]] ||
            die "Database migration manifest differs from the reviewed SQL."
        i=$((i+1))
    done <<< "$result"
    [[ $i == 6 || $i == 7 || $i == 8 || $i == 9 || $i == 10 ]] || die "This operation requires a complete supported migration manifest."
    verified_generation=
    verified_schema=$i
    if [[ $i -ge 8 ]]; then
        # A valid ledger alone does not establish the seal or current selection.
        result=$(db2 -x "select trim(char(generation)) from chaddr.publication_status where (select count(*) from chaddr.reader_manifest)=$i with RR") ||
            die "Cannot verify the directory generation and migration seal."
        [[ $result =~ ^[[:blank:]]*([0-9]+)[[:blank:]]*$ ]] || die "Invalid directory generation or migration seal."
        verified_generation=${BASH_REMATCH[1]}
    else
        # Refuse a truncated newer database before accepting a legacy prefix.
        result=$(db2 -x "SELECT COUNT(*) FROM SYSCAT.TABLES WHERE TABSCHEMA='CHADDR' AND
            (TABNAME IN ('EXPECTED_MIGRATION','PUBLICATION_STATUS') OR (TABNAME='READER_MANIFEST' AND $i=6))")
        [[ $result =~ ^[[:space:]]*0[[:space:]]*$ ]] || die "Migration ledger conflicts with newer schema objects."
        if [[ $i == 7 ]]; then
            result=$(db2 -x 'select count(*) from chaddr.reader_manifest with RR')
            [[ $result =~ ^[[:space:]]*7[[:space:]]*$ ]] || die "Invalid legacy reader manifest."
        fi
    fi
}
