# Install the same VM's private client runtime from its verified IBM image.
export DOCKER_HOST=unix:///run/docker.sock
unset DOCKER_CONTEXT
ibm=/opt/ibm/db2/V12.1
instance=/var/lib/db2cli/sqllib
test "$(id -u)" = 0
private=/var/lib/postdata-private
exec 9<"$private"
flock -x 9
grep -Fxq 'LICENSE=accept' "$private/db2.env"
test -s "$private/reader"
if [[ -e "$ibm" || -e "$instance/db2systm" ]]; then
    # Older qualified installations have no receipt. Compare the critical
    # adapter and registry tool to the same immutable vendor image.
    test -s "$instance/db2systm"
    for sub in bin lib64 msg conv security64; do
        test "$(readlink -e "$instance/$sub")" = "$ibm/$sub"
    done
    files=("$ibm/lib64/libdb2o.so" "$ibm/bin/db2greg_exe")
    expected=$(docker run --rm --pull=never --network none --entrypoint sha256sum "$POSTDATA_IMAGE" "${files[@]}")
    actual=$(sha256sum "${files[@]}")
    [[ "$actual" == "$expected" ]] || { echo 'Installed client differs from the selected image.' >&2; exit 1; }
    echo 'Existing IBM client and profile retained.'
    exit 0
fi
install -d -m0755 "$(dirname "$ibm")"
staging=$(mktemp -d "$private/client.XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT
destination=$(mktemp -d "$(dirname "$ibm")/.client.XXXXXXXX")
trap 'rm -rf -- "$staging" "$destination"' EXIT
# Expose only the IBM client files needed on this guest. Keep the instance
# creation utility in the vendor userland and omit vendor set-id permissions.
docker run --rm --pull=never --network none --hostname postclient --volume "$staging:/out" \
    --entrypoint /bin/bash "$POSTDATA_IMAGE" -ec '
    ibm=/opt/ibm/db2/V12.1
    useradd -m -d /var/lib/db2cli -s /bin/bash db2cli
    "$ibm/instance/db2icrt" -s client -nosharedgroup db2cli
    install -d /out/runtime/bin /out/profile
    cp -a "$ibm"/{lib64,msg,conv,security64} /out/runtime/
    cp -L "$ibm/bin/db2greg_exe" /out/runtime/bin/
    for f in db2systm profile.env db2nodes.cfg; do
        if test -f "/var/lib/db2cli/sqllib/$f"; then cp -L "/var/lib/db2cli/sqllib/$f" /out/profile/; fi
    done
    test -s /out/profile/db2systm
    chown -hR root:root /out/runtime
    find /out/runtime -type f -exec chmod a-s,u+rw,go+r,go-w {} +
    find /out/runtime -type d -exec chmod 0755 {} +
  '
test -s "$staging/runtime/lib64/libdb2o.so"
install -d -m0755 "$instance" /var/db2
# Complete a cross-filesystem copy before making the runtime visible.
mv "$staging/runtime" "$destination/runtime"
chmod 0755 "$destination/runtime"
mv -T "$destination/runtime" "$ibm"
for sub in bin lib64 msg conv security64; do ln -sfn "$ibm/$sub" "$instance/$sub"; done
install -m0644 "$staging/profile/"* "$instance/"
