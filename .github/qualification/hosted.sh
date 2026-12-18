#!/usr/bin/env bash
# Only on a fresh GitHub-hosted runner. Never install over a developer's Nix.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} = true && ${RUNNER_ENVIRONMENT:-} = github-hosted ]]
[[ ${RUNNER_OS:-} = Linux && ${RUNNER_ARCH:-} = X64 && ! -e /nix ]]
[[ -d /run/systemd/system && $(uname -m) = x86_64 ]]
here=$(cd "$(dirname "$0")" && pwd -P)
work=$(mktemp -d "${RUNNER_TEMP:?}/public.XXXXXXXX")
export LC_ALL=C
sample() {
    local free available
    free=$(df -PB1 / | awk 'NR==2 {print $4}')
    available=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
    printf '%s %s\n' "$free" "$available" >> "$work/samples"
}
sample
(while sleep 5; do sample; done) &
watcher=$!
finish() {
    local result=$?
    kill "$watcher" 2>/dev/null || :
    wait "$watcher" 2>/dev/null || :
    sample
    awk 'NR==1 { disk=d=$1; mem=m=$2 }
        { if ($1<d) d=$1; if ($2<m) m=$2 }
        END { printf "Samples %d, minimum free disk %.2f GiB, peak disk delta %.2f GiB, minimum available memory %.2f GiB, peak memory delta %.2f GiB\n",
            NR, d/2^30, (disk-d)/2^30, m/2^20, (mem-m)/2^20 }' "$work/samples"
    echo "Elapsed ${SECONDS}s, task $TASK, exit $result"
}
trap finish EXIT

echo "Runner image ${ImageOS:-unknown} ${ImageVersion:-unknown}, control $GITHUB_SHA"
uname -srmo
nproc
free -h
df -h /
for limit in cpu.max memory.max memory.swap.max; do
    if [[ -r /sys/fs/cgroup/$limit ]]; then
        echo "$limit $(cat "/sys/fs/cgroup/$limit")"
    fi
done
if command -v qemu-system-x86_64 >/dev/null; then
    qemu-system-x86_64 --version
else
    echo 'No system QEMU in PATH. VM tests use pinned nixpkgs.'
fi
if python3 -I - <<'PY'
import fcntl
import os
import sys

try:
    with open("/dev/kvm", "r+b", buffering=0) as kvm:
        if fcntl.ioctl(kvm, 0xAE00, 0) != 12:  # KVM_GET_API_VERSION
            sys.exit("Unexpected KVM API")
        os.close(fcntl.ioctl(kvm, 0xAE01, 0))  # KVM_CREATE_VM, no guest
except OSError as error:
    sys.exit(f"KVM unavailable to this user, errno {error.errno}")
PY
then
    echo 'KVM_CREATE_VM succeeded for the runner user.'
elif [[ $TASK = *-kvm ]]; then
    echo 'KVM required for this profile. No software fallback.' >&2
    exit 1
fi

# The release installer publishes the platform digest. No token or channel.
echo 'Installing the official x86_64-linux Nix 2.35.6 release'
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --max-time 180 --retry 2 -o "$work/nix.tar.xz" \
    https://releases.nixos.org/nix/nix-2.35.6/nix-2.35.6-x86_64-linux.tar.xz
echo "b12ab64a291e41846b9da37b7f56eafa7683deaa267bafb2ed43440ab2f45f13  $work/nix.tar.xz" | sha256sum -c -
tar -xJf "$work/nix.tar.xz" -C "$work"
cat > "$work/nix.conf" <<'CONFIG'
experimental-features = nix-command flakes
sandbox = true
sandbox-fallback = false
max-jobs = 1
cores = 2
builders =
require-sigs = true
substituters = https://cache.nixos.org/
CONFIG
"$work/nix-2.35.6-x86_64-linux/install" --daemon --yes --no-channel-add \
    --no-modify-profile --nix-extra-conf-file "$work/nix.conf" > "$work/install.log" 2>&1 ||
    { echo 'Multi-user installation failed on this ephemeral image.' >&2; exit 1; }
export PATH="/nix/var/nix/profiles/default/bin:$PATH"
export NIX_REMOTE=daemon NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
[[ $(nix --version) = 'nix (Nix) 2.35.6' ]]
[[ $(stat -c %d /) = "$(stat -c %d /nix)" ]] # resource samples cover the store
bash "$here/check.sh" "$work"
