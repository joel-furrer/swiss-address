# The systemd unit holds the common administration lock for the entire window.
state=${STATE_DIRECTORY:-/var/lib/swiss-address-backup}
receipt=$state/resume-reader
physical() { docker exec -i "$cid" "$with_maintenance_lock" su - db2inst1 -c "bash -s -- $1 $minimum_free" < "$physical_script"; }
[[ ! -e $receipt ]] || { echo 'Reconcile the pending reader resume receipt.' >&2; exit 1; }
physical preflight
if [[ $stop_reader == yes ]]; then
    status=$(systemctl show -p ActiveState --value swiss-address.service)
    case "$status" in
        active)
            pending=$(mktemp "$state/.resume.XXXXXXXX")
            trap 'rm -f -- "$pending"' EXIT
            printf '%s %s\n' "$(cat /proc/sys/kernel/random/boot_id)" "$INVOCATION_ID" > "$pending"
            mv -T -- "$pending" "$receipt"
            sync -f "$state"
            systemctl stop swiss-address.service
            ;;
        inactive) ;;
        *) echo 'Reader is transitioning or failed. Resolve its state before backup.' >&2; exit 1 ;;
    esac
fi
setname=$(physical backup)
[[ $setname =~ ^set\.[a-zA-Z0-9]{8}$ ]]
"$resume_command"
docker exec "$cid" "$with_maintenance_lock" su - db2inst1 -c "umask 077; touch /backup/$setname/VERIFIED && sync -f /backup/$setname"
echo "Verified local backup in /backup/$setname. Transfer and rehearse restore separately."
