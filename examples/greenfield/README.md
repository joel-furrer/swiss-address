# Install SwissAddress on NixOS

## Quick start

| Installation | What to configure |
| --- | --- |
| CLI only | Add the public flake input and its package to your host. The CLI queries an existing HTTP API or inspects a ZIP locally. |
| API with an existing Db2 server | Import the public service module, supply an IBM client, DSN and runtime reader credential, then rebuild. |
| Independent non-production VM | Install the locked guest example below, accept IBM's terms, prepare the client and explicitly provision, migrate and import. |

For either of the first two installations, add `inputs.swiss-address.url = "github:joel-furrer/swiss-address/v0.2.1";` to your host flake. Pass `specialArgs = { inherit inputs; };` to `nixpkgs.lib.nixosSystem`. For CLI only, add this host module:

```nix
{ inputs, pkgs, ... }:
{
  environment.systemPackages = [
    inputs.swiss-address.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
}
```

For an API host, use the [existing-Db2 module example](../nixos.nix). Set `services.swiss-address.settings.database` to the expected Db2 server name, `dsn` to the unixODBC entry and `passwordFile` to a protected absolute runtime path. The service defaults to loopback with the demo off. Complete the IBM client and reader setup before starting it. [Driver configuration and service options](../../docs/product.md#nixos-deployment)

On either host, from the host flake directory in Bash, lock the input, retain the lockfile with your configuration and activate the named host:

```bash
read -rp 'Host configuration name: ' host
nix flake lock
sudo nixos-rebuild switch --flake ".#$host"
```

The independent installation below uses one pinned amd64 IBM image, its matching client profile, fixed SQL migration and import roles, and a privileged container. These constraints travel together. The optional example uses the NixOS OCI container options directly. The public application module has no local server or Docker dependency.

## Prepare the independent guest

Use a dedicated x86-64 NixOS test VM. Verify the guest's SSH fingerprint, key-only login, and console or sudo recovery before installing this example. Its foundation module disables password SSH. For VirtualBox, use a host-only management interface and a separate NAT adapter for outbound HTTPS with no port forwards. Confirm DNS and HTTPS for GitHub, cache.nixos.org and icr.io.

Inspect `nproc`, `free -h`, `swapon --show`, `df -h /` and `ip -br address` on the guest. The qualified guest has four vCPUs, 8192 MiB RAM and an 80 GiB virtual disk. The Db2 12.1.5 Community certificate reports four cores and 8 GB. Check the VM allocation and applicable terms. The container also has four CPUs and 6 GiB. Its privileged mode and Docker socket grant guest-level administrative access. Reserve both for this dedicated deployment. [IBM edition limits](https://www.ibm.com/docs/en/db2/12.1.x?topic=editions-functionality-in-db2-product) · [IBM Community container](https://www.ibm.com/docs/en/db2/12.1.x?topic=deployments-db2-community-edition-docker)

In a **root Bash shell on a fresh guest**, save the original configuration outside the flake and copy the reviewed example from the release tag. This procedure assumes a clean host with an existing configuration.nix and no host flake. The archive URL uses the release commit and Nix verifies its unpacked content hash, so the copy step also works when anonymous GitHub API requests are rate-limited. Its lockfile pins the 0.2.1 package source at `f51abd0f90e4f7c230fe2944ffa94b28b077bcd5`, a commit included in that release. Keep this and the following command blocks in order. Keep secrets and Swiss Post archives outside the flake directory.

```bash
set -euo pipefail
cd /etc/nixos
backup=$(mktemp -d /root/nixos-before-postdata.XXXXXXXX)
test -f configuration.nix
for file in flake.nix flake.lock image.nix modules ops; do
    test ! -e "$file"
done
cp -a /etc/nixos "$backup/"
source=$(nix --extra-experimental-features 'nix-command flakes' eval --raw --expr '
    builtins.fetchTarball {
        url = "https://codeload.github.com/joel-furrer/swiss-address/tar.gz/26918539c3fc2cd872cf8e9e2f7ebb5beb9e9fec";
        sha256 = "sha256-JkSSU/2qTegopb6zjM2UhMG7SZzNo1z8NofWsgmIm+s=";
    }')
cp -R --no-preserve=mode "$source/examples/greenfield/"{flake.nix,flake.lock,image.nix,modules,ops} .
```

Keep the guest's hardware, boot, user and network settings in its original configuration. For a non-root administrator, first verify a second key-based SSH session and run `sudo -i` to enter guest root Bash. Confirm `id -u` prints 0. Inspect `ip -br address` and `ip route` to identify the management interface. If the base host already defines SSH or firewall settings, reconcile overlapping values before switching. Match the SSH firewall interface in `modules/foundation.nix` to the trusted adapter before switching. The base listener is loopback. To enable direct access or Nginx, select the corresponding host module now. [Web access modes](web-access.md)

```bash
nixos-rebuild build --flake path:/etc/nixos#postdata
nixos-rebuild switch --flake path:/etc/nixos#postdata
export PATH=/run/current-system/sw/bin:$PATH
jq -r '.nodes["swiss-address"].locked.rev' /etc/nixos/flake.lock
swiss-address --version
```

The system generation installs four `postdata-*` administrative commands with their runtime dependencies. Tmpfiles creates the private directory, database, backup, incoming and work directories with the required ownership. Units check for their runtime prerequisite files. A fresh rebuild can finish before credentials or the client exist. The optional `postdata-bootstrap` output remains available for an engine-and-tools-only installation.

## Initialize the server, client and empty database

Run as **guest root**. Execute the license acceptance command only after reviewing and accepting IBM's terms for this guest. It creates random instance and reader credentials in root-only storage. The next command obtains the digest in [image.nix](image.nix) from IBM if missing and creates the client profile using IBM's own utility. The OCI service reuses that image from guest Docker storage. IBM binaries and passwords stay out of the Nix store.

```bash
postdata-initialize-secrets --accept-ibm-license
postdata-prepare-client
systemctl start docker-postdata postdata-client-registry swiss-address
timeout 10m bash -c 'until [[ $(docker inspect -f "{{.State.Health.Status}}" postdata) == healthy ]] && docker exec postdata id chaddrw >/dev/null; do sleep 5; done'
docker exec postdata su - db2inst1 -c 'db2level; db2licm -l; db2pd -osinfo'
postdata-provision
postdata-role chaddrm swiss-address migrate POSTDATA
postdata-role chaddrm swiss-address migrate POSTDATA
docker exec postdata su - db2inst1 -c 'db2 connect to POSTDATA >/dev/null && db2 -x "select version,sha256,applied_at from chaddr.schema_migration order by version"'
swiss-address health
```

Credential initialization retains a complete pair. Client preparation checks the installed adapter, registry tool and instance profile on replay. Provisioning creates restrictive UTF-8 POSTDATA on an empty instance, records creation privately, then applies database grants and tuning. A replay with that receipt reapplies grants and configuration. Migration replay verifies all six checksums. If creation was interrupted before the receipt, the provisioner refuses to take over a populated catalog. Inspect the catalog, paths and backups before reconciling a partial installation. Keep `/var/lib/postdata-private` with the installation.

## Import or update a dataset

Run in **guest root Bash** for each authorized Swiss Post archive. Use the [private archive transfer procedure](../../docs/guide/datasets.md) to place the intact ZIP in `/srv/postdata/incoming`. Preserve its original filename. Check its checksum against your source and inspect the effective date before running the separate publication command.

```bash
read -rp 'Original ZIP filename in /srv/postdata/incoming: ' name
[[ $name == *.zip && $name != */* ]]
archive=/srv/postdata/incoming/$name
[[ -f $archive && ! -L $archive ]]
chown root:24002 "$archive"
chmod 0440 "$archive"
sha256sum "$archive"
swiss-address inspect-archive "$archive"
df -h /srv/postdata
```

When eligible for publication, in the same shell:

```bash
postdata-role chaddrw swiss-address import POSTDATA --archive "/incoming/$name" --work-parent /work
postdata-role chaddrm swiss-address dataset list POSTDATA
swiss-address edition
```

Import validates, loads, computes statistics, verifies relationships and publishes. The same digest returns the existing published attempt. Keep future editions private until eligible. For a recorded interrupted run, enter its container work path in guest root Bash:

```bash
read -rp 'Recorded /work/import-… directory: ' run_dir
postdata-role chaddrw swiss-address import POSTDATA --recover "$run_dir"
```

To activate a retained eligible edition, including a rollback, run in guest root Bash:

```bash
read -rp 'Retained edition SHA-256: ' retained
active=$(swiss-address edition | jq -er .id)
postdata-role chaddrm swiss-address dataset activate POSTDATA "$retained" --expect-active "$active"
swiss-address edition
```

## Update SwissAddress or Db2

**Application.** Back up the database. In guest root Bash, update just the SwissAddress input and build the candidate. Review the lockfile and test migrations on a restored database. Switch during the approved upgrade window and run the explicit migration and readiness checks above. Keep the working generation and compatible backup. Example files are host configuration, so review and merge upstream example changes separately.

```bash
cd /etc/nixos
nix flake update swiss-address
nixos-rebuild build --flake path:/etc/nixos#postdata
```

**Database server.** The image digest, client adapter, registry version, license, and mounted data format must be compatible. Follow IBM's supported upgrade path for the chosen fix pack. Review the digest in `image.nix`, both client modules/scripts and the identity hook. Restore a verified backup into an isolated qualified instance and test the matched client, migrations and active edition before scheduling cutover. Client preparation deliberately stops on an incompatible existing install. Retain the earlier runtime and a recoverable database backup. A Nix generation rollback changes software only.

## Back up, recover and uninstall

In **guest root Bash**, during an idle maintenance window, stop the API for the offline backup. The subshell restarts it on exit. Record the timestamp printed by Db2, verify the image, and keep an independently secured copy with the configuration, credentials and recovery records.

```bash
(
  set -e
  systemctl stop swiss-address
  trap 'systemctl start swiss-address' EXIT
  docker exec postdata su - db2inst1 -c 'db2 backup database POSTDATA to /backup compress without prompting'
)
read -rp '14-digit backup timestamp: ' stamp
[[ $stamp =~ ^[0-9]{14}$ ]]
docker exec postdata su - db2inst1 -c "db2ckbkp /backup/POSTDATA.0.db2inst1.DBPART000.$stamp.001"
swiss-address edition
```

For a backup kept on a separate system, [transfer and verify the image](../../docs/guide/operations.md#back-up-transfer-and-restore) first. For a restore drill **on the guest as root**, check available space first. Use a new alias and empty, separate container path. The commands below reserve POSTDR. They stop if it or the target path exists. Use the verified timestamp from the preceding block.

```bash
(
  set -euo pipefail
  [[ $stamp =~ ^[0-9]{14}$ ]]
  catalog=$(docker exec postdata su - db2inst1 -c 'db2 list db directory')
  if grep -Eiq 'Database (alias|name)[[:space:]]*=[[:space:]]*POSTDR[[:space:]]*$' <<< "$catalog"; then exit 1; fi
  docker exec postdata mkdir /database/postdr
  docker exec postdata chown db2inst1:db2iadm1 /database/postdr
  docker exec postdata su - db2inst1 -c "db2 restore database POSTDATA from /backup taken at $stamp on /database/postdr dbpath on /database/postdr into POSTDR without prompting"
  docker exec postdata su - db2inst1 -c 'db2 connect to POSTDR && db2 -x "select version,sha256 from chaddr.schema_migration order by version" && db2 -x "select a.archive_sha256,a.expected_rows from chaddr.attempt a join chaddr.publication p on p.edition_id=a.attempt_id"'
)
```

Compare results with the source. Point an isolated reader at the restore for API acceptance before any cutover. [Qualification results](../../docs/acceptance.md#independent-nixos-installation)

**Uninstall.** After verifying an off-guest backup and recording the active digest, stop the API and the local container unit. Remove the example modules or select the original saved host configuration and rebuild. For a CLI-only host, remove its package. For an existing-server deployment, remove the service import and package from the API host. Carry forward any independently required SSH/network settings. Retain `/srv/postdata`, `/var/lib/postdata-private`, the IBM runtime, client profile and backup copies until the operator authorizes their disposal.
