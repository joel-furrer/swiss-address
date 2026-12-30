# Run Db2 and SwissAddress on a dedicated NixOS guest

<span id="install-swissaddress-on-nixos"></span>

## Quick start

Use this **unreleased, non-production** example to run a local IBM Community server, client and API together. For an existing server, [install a reader](../../docs/guide/first-address.md). For an existing API, [install just the CLI](../../docs/guide/install.md#install-the-cli). Operators using v0.2.1 must follow the [historical manual](#historical-v021-source).

!!! warning "Use a fresh VM"
    The privileged container and Docker socket grant guest administrator access. The example sets SSH, network, storage, swap, Nix policy, credential paths and web access. Obtain authority to use both IBM components and an authorized Swiss Post ZIP. Keep the data and secrets off shared storage.

1. [Prepare and activate the guest](#prepare-the-independent-guest).
2. [Initialize the instance and create POSTDATA](#initialize-the-server-client-and-empty-database).
3. [Import the first edition](#import-or-update-a-dataset) and [validate an address](../../docs/guide/first-address.md#validate-the-first-address).
4. [Back up the database](#back-up-recover-and-uninstall) before the next change.

The template combines `nixosModules.db2`, `nixosModules.default`, `nixosModules.postdata-client` and `packages.x86_64-linux.postdata-tools`. The opt-in client profile keeps the external POSTDATA DSN, registry and instance cache layout. Its compatibility import remains at `modules/ibm-client.nix`. Never combine it with a managed driver. The public application module alone needs no Docker or local server.

## Prepare the independent guest

Use a dedicated x86-64 NixOS test VM. Verify the guest's SSH fingerprint, key-only login, and console or sudo recovery before installing this example. Its foundation module disables password SSH. For VirtualBox, use a host-only management interface and a separate NAT adapter for outbound HTTPS with no port forwards. Confirm DNS and HTTPS for GitHub, cache.nixos.org and icr.io.

Use the guest console or verify a second key-based session and run `sudo -i` for guest root Bash. Confirm `id -u` prints 0. The example disables root SSH login. Verify a non-root administrator can log in with a key and use sudo.

Start from an installed NixOS base with its own disk, boot configuration, verified SSH key and administrator account. For a blank disk, first follow the [upstream NixOS installation manual](https://nixos.org/manual/nixos/stable/#ch-installation). For an independent qualification, inspect guest mounts using `findmnt`. Remove host shared folders from the guest before installation. A hypervisor can inherit a global mapping even when its per-VM list is empty.

### Check storage isolation on VirtualBox

For a dedicated VirtualBox guest that needs no Guest Additions, save the following as `/etc/nixos/guest-isolation.nix` in guest root Bash. Add `./guest-isolation.nix` to the existing `imports` list in `/etc/nixos/configuration.nix` alongside the hardware module. A separate module preserves existing kernel parameters. Keep console access throughout.

```nix
{ lib, ... }:
{
  virtualisation.virtualbox.guest.enable = lib.mkForce false;
  boot.blacklistedKernelModules = [ "vboxsf" ];
  boot.kernelParams = [ "module_blacklist=vboxsf" ];
}
```

On the fresh non-flake base, run `nixos-rebuild boot` and `systemctl reboot` from the guest root console. On an existing flake-managed host use its named configuration for the build. Reboot **before copying SwissAddress or licensed material**. The new generation disables the automount service and excludes the shared-folder driver at boot.

From guest root Bash, run `findmnt -t vboxsf,9p,virtiofs` and `grep -w vboxsf /proc/filesystems /proc/modules`. Both should return no matches on this isolated VM. Also inspect `findmnt /`, confirm the root filesystem belongs to the VM disk and verify a new key-authenticated SSH connection. If host storage is still present, stop here and reconcile the guest configuration.

### Check resources and IBM limits

Inspect `nproc`, `free -h`, `swapon --show`, `df -h /` and `ip -br address` on the guest. The qualified guest has four vCPUs, 8192 MiB RAM and an 80 GiB virtual disk. The Db2 12.1.5 Community certificate reports four cores and 8 GB. Check the VM allocation and applicable terms. The container also has four CPUs and 6 GiB. Its privileged mode and Docker socket grant guest-level administrative access. Reserve both for this dedicated deployment. [IBM edition limits](https://www.ibm.com/docs/en/db2/12.1.x?topic=editions-functionality-in-db2-product) · [IBM Community container](https://www.ibm.com/docs/en/db2/12.1.x?topic=deployments-db2-community-edition-docker)

### Install the reviewed template

In guest root Bash, enable Nix commands and flakes for this session. Fetch the development revision, then copy only the host flake and site policy. Stop if the guest already has a flake or a modules directory.

```bash
set -euo pipefail
export NIX_CONFIG="${NIX_CONFIG-}
extra-experimental-features = nix-command flakes"
revision=6e970a59883b04601518c8cf62d76d4e3b80a7e0
source=$(nix eval --impure --raw --expr "(builtins.getFlake \"github:joel-furrer/swiss-address/$revision\").outPath")
test -f "$source/flake.nix"
cd /etc/nixos
test -f configuration.nix
for path in flake.nix flake.lock modules; do
    if [[ -e "$path" || -L "$path" ]]; then
        printf 'Existing %s requires reconciliation before installation.\n' "$path" >&2
        exit 1
    fi
done
backup=$(mktemp -d /root/nixos-before-postdata.XXXXXXXX)
cp -a /etc/nixos "$backup/"
install -m0644 "$source/examples/greenfield/flake.nix" .
mkdir modules
cp "$source/examples/greenfield/modules/"{foundation,web-private,web-proxy}.nix modules/
```

In `/etc/nixos/flake.nix` replace the relative `path:../..` assignment with this line.

```nix
inputs.swiss-address.url = "github:joel-furrer/swiss-address/6e970a59883b04601518c8cf62d76d4e3b80a7e0";
```

After reviewing and accepting the image terms, add `services.swiss-address-db2.acceptLicense = true;` to `/etc/nixos/configuration.nix` on this dedicated `postdata` host. The module requires an explicit decision. [Server administration and adoption](../../docs/guide/db2-server.md)

### Review and activate

Keep the guest's hardware, boot, user and network settings in its original configuration. Inspect `ip -br address` and `ip route` to identify the management interface. If the base host already defines SSH or firewall settings, reconcile overlapping values before switching. Match the SSH firewall interface in `modules/foundation.nix` to the trusted adapter before switching. The base listener is loopback. To enable direct access or Nginx, select the corresponding host module now. [Web access modes](web-access.md)

In the same shell, lock the input and review the build before switching.

```bash
nix flake lock path:/etc/nixos
nixos-rebuild build --flake path:/etc/nixos#postdata
```

After approval, switch the guest. Expect the revision check to return `true` and the CLI to report `swiss-address 0.3.0`.

```bash
nixos-rebuild switch --flake path:/etc/nixos#postdata
export PATH=/run/current-system/sw/bin:$PATH
jq -e --arg rev "$revision" '.nodes["swiss-address"].locked.rev == $rev' /etc/nixos/flake.lock
swiss-address --version
```

The system generation installs the operator commands and creates protected controller state. A fresh generation waits for explicit instance initialization. The bootstrap output remains available for engine and client preparation. On that output, explicitly preload the documented image digest with Docker before running postdata-prepare-client.

## Initialize the server, client and empty database

Run in guest root Bash after reviewing IBM's terms. Preload reaches the registry explicitly. Client preparation and ordinary server boots use the local image. Check `findmnt` against storage.mountPoints before preparing directories. On an **existing installation**, follow the checked adoption procedure in the server guide before starting the new unit.

```bash
postdata-initialize-secrets --accept-ibm-license
postdata-instance preload
postdata-instance prepare-storage
postdata-prepare-client
postdata-instance initialize
systemctl start postdata-client-registry
docker exec postdata su - db2inst1 -c 'db2level; db2licm -l; db2pd -osinfo'
```

Verify the Db2 level, license and resources. Repeating credential initialization keeps a complete pair. Client preparation rechecks the adapter, registry tool and instance profile.

!!! warning "Restoring or rehearsing an upgrade?"
    Stop here before creating any database. Keep the API stopped. Continue with [restore into an empty instance](../../docs/guide/database-administration.md#offline-backup-and-isolated-restore) or [software upgrade rehearsal](#rehearse-a-software-upgrade-on-a-separate-guest).

### Create POSTDATA once

For a new database only, provision once and run the migration twice. The second migration checks the ledger.

```bash
systemctl start swiss-address-provision
systemctl start swiss-address-migrate
systemctl start swiss-address-migrate
docker exec postdata su - db2inst1 -c 'db2 connect to POSTDATA >/dev/null && db2 -x "select version,sha256,applied_at from chaddr.schema_migration order by version"'
systemctl start swiss-address
swiss-address health
```

Expect restrictive UTF-8 POSTDATA, grants and tuning, migrations 001–010 and successful health before publication. Compare every checksum with `db/migrations` in the pinned source. Released v0.2.1 stops at 006.

**If creation fails**, inspect the catalog, paths, private receipts and backups. The provisioner refuses replay with a pending or completed receipt and refuses to adopt a populated catalog even without a receipt. Retain `/var/lib/postdata-private`. The current units serialize local maintenance. Do not mix them with older `postdata-provision` or manual `postdata-role chaddrm swiss-address migrate POSTDATA` commands. [Administration and recovery](../../docs/guide/database-administration.md)

## Import or update a dataset

For a fixed path or digest-pinned timer, compose the [public importer selection](../../docs/guide/examples.md#administrative-selections) with this guest. The following manual workflow retains arbitrary publisher filenames. Exclude scheduled and concurrent maintenance before starting. Run in **guest root Bash** for each authorized Swiss Post archive. Use the [private archive transfer procedure](../../docs/guide/datasets.md) to place the intact ZIP in `/srv/postdata/incoming`. Preserve its original filename. Check its checksum against your source and inspect the effective date before running the separate publication command.

```bash
set -euo pipefail
read -rp 'Approved SHA-256: ' digest
[[ $digest =~ ^[0-9a-f]{64}$ ]]
read -rp 'Original ZIP filename in /srv/postdata/incoming: ' name
[[ $name == *.zip && $name != */* ]]
archive=/srv/postdata/incoming/$name
[[ -f $archive && ! -L $archive ]]
chown root:24002 "$archive"
chmod 0440 "$archive"
[[ $(sha256sum < "$archive" | cut -d' ' -f1) == "$digest" ]]
swiss-address inspect-archive "$archive"
df -h /srv/postdata
```

### Publish the approved edition

Compare the date and record counts to the approved delivery. If eligible, run the following in the same shell. A successful first publication changes the active edition.

```bash
postdata-role chaddrw swiss-address import POSTDATA --archive "/incoming/$name" --expected-sha256 "$digest" --work-parent /work
postdata-role chaddrm swiss-address dataset list POSTDATA
swiss-address edition
```

Check the active digest and delivery date, then [validate a known address](../../docs/guide/first-address.md#validate-the-first-address). On schema 010 the writer loads staging tables with native IMPORT and runs statistics. The separate verifier must reconcile the original ZIP and stored fields before first publication. Replay of a retained digest returns the existing attempt. Keep future editions private until eligible.

### Recover an unfinished import

Before recovery, fence writers and schedules on all hosts, ask the DBA to confirm utility and verifier quiescence, then [reconcile the exact database, receipt, stage digest, lease and outcome](../../docs/guide/database-administration.md#import-and-publish) on a fresh connection. For a confirmed publication perform no retry. Only for a confirmed unfinished attempt with a matching lease, enter the recorded container path in guest root Bash.

```bash
read -rp 'Recorded /work/import-… directory: ' run_dir
postdata-role chaddrw swiss-address import POSTDATA --recover "$run_dir"
```

### Activate or roll back an edition

Use the [010 correction](../../docs/guide/database-administration.md#check-the-010-cutover) on a disposable copy for rehearsal. Do not roll back verified editions on 009. Released 006 checks only the digest and can miss a change away and back.

On 010, fence maintenance, list all pages if `more` is true, and take the active digest and generation from the same selection. Stop and reinspect if either changes. Discard old plans after restore even if both match. In guest root Bash, use the retained edition's digest as the target.

```bash
read -rp 'Retained edition SHA-256: ' retained
postdata-role chaddrm swiss-address dataset list POSTDATA
read -rp 'Reviewed active SHA-256: ' active
read -rp 'Reviewed generation: ' generation
postdata-role chaddrm swiss-address dataset activate POSTDATA "$retained" --expect-active "$active" --expect-generation "$generation"
swiss-address edition
```

Confirm the selected digest and new generation before reopening access.

## Update SwissAddress or Db2

### Prepare the application upgrade

Start with a verified backup, the active edition digest and the current host configuration and lockfile. Choose an approved [public release](https://github.com/joel-furrer/swiss-address/releases) and record its full 40-character commit SHA. The shipped host flake relies on its lockfile. An update of an unqualified GitHub input can select newer main-branch code.

1. On the rehearsal guest in root Bash, enter the selected release commit. Change the existing `inputs.swiss-address.url` line in `/etc/nixos/flake.nix` to the assignment printed by the command. Keep the administrative shell open. The release archive and the template’s original source pin are described in the [independent installation procedure](#prepare-the-independent-guest).

    ```bash
    set -euo pipefail
    cd /etc/nixos
    read -rp 'Approved software release commit (40 lowercase hex digits): ' revision
    [[ $revision =~ ^[0-9a-f]{40}$ ]]
    printf 'inputs.swiss-address.url = "github:joel-furrer/swiss-address/%s";\n' "$revision"
    ```

2. After saving the file, update only the named input. Check the new revision and build the named system. Review the lockfile changes and preserve the tested pair of files.

    ```bash
    nix flake update swiss-address
    jq -e --arg rev "$revision" '.nodes["swiss-address"].locked.rev == $rev' flake.lock
    nixos-rebuild build --flake path:/etc/nixos#postdata
    ```

3. Rehearse on an isolated guest with a restored **POSTDATA** database as described below. On the real host, install the same reviewed configuration and lockfile during the maintenance window. Use the switch, container restart, binary verification and migration commands below with writers stopped. The OCI definition bind-mounts the application executable. Recreating the container selects the newly installed executable while preserving its database volumes. Verify readiness and compare the active digest. Review upstream example changes separately before merging them into site configuration.

### Rehearse a software upgrade on a separate guest

Use a disposable, access-controlled guest with its own disk, IBM terms acceptance and credentials. Ensure adequate disk space for the backup and the restored database. On this guest follow the [standalone setup](#initialize-the-server-client-and-empty-database) through client and container initialization. Stop **before** provisioning, migrating or importing. The instance must be fresh. Use the image and separately recorded SHA-256 from the [off-guest backup](../../docs/guide/operations.md#back-up-transfer-and-restore). In **workstation Bash**, unlock or decrypt the image into an access-controlled directory. Transfer it to the rehearsal guest using the operator's verified SSH key. The source instance can continue serving from its own disk.

```bash
set -euo pipefail
read -rp 'Directory containing the image for this timestamp: ' vault
read -rp 'Verified rehearsal guest SSH login: ' guest
read -rp 'Backup timestamp: ' stamp
[[ $stamp =~ ^[0-9]{14}$ ]]
image=POSTDATA.0.db2inst1.DBPART000.$stamp.001
read -rp 'Trusted SHA-256 from the independent backup record: ' digest
[[ $digest =~ ^[0-9a-f]{64}$ ]]
(cd -- "$vault" && printf '%s  %s\n' "$digest" "$image" | sha256sum --check --strict -)
received=$(ssh -o StrictHostKeyChecking=yes "$guest" 'umask 077; mktemp -d "$HOME/restore-incoming.XXXXXXXX"')
scp -o StrictHostKeyChecking=yes -- "$vault/$image" "$guest:$received/"
printf 'Rehearsal guest input directory: %s\n' "$received"
```

In rehearsal **guest root Bash**, verify the guest identity, confirm that POSTDATA is absent from the instance catalogue and use an unused data path. A fresh instance can report SQL1031N (no database directory) or SQL1057W (empty directory). The guard below accepts these cases and rejects a populated catalogue. Use the timestamp and guest input directory printed above. The fixed administrative wrapper runs against POSTDATA on this rehearsal guest.

```bash
set -euo pipefail
hostname
test ! -e /var/lib/postdata-private/created
test ! -e /var/lib/swiss-address-provision/created
test ! -e /var/lib/swiss-address-provision/pending
catalog=$(docker exec postdata su - db2inst1 -c 'db2 list db directory' 2>&1) || {
    [[ $catalog == *SQL1057W* || $catalog == *SQL1031N* ]] || { printf '%s\n' "$catalog" >&2; exit 1; }
}
if grep -Eiq 'Database (name|alias)[[:space:]]*=' <<< "$catalog"; then
    printf 'Rehearsal requires an empty disposable instance.\n' >&2
    exit 1
fi
```

In the **same shell** after the guards succeed, run the following on the rehearsal guest. The instance owner needs write access to the new restore parent. The local migration identity needs search permission to reach its Db2 catalogue. Give its dedicated group traversal only. Keep IBM-created files and directories at their original permissions. The workflow leaves the original instance and its backup available.

```bash
set -euo pipefail
read -rp 'Verified backup timestamp: ' stamp
[[ $stamp =~ ^[0-9]{14}$ ]]
read -rp 'Absolute guest input directory from the transfer: ' received
[[ $received == /* && -d $received ]]
image=POSTDATA.0.db2inst1.DBPART000.$stamp.001
read -rp 'Non-root SSH login used for the transfer: ' operator
test "$(id -u -- "$operator")" -ne 0
read -rp 'Trusted SHA-256 from the independent backup record: ' digest
[[ $digest =~ ^[0-9a-f]{64}$ ]]
drill=$(mktemp -d /srv/postdata/backup/upgrade.XXXXXXXX)
sudo -u "$operator" -- cat -- "$received/$image" > "$drill/$image"
chmod 0400 "$drill/$image"
(cd "$drill" && printf '%s  %s\n' "$digest" "$image" | sha256sum --check --strict -)
inside=/backup/${drill##*/}
docker exec postdata chown db2inst1:db2iadm1 "$inside" "$inside/$image"
docker exec postdata su - db2inst1 -c "db2ckbkp '$inside/$image'"
docker exec postdata test ! -e /database/upgrade-drill
docker exec postdata install -d -o db2inst1 -g chaddrm -m 0710 /database/upgrade-drill
docker exec --user chaddrm postdata test -x /database/upgrade-drill
docker exec postdata su - db2inst1 -c "db2 restore database POSTDATA from '$inside' taken at $stamp on /database/upgrade-drill dbpath on /database/upgrade-drill into POSTDATA without prompting"
```

With the verified backup restored, run these commands in rehearsal guest root Bash. Use the same sequence on the serving guest only after the rehearsal passes and its maintenance window begins.

```bash
set -euo pipefail
nixos-rebuild switch --flake path:/etc/nixos#postdata
export PATH=/run/current-system/sw/bin:$PATH
systemctl restart docker-postdata
timeout 10m bash -c 'until [[ $(docker inspect -f "{{.State.Health.Status}}" postdata) == healthy ]] && docker exec postdata id chaddrw >/dev/null; do sleep 5; done'
native_hash=$(sha256sum "$(command -v swiss-address)" | cut -d' ' -f1)
container_hash=$(docker exec postdata sha256sum /usr/local/bin/swiss-address | cut -d' ' -f1)
test "$native_hash" = "$container_hash"
systemctl start swiss-address-migrate
systemctl start swiss-address-migrate
systemctl start swiss-address
swiss-address health
swiss-address edition
```

Compare the digest and migration ledger with the recorded source, then run a known search and validation. Keep the rehearsal result and backup before deciding whether to upgrade the serving host.

### Upgrade the database server

The image digest, client adapter, registry version, license, and mounted data format must be compatible. Follow IBM's supported upgrade path for the chosen fix pack. Review the digest in the pinned server profile, both client modules/scripts and the identity hook. Restore a verified backup into an isolated qualified instance and test the matched client, migrations and active edition before scheduling cutover. Client preparation deliberately stops on an incompatible existing install. Retain the earlier runtime and a recoverable database backup. A Nix generation rollback changes software only.

If the site added TLS, [recheck the actual transport](../../docs/guide/db2-client.md#verify-tls-on-the-server) after container recreation. Keep remote clients fenced until the encrypted listener and negative checks pass. The stock guest uses a loopback connection.

## Back up, recover and uninstall

The candidate provides [offline backup and isolated restore units](../../docs/guide/database-administration.md#offline-backup-and-isolated-restore). Use a dedicated empty restore guest. The following manual procedures preserve the previous qualification workflow for existing operators. Keep them separate from automated maintenance, quiesce every other client and confirm target isolation before a restore.

### Take a manual offline backup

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

### Restore a second database on the same guest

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

Compare results with the source. [Test an isolated reader](../../docs/guide/operations.md#verify-a-restored-database-through-an-isolated-reader) against the restore before any cutover. [Qualification results](../../docs/acceptance.md#independent-nixos-installation)

### Uninstall the standalone example

Use the **guest console in root Bash**. Verify an off-guest backup, record the edition digest and locate the original non-flake configuration saved during [initial installation](#prepare-the-independent-guest). Review its boot, users, SSH and network settings. When the host's access settings changed, merge the required current settings into a working copy of the original first. These commands assume `/etc/nixos` is the ordinary writable directory used by this guide.

1. Select the saved directory that contains both the configuration and its hardware imports. Build the original configuration with the current locked Nixpkgs before touching the active files. For a site-managed Nixpkgs revision, substitute that approved path.

    ```bash
    set -euo pipefail
    cd /root
    read -rp 'Absolute directory containing the saved original configuration.nix: ' original
    [[ $original == /* && -f $original/configuration.nix && ! -e $original/flake.nix ]]
    pkgs=$(nix eval --impure --raw --expr '(builtins.getFlake "path:/etc/nixos").inputs.nixpkgs.outPath')
    nixos-rebuild build --no-flake --no-reexec -I "nixpkgs=$pkgs" -I "nixos-config=$original/configuration.nix"
    ```

2. From the same console, once the build succeeds and writers are idle, retain the deployed configuration and restore the non-flake directory. Switch explicitly to that configuration.

    ```bash
    saved=$(mktemp -d /root/retired-swiss-address.XXXXXXXX)
    systemctl stop swiss-address docker-postdata
    mv -- /etc/nixos "$saved/deployment"
    if ! cp -a -- "$original" /etc/nixos; then
        printf 'Restore the saved deployment directory from %s using this console.\n' "$saved" >&2
        exit 1
    fi
    nixos-rebuild switch --no-flake --no-reexec -I "nixpkgs=$pkgs" -I nixos-config=/etc/nixos/configuration.nix
    ss -H -ltn '( sport = :8786 or sport = :50000 )'
    ```

3. The dedicated application and Db2 ports should have no listeners. If the proxy was dedicated to this installation, also check ports 80 and 443. Open a second SSH session with the saved configuration’s verified host identity before closing the console. If activation fails, keep the console, inspect the journal and use the retained deployment directory or previous boot generation to recover.

Retain `/srv/postdata`, `/var/lib/postdata-private`, the IBM client and profile, the saved host configuration, and backup copies until the operator authorizes disposal. On a host using an existing database, remove the reader module and package from that host’s configuration and rebuild. For an imperative workstation install, use the [CLI removal procedure](../../docs/guide/install.md#remove-a-user-profile-installation).

## Historical v0.2.1 source

For the published v0.2.1 workflow, obtain its verified source and follow the guide inside that release. This command prints the immutable directory.

```bash
nix --extra-experimental-features 'nix-command flakes' eval --raw --expr '
    builtins.fetchTarball {
        url = "https://codeload.github.com/joel-furrer/swiss-address/tar.gz/26918539c3fc2cd872cf8e9e2f7ebb5beb9e9fec";
        sha256 = "sha256-JkSSU/2qTegopb6zjM2UhMG7SZzNo1z8NofWsgmIm+s=";
    }'
```
