state=${STATE_DIRECTORY:-/var/lib/swiss-address-backup}
receipt=$state/resume-reader
if [[ -f $receipt ]]; then
    read -r boot invocation < "$receipt"
    if [[ ${1:-} == --boot ]]; then
        [[ $boot != "$(cat /proc/sys/kernel/random/boot_id)" ]] || exit 0
    elif [[ $invocation != "$INVOCATION_ID" ]]; then
        exit 0
    fi
    systemctl start swiss-address.service
    systemctl is-active --quiet swiss-address.service
    rm -- "$receipt"
    sync -f "$state"
fi
