# Resolve the instance unit's exact container, including on a database-only host.
systemctl is-active --quiet docker-postdata.service || { echo 'A healthy, admitted docker-postdata instance is required.' >&2; exit 1; }
test -s /var/lib/swiss-address-db2/ready
cid=$(cat /run/swiss-address-db2/container-id)
[[ $cid =~ ^[0-9a-f]{64}$ ]]
identity=$(docker inspect --format '{{.Id}} {{.Name}} {{.Config.Hostname}} {{.Config.Image}} {{.State.Health.Status}}' "$cid")
[[ $identity == "$cid /postdata postdb2 $profile_image healthy" ]] || { echo 'Unexpected container identity, image or health.' >&2; exit 1; }
docker exec "$cid" test -f /run/postdata-identities-ready
docker exec "$cid" "$with_maintenance_lock" true || {
    echo "Container maintenance admission failed. Check for a surviving administrative process and reconcile its outcome." >&2
    exit 1
}
export POSTDATA_CONTAINER_ID="$cid"
