export DOCKER_HOST=unix:///run/docker.sock
unset DOCKER_CONTEXT
# Fixed profile controller. All command inputs are generated from public options.
umask 077
die() { echo "$*" >&2; exit 1; }
[[ $(id -u) == 0 ]] || die "Instance administration requires root."
db=${dirs[0]}
modes=(755 700 700 750 700)
owners=(0:0 0:0 0:0 0:24002 24002:24002)
trusted_parent() {
    local p=$1
    while [[ $p != / ]]; do
        if [[ -e $p ]]; then
            [[ -d $p && ! -L $p && $(stat -c %u "$p") == 0 ]] || die "Unsafe storage parent: $p"
            (( (8#$(stat -c %a "$p") & 022) == 0 )) || die "Storage parent must be root-controlled: $p"
        fi
        p=$(dirname "$p")
    done
}
check_mount() {
    local p=$1 ancestor=$1 expected='' m
    [[ $(realpath -m -- "$p") == "$p" ]] || die "Storage path contains a symlink: $p"
    for m in "${mounts[@]}"; do
        if [[ $m == / || $p == "$m" || $p == "$m/"* ]] && (( ${#m} > ${#expected} )); then expected=$m; fi
    done
    while [[ ! -e $ancestor ]]; do ancestor=$(dirname "$ancestor"); done
    [[ -n $expected && $(findmnt -n -T "$ancestor" -o TARGET) == "$expected" ]] ||
        die "Expected storage mount for $p is absent or different. Check storage.mountPoints."
}
storage() {
    local i p mode owner prior map entry
    # /work and /incoming use the fixed writer UID/GID outside the container.
    for map in passwd group; do
        if entry=$(timeout 5 getent "$map" 24002); then
            [[ ${entry%%:*} == chaddrw ]] || die "Host ID 24002 conflicts with the profile writer."
        else
            [[ $? == 2 ]] || die "Unable to verify host writer identity mapping."
        fi
    done
    for i in "${!dirs[@]}"; do
        p=${dirs[i]}
        check_mount "$p"
        trusted_parent "$(dirname "$p")"
        if [[ $1 == prepare && ! -e $p ]]; then
            mkdir -p -- "$(dirname "$p")"
            mkdir -m 0700 -- "$p"
            chown "${owners[i]}" "$p"
            chmod "${modes[i]}" "$p"
        fi
        [[ -d $p ]] || die "Missing storage directory $p. Check mounts and run postdata-instance prepare-storage."
        for prior in "${dirs[@]:0:i}"; do
            [[ ! $p -ef $prior ]] || die "Storage directories alias the same filesystem object."
        done
        read -r mode owner < <(stat -c '%a %u:%g' "$p")
        # IBM's identity hook assigns /backup to the instance on first start.
        [[ $mode == "${modes[i]}" && ( $i == 2 || $owner == "${owners[i]}" ) ]] ||
            die "Unexpected storage permissions on $p. Reconcile non-recursively."
    done
}
identity() {
    local p
    printf '%s\n' community-12.1.5 "$image" postdb2 db2inst1 POSTDATA
    for p in "$@"; do
        printf '%s ' "$p"
        stat -f -c %i -- "$p"
        findmnt -n -T "$p" -o FSROOT
        stat -c '%i %u:%g' -- "$p"
    done
}
layout() {
    local p
    for p in "$db/config/db2inst1/sqllib/db2systm" "$db/config/db2inst1/sqllib/db2nodes.cfg"; do
        [[ -f $p && -s $p && $(realpath -e "$p") == "$p" ]] || die "Unrecognized or incomplete persistent db2inst1 profile."
    done
    [[ -d $db/data && $(realpath -e "$db/data") == "$db/data" ]] || die "Missing instance data tree."
    identity "${dirs[@]}" "$db/config/db2inst1/sqllib" "$db/data"
}
empty_instance() {
    local p entry
    [[ $(stat -c %u:%g "${dirs[2]}") == 0:0 ]] || die "Fresh backup storage must belong to root."
    for p in "$db" "${dirs[1]}"; do
        entry=$(find "$p" -mindepth 1 -print -quit)
        [[ -z $entry ]] || die "Initialization requires empty database and HADR storage. Use verified adoption for existing data."
    done
}
credentials() {
    local p e=$1 r=$2
    for p in "$env_source" "$reader_source" "$e" "$r"; do
        [[ -f $p && -s $p && $(stat -Lc %u -- "$p") == 0 ]] || die "Missing or incorrectly owned Db2 credential."
        (( (8#$(stat -Lc %a -- "$p") & 077) == 0 )) || die "Missing or insufficiently protected Db2 credential."
        (( $(stat -Lc %s -- "$p") <= 16384 )) || die "Oversized Db2 credential."
        cmp -s "$p" <(tr -d '\000' < "$p") || die "Invalid Db2 credential encoding."
    done
    # Reject unknown flags, duplicates and DBNAME injections. Never source input.
    local line key
    local -A seen=()
    while IFS= read -r line || [[ -n $line ]]; do
        key=${line%%=*}
        case "$line" in
            LICENSE=accept|DB2INSTANCE=db2inst1|DBNAME=|TO_CREATE_SAMPLEDB=false|REPODB=false|PERSISTENT_HOME=true|BLU=false|UPDATEAVAIL=NO) ;;
            DB2INST1_PASSWORD=?*) [[ $line != *$'\r'* ]] || die "Invalid instance password line." ;;
            *) die "Invalid bootstrap environment. Use the documented Community profile." ;;
        esac
        [[ ! -v 'seen[$key]' ]] || die "Duplicate bootstrap setting."
        seen[$key]=1
    done < "$e"
    for key in LICENSE DB2INSTANCE DBNAME DB2INST1_PASSWORD TO_CREATE_SAMPLEDB REPODB PERSISTENT_HOME BLU UPDATEAVAIL; do
        [[ -v 'seen[$key]' ]] || die "Incomplete Community bootstrap environment."
    done
    local -a lines
    mapfile -t lines < "$r"
    [[ ${#lines[@]} == 1 && -n ${lines[0]} && ${lines[0]} != *$'\r'* && ${#lines[0]} -le 4096 ]] || die "Invalid reader credential."
}
probe() {
    local remaining=$((deadline - SECONDS))
    (( remaining > 0 )) || die "Docker preflight deadline exceeded. Check docker.service."
    timeout --kill-after=2 "$remaining" docker "$@"
}
verify_image() {
    [[ $(probe image inspect --format '{{.Os}}/{{.Architecture}}' "$image") == linux/amd64 ]] ||
        die "Preload the exact licensed linux/amd64 image by digest before startup."
}
engine() {
    verify_image
    local ids id paths source p
    ids=$(probe container ls -aq --no-trunc)
    for id in $ids; do
        [[ $(probe inspect --format '{{.Name}}' "$id") != /postdata ]] || die "Container name postdata already exists. Reconcile ownership."
        paths=$(probe inspect --format '{{range .Mounts}}{{println .Source}}{{end}}' "$id")
        while IFS= read -r source; do
            [[ -n $source ]] || continue
            for p in "${dirs[0]}" "${dirs[1]}"; do
                [[ $source != / && $source != "$p" && $source != "$p/"* && $p != "$source/"* && ! $source -ef $p ]] ||
                    die "Another Docker container references the instance storage."
            done
        done <<< "$paths"
    done
}
case "${1:-}" in
    preload)
        docker pull --platform linux/amd64 "$image"
        SECONDS=0
        verify_image
        docker image inspect --format '{{.Id}}' "$image"
        ;;
    prepare-storage) storage prepare ;;
    initialize|adopt)
        op=$1
        exec 8<"$state"
        flock -n 8 || die "Another instance operation is in progress."
        storage check
        exec 9<"$db"
        flock -n 9 || die "Db2 storage is in use."
        [[ ! -e $state/ready && ! -e $state/pending && ! -e $run/permit ]] || die "Instance already recorded or initialization incomplete. Inspect state before recovery."
        credentials "$env_source" "$reader_source"
        engine
        if [[ $op == initialize ]]; then empty_instance; else layout >/dev/null; fi
        identity "${dirs[@]}" > "$state/pending.new"
        mv -T "$state/pending.new" "$state/pending"
        sync -f "$state"
        printf '%s\n' "$op" > "$run/permit"
        trap 'rm -f -- "$run/permit"' EXIT
        flock -u 9
        systemctl start docker-postdata.service
        systemctl is-active --quiet docker-postdata.service && [[ -s $state/ready ]] || die "Instance startup was incomplete."
        ;;
    start)
        [[ ! -e $run/container-id && ! -e $run/invocation ]] || die "Residual container ownership record. Reconcile the engine before starting."
        storage check
        engine
        credentials "$CREDENTIALS_DIRECTORY/environment" "$CREDENTIALS_DIRECTORY/reader"
        if [[ -f $state/ready ]]; then
            layout > "$run/current"
            cmp -s "$state/ready" "$run/current" || die "Storage identity or profile differs from the verified receipt."
        else
            [[ -s $state/pending && -f $run/permit ]] || die "Run postdata-instance initialize or reconcile incomplete initialization."
            if flock -n "$state" true; then die "Initialization owner is absent. Reconcile pending state."; fi
            op=$(cat "$run/permit")
            rm -- "$run/permit"
            identity "${dirs[@]}" > "$run/current"
            cmp -s "$state/pending" "$run/current" || die "Storage changed since authorization."
            case "$op" in initialize) empty_instance ;; adopt) layout >/dev/null ;; *) die "Invalid initialization request." ;; esac
        fi
        printf '%s\n' "$INVOCATION_ID" > "$run/invocation"
        install -m 0600 "$CREDENTIALS_DIRECTORY/environment" "$run/bootstrap.env"
        install -m 0400 "$CREDENTIALS_DIRECTORY/reader" "$run/reader"
        ;;
    healthy)
        until [[ -s $run/container-id && -f $run/invocation && $(cat "$run/invocation") == "$INVOCATION_ID" ]]; do
            if [[ -z ${MAINPID:-} ]] || ! kill -0 "$MAINPID" 2>/dev/null; then
                die "Instance launcher exited before container creation. Check its prerequisite diagnostics."
            fi
            (( SECONDS < deadline )) || die "Container creation timed out."
            sleep 1
        done
        id=$(cat "$run/container-id")
        while (( SECONDS < deadline )); do
            health=$(probe inspect --format '{{.State.Health.Status}}' "$id") || die "Container exited before readiness or engine inspection timed out."
            case "$health" in
                healthy)
                    if probe exec "$id" test -f /run/postdata-identities-ready; then
                        # Docker has consumed its environment and bound the reader inode.
                        # Its administrators can still inspect the container environment.
                        rm -f -- "$run/bootstrap.env"
                        layout > "$state/verified.new"
                        if [[ -e $state/ready ]]; then
                            cmp -s "$state/ready" "$state/verified.new" || die "Storage changed during startup."
                        fi
                        mv -T "$state/verified.new" "$state/ready"
                        sync -f "$state"
                        rm -f -- "$state/pending"
                        exit 0
                    fi ;;
                unhealthy) die "Db2 instance health check failed. Inspect the private engine and storage." ;;
            esac
            sleep 1
        done
        die "Timed out waiting for instance health and identity setup."
        ;;
    stop|cleanup)
        if [[ -f $run/invocation && $(cat "$run/invocation") == "$INVOCATION_ID" ]]; then
            if [[ $1 == cleanup ]]; then rm -f -- "$run/bootstrap.env" "$run/reader"; fi
            if [[ -s $run/container-id ]]; then
                id=$(cat "$run/container-id")
                [[ $id =~ ^[0-9a-f]{64}$ ]] || die "Invalid owned container ID."
                if [[ $1 == stop ]]; then docker stop --time 110 "$id" >/dev/null; exit; fi
                # Failure of ExecStartPost can skip ExecStop. Stop only our exact ID.
                ids=$(docker container ls -q --no-trunc)
                if grep -Fxq "$id" <<< "$ids"; then docker stop --time 110 "$id" >/dev/null; fi
            fi
            if [[ $1 == cleanup ]]; then rm -f -- "$run"/{container-id,invocation,bootstrap.env,reader,current}; fi
        fi
        ;;
    *) die "Usage: postdata-instance {preload|prepare-storage|initialize|adopt}" ;;
esac
