# Internal helper inside a new mount and network namespace.
set -euo pipefail
[[ $EUID == 0 && $2 == --record-existing-acceptance ]]
r=$1/root
umask 022
logs() {
    for log in "$r"/tmp/{client.log,db2icrt.log.*}; do
        if [[ -f $log ]]; then cat "$log"; fi
    done
}
trap logs EXIT
ip link set lo up
printf '127.0.0.1 localhost %s\n' "$(uname -n)" >"$r/etc/hosts"
for path in /nix/store /dev /sys /proc /media /opt/ibm /var/db2 /var/lib/db2cli; do
    mkdir -p "$r$path"
    src=$path
    if [[ $path == /media ]]; then src=$1/client; fi
    mount --bind "$src" "$r$path"
done
mount -o remount,bind,ro "$r/nix/store"
for name in "$CLIENT_TOOLS/bin/"*; do
    bin=$r/usr/bin/${name##*/}
    if [[ ! -e $bin && ! -L $bin ]]; then ln -s "$name" "$bin"; fi
done
getent passwd db2cli | sed 's|:[^:]*$|:/bin/bash|' >>"$r/etc/passwd"
getent group db2cli >>"$r/etc/group"
echo 'db2cli:!:20000:0:99999:7:::' >>"$r/etc/shadow"
inside() {
    env -i PATH=/usr/bin:/usr/sbin:/bin:/sbin LANG=C LC_ALL=C HOME=/root LOGNAME=root USER=root \
        "$(command -v chroot)" "$r" /bin/bash -c 'cd /media; exec "$@"' bash "$@"
}
inside rpmkeys --import /etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9
inside rpmkeys --checksig "$ROCKY_AIO" "$ROCKY_XCRYPT" "$ROCKY_NUMA"
inside rpm -i "$ROCKY_AIO" "$ROCKY_XCRYPT" "$ROCKY_NUMA"
inside ./db2prereqcheck -c -v 12.1.5.0
inside ./db2_install -n -p CLIENT -b /opt/ibm/db2/V12.1 -y -l /tmp/client.log
inside /opt/ibm/db2/V12.1/instance/db2icrt -s client -nosharedgroup db2cli
