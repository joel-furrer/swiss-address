# Install 0.3.0-rc.1 with an existing Rocky VM

Use this [prerelease](https://github.com/joel-furrer/swiss-address/releases/tag/v0.3.0-rc.1) for an approved rehearsal. The program reports `swiss-address 0.3.0`. Identify RC1 by commit `769b0193bc36a5f51fe8a4023eadea10e8d12c89` and schema **010**. HTTP stays at v1. Read the [acceptance record](../reviews/rc1-results.md) before entrusting it with data. The older 0.2.1 examples use 006.

**For a Rocky-local reader**, run the API and administration tools inside Rocky beside the existing Db2 installation. This uses local OS authentication and the server's own IBM client libraries. Only SSH crosses the VM boundary. The laptop needs a browser and SSH. A NixOS CLI is optional. Choose the [remote reader](#run-the-api-on-nixos-instead) if the DBA already provides Db2 TLS and you have a separately entitled client on NixOS.

## Check the environment first

Ask the administrator for permission, an isolated database and a maintenance window. Leave other instances, databases, aliases, services and grants alone. The worked example assumes x86-64 Rocky 9, Db2 LUW 12.1 in `/opt/ibm/db2/V12.1`, instance `db2inst1`, local database **CHADDRT** and schema **CHADDR**. Stop on a mismatch. The fixed helpers are specific to this layout. Never point them at unrelated school data. No Docker, new Db2 server, license acceptance, or VM recreation is required.

On Rocky check `systemctl show swiss-address -p ActiveState -p User -p FragmentPath` for an existing deployment. Check `uname -m`, `cat /etc/rocky-release`, `df -h`, `rpm -q unixODBC sudo acl`, `test -r /opt/ibm/db2/V12.1/lib64/libdb2o.so` and `test -x /opt/ibm/db2/V12.1/bin/db2`. Have the administrator install missing public dependencies with `sudo dnf install unixODBC sudo acl`. Check space for data, logs, private spools, retained editions and a backup. Use the instance owner's Bash login shell for catalog checks.

```bash
. "$HOME/sqllib/db2profile"
db2level
db2 list db directory
```

**Existing target only.** Confirm CHADDRT is local and dedicated to this project before connecting. No database with that name means skip these queries and use the fresh path below.

```bash
db2 connect to CHADDRT
db2 -x 'VALUES CURRENT SERVER'
db2 -x "SELECT OWNER FROM SYSCAT.SCHEMATA WHERE SCHEMANAME='CHADDR'"
db2 -x "SELECT TABNAME FROM SYSCAT.TABLES WHERE TABSCHEMA='CHADDR' ORDER BY TABNAME"
```

If SCHEMA_MIGRATION exists, record `db2 -x 'SELECT VERSION,SHA256 FROM CHADDR.SCHEMA_MIGRATION ORDER BY VERSION'`. Finish with `db2 connect reset` and `db2 terminate`. Compare the ordered rows to `sha256sum db/migrations/*.sql` in the verified bundle below. Require an exact consecutive prefix starting at 1, owner CHADDRM and known project objects. Stop on drift, unknown objects, missing history for existing tables, or a newer version. An empty dedicated restrictive UTF-8 database needs no recreation. Historical 006 and 007 require a copy rehearsal through the intervening migrations. The direct 008 through 010 lab run passed. Do not stop at 009.

## Verify and install the Rocky bundle

Run on Rocky in a new private directory. Alternatively download on NixOS and transfer the same archive over authenticated SSH. Verify on Rocky before extraction. Run each Bash block in order, stopping at the first error. Read the upgrade instructions before changing an existing installation. Before the `sudo` commands require an unused release path, trusted root-owned parents without symlinks and an administrator-verified download. This digest identifies the RC1 archive. Check the release publisher separately.

```bash
set -euo pipefail
umask 077
mkdir -m 700 "$HOME/swiss-rc1"
cd "$HOME/swiss-rc1"
archive=swiss-address-0.3.0-rc.1-rocky9-x86_64.tar.gz
curl -fL -o "$archive" "https://github.com/joel-furrer/swiss-address/releases/download/v0.3.0-rc.1/$archive"
echo "ff4a47102094724a74c5ea696ee7c1c9a6a3f892adc630d4a3e87992f989e233  $archive" | sha256sum -c -
base=/opt/swiss-address
release=$base/releases/v0.3.0-rc.1
sudo test ! -e "$release"
sudo test ! -L "$release"
sudo install -d -m 0755 -o root -g root "$release"
sudo tar -xzf "$archive" --strip-components=1 --no-same-owner --same-permissions -C "$release"
cd "$release"
sha256sum -c SHA256SUMS
bin/swiss-address --version
bin/swiss-address config check
sha256sum db/migrations/*.sql
```

Expect `OK` for every checksum, `swiss-address 0.3.0` and `Configuration valid`. Retain the ten SQL file hashes. Keep the executable, helpers and configuration under root control. Do not use the repository's reference-host provisioner or installer on the school VM.

### Upgrade an existing rehearsal copy

1. Retain the old release, configuration, helpers and grants. Stop the API, timers and other writers across all hosts. Confirm native utilities have stopped. Require a [verified backup](#backup-restore-and-updates).
2. Review the [010 cutover](database-administration.md#check-the-010-cutover). Reconcile earlier attempts and preserve the edition, generation and source receipts.
3. Compare the files and policies in the fresh installation below with the existing ones. Skip creation of existing identities and storage. Add the verifier if missing. Stage matching helpers and configuration during downtime.
4. If another installer manages the deployment, use its upgrade procedure. For this layout only, check the prior link and require an unused `next` path. Replace the fresh installation's `ln` command with the following from the administrative Bash shell.

```bash
sudo ln -s releases/v0.3.0-rc.1 /opt/swiss-address/next &&
    sudo mv -T /opt/swiss-address/next /opt/swiss-address/current
```

Keep the API stopped until you verify the migration.

### Prepare a fresh application installation

Use a fresh administrative Bash shell on Rocky. Check the paths, user and group names, systemd unit and sudo policies for collisions first. Stop if any belongs to another application. Use the four dedicated accounts without interactive logins. CHADDRM owns schema and statistics, CHADDRW stages data, CHADDRV reconciles and publishes, CHADDRR only reads. The instance owner handles database authorization and physical backups.

```bash
set -euo pipefail
base=/opt/swiss-address
cd "$base/releases/v0.3.0-rc.1"
for u in chaddrm chaddrw chaddrv chaddrr; do
    if getent passwd "$u" || getent group "$u"; then exit 1; fi
done
sudo install -d -m 0755 /var/lib/swiss-address/db-users "$base/libexec" /etc/swiss-address
for u in chaddrm chaddrw chaddrv chaddrr; do
    sudo useradd --system --user-group --create-home --home-dir "/var/lib/swiss-address/db-users/$u" --shell /sbin/nologin "$u"
    sudo chmod 0700 "/var/lib/swiss-address/db-users/$u"
done
sudo install -d -m 0700 -o chaddrw -g chaddrw /var/lib/swiss-address/work
sudo install -d -m 0750 -o root -g chaddrw /var/lib/swiss-address/inbox
sudo install -m 0755 bin/swiss-address deploy/verify-publish "$base/libexec/"
sudo install -m 0644 deploy/runtime.env /etc/swiss-address/runtime.env
sudo install -m 0644 deploy/odbc.ini /etc/swiss-address/odbc.ini
sudo sed -i '/^\[CHADDR\]$/,$d' /etc/swiss-address/odbc.ini
sudo install -m 0644 deploy/swiss-address.service /etc/systemd/system/swiss-address.service
sudo sed -i 's/^Environment=SWISS_ADDRESS_DATABASE=CHADDR$/Environment=SWISS_ADDRESS_DATABASE=CHADDRT/' /etc/systemd/system/swiss-address.service
sudo ln -s releases/v0.3.0-rc.1 "$base/current"
policy=$(mktemp)
cat >"$policy" <<'POLICY'
chaddrw ALL=(chaddrm) NOPASSWD: NOSETENV: /opt/swiss-address/libexec/swiss-address refresh-stats CHADDRT
chaddrw ALL=(chaddrv) NOPASSWD: NOSETENV: /opt/swiss-address/libexec/verify-publish CHADDRT
POLICY
sudo /usr/sbin/visudo -cf "$policy"
sudo install -m 0440 -o root -g root "$policy" /etc/sudoers.d/swiss-address-local
rm "$policy"
sudo /usr/sbin/visudo -c
sudo -l -U chaddrw
```

Check that no broader authorization exists. Keep SELinux enforcing and ask the administrator to check file labels. Leave the unit disabled if using the NixOS reader.

## Prepare or upgrade the schema

**Only if CHADDRT does not exist** and the DBA has reserved this name and new storage, the administrator can create the directory and grant traversal to the service users. Check that `db2iadm1` is the correct instance group. For an existing target skip creation. Have the DBA check catalog traversal without granting broad access to other data.

```bash
sudo install -d -m 0700 -o db2inst1 -g db2iadm1 /var/lib/swiss-address/CHADDRT
sudo setfacl -m u:chaddrm:--x,u:chaddrw:--x,u:chaddrr:--x,u:chaddrv:--x /var/lib/swiss-address/CHADDRT
```

For that **new database only**, from the profiled instance owner shell run

```bash
db2 'CREATE DATABASE CHADDRT ON /var/lib/swiss-address/CHADDRT DBPATH ON /var/lib/swiss-address/CHADDRT USING CODESET UTF-8 TERRITORY CH RESTRICTIVE AUTOCONFIGURE APPLY NONE'
```

For either route, on the confirmed dedicated database, review and apply the matching grants from the instance owner's shell. Check the server and instance again first.

```bash
. "$HOME/sqllib/db2profile"
export SWISS_ADDRESS_ADMIN_DATABASE=CHADDRT
bash /opt/swiss-address/current/db/authorize.sh CHADDRT
```

### Run the owner migration

In the administrative Bash shell define this local function for operator commands. It uses the caller-selected service identity, a clean environment and the local DSN. Keep the DBA session and passwords out of the service.

```bash
set -euo pipefail
swiss_local() {
    local identity=$1
    case "$identity" in chaddrm|chaddrw) ;; *) return 2 ;; esac
    shift
    (cd / && sudo -H -u "$identity" -- /usr/bin/env -i \
        HOME="/var/lib/swiss-address/db-users/$identity" LANG=C.UTF-8 \
        PATH=/opt/ibm/db2/V12.1/bin:/usr/bin:/bin DB2INSTANCE=db2inst1 DB2CODEPAGE=1208 \
        ODBCSYSINI=/etc/swiss-address ODBCINI=/etc/swiss-address/odbc.ini \
        LD_LIBRARY_PATH=/opt/ibm/db2/V12.1/lib64:/usr/lib64 \
        /opt/swiss-address/current/bin/swiss-address "$@")
}
swiss_local chaddrm migrate CHADDRT
swiss_local chaddrm migrate CHADDRT
swiss_local chaddrm dataset list CHADDRT
```

The second migration must make no changes. Run the [010 cutover checks](database-administration.md#check-the-010-cutover) as CHADDRM. Require all ten exact hashes and the expected edition history. Do not edit applied migrations. An uncertain outcome requires a fresh inspection before retry.

## Import and verify a delivery

Use an authorized original Swiss Post sorting ZIP and an independently recorded expected SHA-256. Never send either the ZIP or its contents to public CI. Keep existing editions available. Recheck the two values entered below before proceeding.

```bash
set -euo pipefail
read -r -p 'Absolute path to the authorized original ZIP: ' source_zip
read -r -p 'Approved SHA-256: ' digest
[[ $digest =~ ^[a-f0-9]{64}$ ]] || exit 1
[[ $source_zip == /* && -f $source_zip && ! -L $source_zip && $source_zip == *.zip ]] || exit 1
zip="/var/lib/swiss-address/inbox/${source_zip##*/}"
sudo test ! -e "$zip"
sudo test ! -L "$zip"
sudo install -o root -g chaddrw -m 0440 -- "$source_zip" "$zip"
swiss_local chaddrw inspect-archive "$zip"
```

**Stop if the digest, delivery date or record counts differ from the approved delivery.** The next command imports and can switch the active edition. Use the same shell.

```bash
swiss_local chaddrw import CHADDRT --archive "$zip" --expected-sha256 "$digest" --work-parent /var/lib/swiss-address/work
swiss_local chaddrm dataset list CHADDRT
```

Confirm the digest, delivery date, generation and active edition. Native IMPORT stages the attempt. The separate verifier compares source fields, then requests verified publication. The writer cannot replace that decision with a receipt. Preserve the original archive, private work directory and receipts. A successful IMPORT removes the DEL files. For a later [independent audit](../../ingest/README.md), stage the unchanged ZIP in a fresh private directory and compare its manifest to the original run.

After any failure stop scheduled work, compare the actual active edition and lease in a new session, and confirm native utility quiescence with the DBA. Follow [recovery](database-administration.md#import-and-publish) before considering retry. Never infer failure to commit from a lost reply.

## Start and reach the Rocky service

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now swiss-address.service
systemctl is-active swiss-address.service
curl -fsS http://127.0.0.1:8786/api/v1/live
curl -fsS http://127.0.0.1:8786/api/v1/ready
curl -fsS http://127.0.0.1:8786/api/v1/edition
```

Use the VM's existing authorized SSH route. Examples include a host-only address or an approved VirtualBox NAT mapping from host **127.0.0.1:2222** to guest SSH port 22. Verify the SSH host key with the administrator. Use your own unprivileged login in the `rocky-school` SSH alias. No public API or Db2 port is needed. On NixOS run

```bash
ssh -N -o ForwardAgent=no -o StrictHostKeyChecking=yes -o ExitOnForwardFailure=yes -L 127.0.0.1:8786:127.0.0.1:8786 rocky-school
```

Leave that terminal open. Visit [the local browser interface](http://127.0.0.1:8786/). In a second terminal with Nix flakes enabled run

```bash
ref=github:joel-furrer/swiss-address/769b0193bc36a5f51fe8a4023eadea10e8d12c89
nix run "$ref" -- --version
nix run "$ref" -- config check
nix run "$ref" -- health
nix run "$ref" -- edition
```

Use `nix profile install "$ref"` for a persistent CLI. Liveness only checks the process. Readiness checks the database. An empty compatible installation can report no published edition. After import compare the returned edition with the source and test a known address.

## Run the API on NixOS instead

These instructions pin both ends to RC1. For the unreleased software use the [development reader guide](first-address.md#install-on-nixos).

Keep migration, import and verification on Rocky. Skip the Rocky API and SSH tunnel. This route needs a private route to the VM, an approved Db2 TLS listener, a trusted CA and matching DNS name. The DBA must provision an authenticated CHADDRR login. No writer, verifier or DBA secret goes on the laptop. Arrange an authorized [full unmodified client and instance](db2-client.md#full-unmodified-installation) first. The tested setup uses the external 12.1.5 client at `/opt/ibm/db2/V12.1` and a dedicated db2cli instance. Do not put the archive, installed tree or passwords in a flake or Nix store.

Copy [rocky-reader.nix](../../examples/nixos/rocky-reader.nix) and its [IBM client runtime module](../../examples/nixos/ibm-client-runtime.nix) beside the laptop flake, adjust the host and TLS port, and merge this fragment into the existing flake. Retain the existing `nixpkgs` input, modules and special arguments. Replace `laptop` with the existing configuration name. Preserve all hardware, boot, disk and other host modules.

```nix
{
    inputs.swiss-address.url = "github:joel-furrer/swiss-address/769b0193bc36a5f51fe8a4023eadea10e8d12c89";
    outputs = inputs@{ nixpkgs, ... }: {
        nixosConfigurations.laptop = nixpkgs.lib.nixosSystem {
            system = "x86_64-linux";
            specialArgs = { inherit inputs; };
            modules = [ ./configuration.nix ./rocky-reader.nix ];
        };
    };
}
```

The module enables `services.swiss-address`, its demo UI and managed ODBC. It requests CHADDRT over TLS on example port 50001. Verify the profile paths before activation. Install the CA at `/etc/ssl/swiss-address/db2-ca.pem` and supply the reader password alone as a restricted runtime file at `/run/secrets/swiss-address-db` using the site secret manager on every boot. Do not disable certificate checks. In the host configuration directory include the new module in Git if applicable, review `nix flake lock` changes, then run `sudo nixos-rebuild build --flake .#laptop`. Review and activate locally with `sudo nixos-rebuild switch --flake .#laptop` only after permission. Run the same loopback health and browser checks. [Verify TLS at the server](db2-client.md#verify-tls-on-the-server) and confirm authenticated recovery after a planned VM restart. The reader module does not configure the server's TLS state.

## Backup, restore and updates

This procedure covers the Rocky instance. For the standalone NixOS guest use [Db2 backup and restore](operations.md#backup-and-restore).

Before upgrades arrange a maintenance window across all hosts. Pause imports, stop all project readers, close operator connections and confirm no active utility or unrelated sessions. Record versions, ledger, edition, generation, grants and counts. The following is an offline [Db2 backup](https://www.ibm.com/docs/en/db2/12.1.x?topic=commands-backup-database) example from the profiled instance owner. Use a newly reserved protected directory on a verified backup mount. Preserve previous verified sets.

```bash
set -e
umask 077
mountpoint -q /mnt/private-backup
backup=$(mktemp -d /mnt/private-backup/CHADDRT.XXXXXXXX)
db2 "BACKUP DATABASE CHADDRT TO $backup"
find "$backup" -maxdepth 1 -type f -print
read -r -p 'Full path of the new single-part image: ' image
db2ckbkp "$image"
(cd "$backup" && sha256sum -- ./* > ../"$(basename "$backup")".sha256)
```

Keep the [image check](https://www.ibm.com/docs/en/db2/12.1.x?topic=commands-db2ckbkp-check-backup), checksums and inventory protected off-host. On a **separate, empty, isolated** compatible instance reserve an unused CHADDRT target and verify paths, ACL traversal, encryption keys, storage mapping and checksums first. For matching paths and a single image set, use the [restore procedure](https://www.ibm.com/docs/en/db2/12.1.x?topic=commands-restore-database) with the actual backup timestamp. For differing layouts ask the DBA for a redirected restore.

```bash
read -r -p 'Isolated image directory: ' directory
read -r -p 'Fourteen-digit backup timestamp: ' stamp
[[ $stamp =~ ^[0-9]{14}$ ]] || exit 1
db2 "RESTORE DATABASE CHADDRT FROM $directory TAKEN AT $stamp INTO CHADDRT"
```

Never replace an existing target. Require normal database state, matching ledger, edition, generation, field checks, grants and authenticated positive and negative address queries. Discard stale administration plans after restore. Divergent histories can share a digest and generation.

### Restore to separate storage on a shared instance

For a same-version recovery rehearsal, the DBA can reserve a new alias and unused automatic-storage and log paths on the existing instance. Check the system and local database directories for collisions. Verify the image and mount first. Work in a new private directory as the instance owner and keep the source online after backup.

The following example assumes the verified single-part image came from CHADDRT. The DBA has reserved CHADRDR and the new directory below. Use the actual paths approved for the site.

```bash
umask 077
target=/data/dbstorage/swiss-address/restore-rehearsal
test ! -e "$target" && test ! -L "$target" || exit 1
mkdir -m 0700 "$target" "$target/logs"
db2 "RESTORE DATABASE CHADDRT FROM '$directory' TAKEN AT $stamp ON '$target' DBPATH ON '$target' INTO CHADRDR NEWLOGPATH '$target/logs' REDIRECT GENERATE SCRIPT restore.clp"
awk '!/^[[:space:]]*(--|$)/' restore.clp
```

Review every active statement. Confirm the source image, distinct target alias, new data and log paths, and final CONTINUE. For manual tablespaces also require an approved container map. Execute the reviewed script with `db2 -stf restore.clp`. The redirected phase can emit SQL1277W. Inspect the final CONTINUE result and confirm the restored database accepts connections before any queries. Grant only the required traversal on new storage. Compare the ordered ledger, publication history, attestations, effective reader grants and counts for every edition, then perform [an independent field check](../../ingest/README.md). A new alias on shared storage cannot establish off-host recoverability or an engine version transition.

### Update or return to a retained edition

To roll back **data** inspect `swiss_local chaddrm dataset list CHADDRT` again, select a retained eligible edition and use `swiss_local chaddrm dataset activate CHADDRT "$retained_sha" --expect-active "$active_sha" --expect-generation "$generation"` with freshly reviewed values. Verify the new generation. A **software** rollback needs compatible readers, helpers and schema. For an incompatible downgrade recover the pre-upgrade database separately. Never down-migrate by editing the ledger. For a later release pin the new revision, verify its bundle and compatibility notes, rehearse on a restored copy, then repeat the coordinated upgrade above.

## Read the generated manual locally

On NixOS choose the documentation revision linked in the prerelease notes. This builds the searchable manual and serves it on loopback only. Stop the server with Ctrl+C.

```bash
read -r -p 'Documentation commit (40 hex digits): ' docs_commit
[[ $docs_commit =~ ^[0-9a-f]{40}$ ]] || exit 1
manual=$(nix build --no-link --print-out-paths "github:joel-furrer/swiss-address/$docs_commit#manual")
test -f "$manual/index.html" || exit 1
nix shell nixpkgs#python3 -c python3 -m http.server 8000 --bind 127.0.0.1 --directory "$manual"
```

Open [the manual](http://127.0.0.1:8000/). The Pages site continues to cover the stable release.

## If installation fails

Record the failing step, time, release tag, binary version, `uname -m`, `db2level`, `rpm -q unixODBC`, schema version and SQLSTATE. Check `systemctl status swiss-address --no-pager`, `journalctl -u swiss-address -b -n 50 --no-pager` and the three loopback requests inside the API host before investigating the laptop route. Check `sudo -l -U chaddrw` and private utility logs for import failures. For NixOS also record `nixos-version` and the pinned revision. Review [troubleshooting](troubleshooting.md). Send only redacted errors. Exclude personal addresses, archives, passwords, connection strings, account details, private keys, backups and raw diagnostics.
