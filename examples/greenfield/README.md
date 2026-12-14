# A complete NixOS installation with local Db2

Use this optional example on a dedicated x86-64 NixOS test VM. It installs the CLI through the public flake, serves the demonstration through a restricted native systemd service, and runs a separate Db2 server on the same guest. IBM's privileged Community Edition container is intended for non-production use. A host with a separately managed Db2 server can use the [reader example](../nixos.nix).

## Establish access and pin the release

Use a verified SSH host fingerprint, dedicated public key and tested console or sudo recovery credential. Test key-only login before switching to this configuration, which disables SSH password authentication. For VirtualBox, keep the host-only management adapter and add a separate NAT adapter for outbound HTTPS with no port forwards. Check the guest can resolve and reach GitHub, cache.nixos.org and icr.io. Edit the host-only interface name in `modules/foundation.nix` if it differs from enp0s3.

Check CPU, memory, swap and disk with `nproc`, `free -h`, `swapon --show` and `df -h /`. The qualified VM has four vCPUs, 8192 MiB RAM and an 80 GiB virtual disk. The Db2 12.1.5 Community certificate reports four cores and 8 GB. Limit the VM itself and review IBM's applicable terms before starting Db2. The configuration also limits the container to four CPUs and 6 GiB. [IBM edition limits](https://www.ibm.com/docs/en/db2/12.1.x?topic=editions-functionality-in-db2-product) · [IBM Community container](https://www.ibm.com/docs/en/db2/12.1.x?topic=deployments-db2-community-edition-docker)

As guest root, back up the original `/etc/nixos` and preserve its boot, filesystem, network and `system.stateVersion` settings. Copy this example's `flake.nix`, `flake.lock` and `modules/` into that directory beside the guest's original `configuration.nix` and `hardware-configuration.nix`. Install the four scripts from `ops/` into root-owned `/var/lib/postdata-ops/` with mode 0755. The bootstrap generation enables the container engine and installs the public native CLI.

```bash
cd /etc/nixos
nix --extra-experimental-features 'nix-command flakes' flake lock path:/etc/nixos
nixos-rebuild switch --flake path:/etc/nixos#postdata-bootstrap
jq -r '.nodes["swiss-address"].locked.rev' flake.lock
swiss-address --version
```

The supplied lockfile pins the qualified public revision. Save it with the host configuration. On subsequent machines use the reviewed lockfile to reproduce both the NixOS and SwissAddress revisions.

## Create the server and client

Fetch the official pinned image on the guest. Review its terms and accept them only with authority to do so. The generated credentials and IBM runtime stay in private guest storage. The instance creator requires a client name of eight characters or fewer. The native reader uses the genuine `db2cli` instance profile and IBM's 64-bit unixODBC adapter `libdb2o.so`.

```bash
set -euo pipefail
cd /etc/nixos
image=icr.io/db2_community/db2@sha256:e48ca934c29ab72d9e8b602929e6a52b64841cb7f8ef9426ee8cf5e1bc3e5fb3
docker pull "$image"
/var/lib/postdata-ops/initialize-secrets --accept-ibm-license
/var/lib/postdata-ops/prepare-client
install -d -m 0700 /srv/postdata
install -d -m 0750 -o root -g 24002 /srv/postdata/incoming
nixos-rebuild switch --flake path:/etc/nixos#postdata
docker inspect --format '{{.State.Health.Status}}' postdata
docker exec postdata su - db2inst1 -c 'db2level; db2licm -l; db2pd -osinfo'
```

Wait for `healthy` and verify `docker exec postdata id chaddrw` succeeds. The server and its instance catalog persist under `/srv/postdata/database`. Backups, input archives and private import receipts use separate directories below `/srv/postdata`. Docker access grants administration of this privileged guest workload. Restrict it to the operator.

## Migrate and import

Create the restrictive UTF-8 database on the fresh instance, grant its project identities and verify all immutable migrations. Provisioning checks the empty catalog and the initial absence of the application schema. The built-in schema is named CHADDR **inside** POSTDATA. The application verifies CURRENT SERVER and the authorization identity. Two consecutive migration runs verify the stored checksums and retain the application timestamps.

```bash
cd /var/lib/postdata-ops
./provision
./role chaddrm swiss-address migrate POSTDATA
./role chaddrm swiss-address migrate POSTDATA
docker exec postdata su - db2inst1 -c 'db2 connect to POSTDATA >/dev/null && db2 -x "select version,sha256,applied_at from chaddr.schema_migration order by version"'
curl -fsS http://127.0.0.1:8786/api/v1/ready
```

Transfer the operator's unchanged Swiss Post ZIP privately to `/srv/postdata/incoming`. Verify its source SHA-256, set ownership to `root:24002` and permissions to 0440. Inspect the header effective date. Import only an edition eligible for publication. A verified future archive can be staged privately until its effective date. Supply the real filename below.

```bash
swiss-address inspect-archive /srv/postdata/incoming/DELIVERY.zip
/var/lib/postdata-ops/role chaddrw swiss-address import POSTDATA \
  --archive /incoming/DELIVERY.zip --work-parent /work
/var/lib/postdata-ops/role chaddrm swiss-address dataset list POSTDATA
swiss-address health
swiss-address edition
```

The writer stages nine streams, checks native Db2 IMPORT diagnostics and counts, requests the restricted table-owner statistics command, validates relationships and publishes. Repeating the command returns the existing published attempt. For an interrupted run with a recorded receipt, use `/var/lib/postdata-ops/role chaddrw swiss-address import POSTDATA --recover /work/import-RUN` before retrying. Preserve the active edition and private diagnostics. Monitor free space with `df -B1 /` during imports and recovery drills.

## Use and recover the installation

Forward workstation loopback to the guest. Substitute the verified host and key for another deployment.

```bash
ssh -F /dev/null -i ~/.ssh/id_ed25519_swiss_postdata -o IdentitiesOnly=yes \
  -o StrictHostKeyChecking=yes -o UpdateHostKeys=no -o ForwardAgent=no \
  -o ExitOnForwardFailure=yes -N -L 127.0.0.1:18786:127.0.0.1:8786 nixos@192.168.56.109
```

Open <http://127.0.0.1:18786/> and check `/api/v1/live`, `/api/v1/ready` and `/api/v1/edition`. Compare the active digest after a service restart and a guest reboot. For a physical backup, stop the API during an idle window and use the instance owner's `db2 backup database POSTDATA to /backup compress without prompting`. Restart the API, verify the image with `db2ckbkp` and restore it into a new database on separate paths. Check its six hashes, edition, row counts and API behavior. A backup on this same disk covers a local restore drill. Keep a separately secured copy for disk-loss recovery. [Edition management and guarded activation](../../docs/product.md#edition-management)
