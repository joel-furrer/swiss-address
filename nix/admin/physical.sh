# Runs inside the admitted instance under db2inst1's login profile.
set -euo pipefail
umask 077
export LC_ALL=C
unset DB2DBDFT DB2OPTIONS
die() { echo "$*" >&2; exit 1; }
for tool in db2 db2ckbkp sha256sum stat df cmp mktemp find sync; do
    command -v "$tool" >/dev/null || die "Required maintenance tool is missing: $tool."
done
[[ $(id -un) == db2inst1 && $DB2INSTANCE == db2inst1 && $(hostname -s) == postdb2 ]]
[[ -d /backup && ! -L /backup && $(stat -c '%U:%a' /backup) == db2inst1:700 ]]
connect() {
    db2 connect to "$1" >/dev/null
    local target
    target=$(db2 -x "VALUES RTRIM(CURRENT SERVER) || ':' || RTRIM(SESSION_USER)")
    [[ ${target//[[:space:]]/} == "$1:DB2INST1" ]] || die "Database or authorization identity mismatch."
}
snapshot() {
    db2 -x 'select version,sha256 from chaddr.schema_migration order by version with RR'
    if [[ -n $verified_generation ]]; then
        printf 'generation %s\n' "$verified_generation"
    fi
    db2 -x "select count(*), coalesce(max(a.archive_sha256),'EMPTY') from chaddr.attempt a join chaddr.publication p on p.edition_id=a.attempt_id"
    db2 -x "select attempt_id,archive_sha256,state,coalesce(char(retired_at),'') from sysibm.sysdummy1 left join chaddr.attempt on state='PUBLISHED' order by attempt_id"
    if [[ $verified_schema -ge 9 ]]; then
        db2 -x 'select attempt_id,contract,archive_sha256,member_sha256,manifest_sha256,receipt_sha256,fields_sha256,family_counts from chaddr.verification order by attempt_id'
    fi
    for table in 00 01 02 03 04 05 06 07 08; do
        db2 -x "select '$table',count_big(*) from chaddr.v$table"
    done
}
idle() {
    local count
    count=$(db2 -x "select (select count(*) from chaddr.bulk_lease) + (select count(*) from chaddr.attempt where state='STAGING') from sysibm.sysdummy1")
    [[ $count =~ ^[[:space:]]*0[[:space:]]*$ ]] || die "An import or unfinished staging attempt requires reconciliation."
}
case "$1" in
    preflight|backup)
        [[ $2 =~ ^[1-9][0-9]*$ ]]
        available=$(df -Pm /backup | awk 'NR==2 {print $4}')
        [[ $available =~ ^[0-9]+$ && $available -ge $2 ]] || die "Insufficient space on backup volume."
        connect POSTDATA
        verify_ledger
        idle
        if [[ $1 == preflight ]]; then db2 connect reset >/dev/null; exit 0; fi
        others=$(db2 -x 'select count(*) from table(mon_get_connection(null,-2)) as c where application_handle <> mon_get_application_handle()')
        [[ $others =~ ^[[:space:]]*0[[:space:]]*$ ]] || die "Other sessions are connected. Quiesce clients without forcing connections."
        dir=$(mktemp -d /backup/set.XXXXXXXX)
        snapshot > "$dir/source.snapshot"
        db2 connect reset >/dev/null
        # Db2 itself excludes concurrent access while taking an offline image.
        db2 "backup database POSTDATA to $dir compress without prompting" > "$dir/backup.log" 2>&1 ||
            die "Db2 backup failed. Preserve $dir and reconcile the utility status and private log before retrying."
        connect POSTDATA
        verify_ledger
        snapshot > "$dir/after.snapshot"
        cmp -s "$dir/after.snapshot" "$dir/source.snapshot" || die "Database changed during the maintenance window."
        db2 connect reset >/dev/null
        shopt -s nullglob
        images=("$dir"/POSTDATA.0.db2inst1.DBPART000.*.001)
        [[ ${#images[@]} == 1 && -s ${images[0]} ]] || die "Expected one complete database image."
        image=${images[0]##*/}
        [[ $image =~ ^POSTDATA\.0\.db2inst1\.DBPART000\.[0-9]{14}\.001$ ]]
        db2ckbkp "$dir/$image" > "$dir/verify.log"
        (cd "$dir"; sha256sum "$image" source.snapshot > SHA256SUMS)
        chmod 0400 "$dir/$image" "$dir/SHA256SUMS" "$dir/source.snapshot"
        sync -f "$dir"
        printf '%s\n' "${dir##*/}"
        ;;
    check-restore|restore)
        setname=$2
        stamp=$3
        [[ $setname =~ ^set\.[a-zA-Z0-9]{8}$ && $stamp =~ ^[0-9]{14}$ ]]
        dir=/backup/$setname
        image=POSTDATA.0.db2inst1.DBPART000.$stamp.001
        [[ ! -L $dir && $(stat -c '%U:%a' "$dir") == db2inst1:700 && -f $dir/VERIFIED && ! -L $dir/VERIFIED ]]
        cd "$dir"
        for file in "$image" source.snapshot SHA256SUMS; do
            [[ -f $file && ! -L $file && $(stat -c '%U:%a' "$file") == db2inst1:400 ]]
        done
        # Compare just the two known names. Never interpret paths from a supplied manifest.
        sha256sum "$image" source.snapshot | cmp -s - SHA256SUMS || die "Backup checksum mismatch."
        db2ckbkp "$image" >/dev/null
        catalog=$(db2 list db directory 2>&1) || {
            [[ $catalog == *SQL1057W* || $catalog == *SQL1031N* ]] || die "Cannot inspect restore instance catalog."
        }
        if grep -Eiq 'Database (name|alias)[[:space:]]*=' <<< "$catalog"; then die "Restore drill requires an isolated empty instance."; fi
        [[ -d /database/data && ! -L /database/data ]] || die "Missing admitted instance data directory."
        entry=$(find /database/data -mindepth 1 -print -quit)
        [[ -z $entry ]] || die "The isolated restore host already contains database storage."
        if [[ $1 == check-restore ]]; then exit 0; fi
        # The host wrapper reserves the new path exclusively immediately before restore.
        [[ -d /database/postdr && ! -L /database/postdr && $(stat -c '%U:%a' /database/postdr) == db2inst1:710 ]]
        entry=$(find /database/postdr -mindepth 1 -print -quit)
        [[ -z $entry ]] || die "Restore directory contains existing data."
        db2 "restore database POSTDATA from $dir taken at $stamp on /database/postdr dbpath on /database/postdr into POSTDR without prompting"
        connect POSTDR
        verify_ledger
        audit=$(mktemp)
        trap 'rm -f -- "$audit"' EXIT
        snapshot > "$audit"
        cmp -s "$audit" source.snapshot || die "Restored ledger, edition or counts differ."
        db2 connect reset >/dev/null
        ;;
    *) die "Unknown physical maintenance operation." ;;
esac
