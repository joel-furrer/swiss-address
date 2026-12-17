#!/usr/bin/env bash
# Read-only qualification on an explicitly selected, isolated NixOS API guest.
set -eu
if [[ $# != 2 || ! $1 =~ ^[a-f0-9]{32}$ || $(cat /etc/machine-id) != "$1" ||
      ! $2 =~ ^[1-9][0-9]{0,4}$ ]] || (( 10#$2 > 65535 )); then
    echo "Supply the verified disposable API machine ID and its loopback listener port." >&2
    exit 2
fi
unit=swiss-address.service
pid=$(systemctl show -p MainPID --value "$unit")
[[ $pid =~ ^[1-9][0-9]*$ ]]
[[ $(stat -c %u "/proc/$pid") == "$(id -u swiss-address)" ]]
grep -Eq '^NoNewPrivs:[[:space:]]+1$' "/proc/$pid/status"
grep -Eq '^CapEff:[[:space:]]+0+$' "/proc/$pid/status"
grep -Eq 'Max core file size[[:space:]]+0[[:space:]]+0' "/proc/$pid/limits"
for path in /run/swiss-address /var/lib/swiss-address; do
    [[ $(stat -c '%U:%a' "$path") == swiss-address:700 ]]
done
for route in live ready; do
    curl --noproxy '*' --fail --silent --show-error --max-time 130 \
        "http://127.0.0.1:$2/api/v1/$route" >/dev/null
done
[[ $(systemctl show -p MainPID --value "$unit") == "$pid" ]]
echo "Reader identity, effective restrictions, liveness and database readiness verified."
