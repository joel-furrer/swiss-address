# Explicit, offline administration only. Never run from activation or reader startup.
umask 077
export LC_ALL=C
die() { echo "$*" >&2; exit 1; }
usage="Usage: swiss-address-install-client verify | install --record-existing-acceptance /absolute/path/to/archive"
case ${1:-} in
    verify) [[ $# == 1 ]] || die "$usage" ;;
    install)
        [[ $# == 3 && $2 == --record-existing-acceptance ]] || die "$usage"
        [[ $3 == /* && $3 != /nix/store/* && -f $3 && ! -L $3 && $(realpath -e "$3") == "$3" &&
            $(stat -c %u:%a "$3") =~ ^0:[46]00$ ]] ||
            die "Use a private regular archive outside the Nix store."
        ;;
    *) die "$usage" ;;
esac
[[ $EUID == 0 ]] || die "Run on the authorized installation guest as root."
state=/var/lib/swiss-address-client
prefix=/opt/ibm/db2/V12.1
home=/var/lib/db2cli
digest=422126f21d76cf3d92717981927644e316101fb4480b4fc67694a79ad50ee526
for path in /var /var/lib "$state" /opt /opt/ibm /opt/ibm/db2 /var/db2; do
    [[ ! -L $path ]] || die "Refusing symlink at $path."
    if [[ -e $path ]]; then
        [[ -d $path && $(stat -c %u "$path") == 0 ]] || die "Unsafe installation parent at $path."
        (( (8#$(stat -c %a "$path") & 022) == 0 )) ||
            die "Unsafe installation parent at $path."
    fi
done
if [[ $1 == install && ! -d $state ]]; then mkdir -m0700 "$state"; fi
[[ -d $state && $(stat -c %a "$state") == 700 ]] || die "Missing or unsafe private installation state."
exec 9<"$state"
flock -n 9 || die "Another client operation is running."
[[ ! -e $state/pending ]] || die "Incomplete client installation. Reconcile private state before retrying."
[[ $(getent passwd db2cli | cut -d: -f6) == "$home" && -d $home && ! -L $home &&
    $(stat -c %U:%G "$home") == db2cli:db2cli ]] || die "Prepare the dedicated db2cli account first."

inventory() (
    cd "$prefix"
    # Include extra files, modes, ownership and symbolic link destinations.
    printf '%s\n' "$digest" "$(id -u db2cli):$(id -g db2cli)"
    find . -printf '%P\t%y\t%m\t%U:%G\t%l\0' | sort -z
    find . -type f -print0 | sort -z | xargs -0 -r sha256sum --zero
)
check_layout() {
    [[ ! -L $prefix && -f $prefix/lib64/libdb2o.so && -f $prefix/lib64/icc/libgsk9ssl_64.so &&
        -f $home/sqllib/db2profile && -f $home/sqllib/cfgcache/conlic.bin &&
        -d $home/sqllib/db2dump && -s /var/db2/global.reg ]] || die "Incomplete full client or client instance."
}
if [[ -f $state/manifest ]]; then
    if [[ $1 == install ]]; then
        [[ $(sha256sum <"$3") == "$digest  -" ]] || die "IBM Client archive SHA-256 mismatch."
    fi
    check_layout
    inventory | cmp -s - "$state/manifest" || die "Installed client differs from its private manifest."
    echo "Verified full IBM Client 12.1.5.0 installation."
    exit 0
fi
[[ $1 == install ]] || die "No verified installation receipt."
getent passwd swiss-address >/dev/null || die "Prepare the reader account first."
[[ ! -e $prefix && ! -L $prefix ]] || die "Refusing to replace an existing installation."
for path in /var/db2 "$home"; do
    if [[ -d $path ]]; then
        entries=$(find "$path" -mindepth 1 -print -quit)
        [[ -z $entries ]] || die "A fresh registry and client home are required."
    fi
done
# Hash the same protected bytes that will be extracted.
scratch=$(mktemp -d "$state/setup.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
cp -- "$3" "$scratch/media.tar.gz"
echo "$digest  $scratch/media.tar.gz" | sha256sum --check --status || die "IBM Client archive SHA-256 mismatch."
tar -tzf "$scratch/media.tar.gz" | awk '/^\// || /(^|\/)\.\.(\/|$)/ {exit 1}' || die "Invalid archive path."
tar --no-same-owner -xzf "$scratch/media.tar.gz" -C "$scratch"
[[ -d $scratch/client && ! -L $scratch/client && -x $scratch/client/db2_install ]] || die "Unexpected archive layout."
mkdir -m0755 "$scratch/root"
tar -xOJf "$ROCKY_IMAGE" "$ROCKY_LAYER" | tar -xzf - -C "$scratch/root"
chmod 0755 "$scratch/root"
(umask 022; mkdir -p /opt/ibm /var/db2)
touch "$state/pending"
sync -f "$state"
rc=0
unshare --mount --propagation private --net "$INSTALL_ROOT" "$scratch" "$2" >"$state/setup.log" 2>&1 || rc=$?
# Instance creation may reset the home permissions even on failure.
setfacl --set=u::rwx,u:swiss-address:--x,g::---,m::--x,o::--- "$home"
(( rc == 0 )) || die "Client installation failed. Inspect the private setup log and pending state."
check_layout
inventory >"$state/manifest.new"
mv -T "$state/manifest.new" "$state/manifest"
sync -f "$state" "$prefix" "$home" /var/db2
rm "$state/pending"
sync -f "$state"
echo "Installed full IBM Client 12.1.5.0. Verify the reader before admitting traffic."
