# Operating the Rocky service

Site-specific procedures and historical qualification evidence. For a new deployment, use the [public operator guide](product.md) or the [independent NixOS installation](../examples/greenfield/README.md).

The workstation builds the Rocky executable. The deployment script uses curl and jq on Rocky to check readiness, the database name and publication before accepting a release. The Rocky VM stores the database and runs the service. All commands below use the project SSH aliases with verified host keys and no agent forwarding. Use the ordinary account for the tunnel. The named administrative actions require project VM sudo. [Tunnel and API quick start](#use-the-deployed-directory) · [Initial database setup](../db/README.md) · [Runner activation and status checks](operator-setup.md)

## Native application upgrade on 2026-12-08

The reference Rocky host runs SwissAddress 0.2.0 from protected merge `568893e`. The release manifest has SHA-256 `ff1e6d335d6ca34b280272fe49f4929fdc89b2ab50df27f9320bf39c621e687f`. The enabled systemd unit runs the Rust executable as `chaddrr`. The installer waited for CHADDR readiness and preserved the October 17 edition with 4,094,306 rows. The earlier native release, manifest `749eb687b1b9a7bff28225d1b1dfdda1bdb9bcc11f796fec8185bbb413f1b7fb`, remains available for rollback.

The installed CLI and Python, Rust and JavaScript examples queried the deployed API through a host-key-verified SSH tunnel. The browser completed locality, street and house selection and final validation at desktop and mobile widths. Thirty-two exact validations at concurrency four measured 7.6 ms median and 82.4 ms p95. These timings include the tunnel. [Native import and recovery qualification](acceptance.md#m09-native-rust-qualification)

## Previous application upgrade on 2026-12-07

The December 7 rollout used the release built from main `a5c8486`. Its SHA-256 manifest is `1c42c8df7061d6d80f37342e9bf9e0997d74c454b1455a79a84542e74e9c0044`. The prior release remains installed. Both Db2 log archive methods were OFF, and an attempted online-service backup was refused while its reader held a connection. For the verified offline backup, the operator stopped only swiss-address.service, backed up CHADDR, verified the new image with db2ckbkp, and restarted the service. No connections were forced. Migrations 005 and 006 were applied explicitly as the migration owner and the complete checksum ledger was verified before switching releases. The application installer then verified readiness on the selected October edition.

After rollout, all release-file checksums and the nine active table counts matched. Public validation, the cascading browser client and the OpenAPI contract passed. Thirty-two exact validation requests at concurrency four measured 6.8 ms median and 43.6 ms p95 through the SSH tunnel. [Dataset qualification](acceptance.md#m08-product-and-dataset-lifecycle)

## Inspect the running release

Run these read-only commands in a Rocky Bash session. Unit metadata, the release link and both HTTP checks together identify the software, reader and data currently in use.

```bash
systemctl is-enabled swiss-address.service
systemctl show swiss-address.service -p ActiveState -p User -p MainPID -p MemoryMax
readlink /opt/swiss-address/current
curl -fsS http://127.0.0.1:8786/api/v1/ready
curl -fsS http://127.0.0.1:8786/api/v1/edition
```

The normal state is enabled and active under `chaddrr`. Readiness reports `ready` and `published` separately. A reachable empty database can be ready for its first import. The edition response identifies the published archive by digest. Directory requests can pin that identifier.

## Start, stop and update

On Rocky, an administrator can start or stop just the project service with `sudo -n systemctl start swiss-address.service` or `sudo -n systemctl stop swiss-address.service`. Connections stop while the service is down. Inspect recent messages with `sudo -n journalctl -u swiss-address.service -b -n 30 --no-pager`. Rerun the readiness and edition checks after a restart.

On the workstation, run `bash deploy/install.sh` from the reviewed checkout in the pinned development environment. The installer builds the Rocky artifacts and transfers a manifest and files into a private temporary directory. On the verified VM it compares checksums, installs the unit and fixed maintenance policy, switches `/opt/swiss-address/current`, restarts and probes CHADDR. Deployment takes an exclusive lock on the project release directory. The installer activates the restricted RUNSTATS helper only after the selected database passes readiness. Previous releases remain under `/opt/swiss-address/releases`. On restart/readiness failure the installer restores the previous link, configuration and unit when available. Inspect the journal and published digest before accepting any rollout. Schema and dataset changes have separate lifecycles. Redeploy a previously verified compatible Git revision to revert application behavior. [Installer](../deploy/install.sh) · [Unit](../deploy/swiss-address.service) · [ODBC DSNs](../deploy/odbc.ini)

## Diagnose a failed lookup

| Observation | Check |
| --- | --- |
| Browser cannot connect | Keep the SSH tunnel open. Check for a local port conflict, verified SSH host key and an active service on Rocky loopback. |
| Ready, no publication | Inspect the target database and the private receipt of the last import. A failed attempt leaves the current pointer alone. |
| A suggestion disappears after editing a parent | The child ID belongs to its earlier parent. Select the new locality or street and choose a child from its options. |
| HTTP 400 or 404 | Inspect the fields, parent identifiers and requested edition. Load the edition endpoint to start a fresh chain. |
| HTTP 503 | Check target DSN, reader identity, IBM driver and database availability. Check connection pressure and retry later. Eight database operations can run concurrently. |
| Exact lookups suddenly take seconds | Inspect cardinalities and the actual plan for this edition. Refresh only the project statistics using the owner helper in the Db2 runbook. |
| A process stopped during import | Retain its private directory. Follow the receipt-based recovery command, then replay the original archive. |

Keep utility output private. It may contain source values. The deployed system authenticates ODBC through the local OS account, with the environment in `/etc/swiss-address/runtime.env`. The browser cannot access a writer identity. [Database runbook](../db/README.md) · [Attempt recovery](../ingest/README.md)

## Backup and disaster recovery

Retain the immutable source ZIP, independent checksums, source permission records, release manifest, migrations and private import receipts. An import replay reconstructs a directory from source. It does not reconstruct the original attempt history. The latter requires a database backup. Keep a protected copy on a separately managed volume for protection against VM or disk loss.

On this VM both CHADDRT log archive methods were OFF. A successful offline backup of **CHADDRT** on 2026-12-06 produced a 782 MiB image with timestamp `20261206185102`. `db2ckbkp` read the image and reported successful verification. This backup was made during an idle test interval. The production service stayed online. The following commands run in a Bash login environment as the instance owner on the approved Rocky VM. Schedule a test maintenance interval, check free space and active connections first, and let a busy database refuse the operation. Preserve existing connections.

```bash
set -eu
test "$(hostname -s)" = BBW141VB01
test "$(id -un)" = db2inst1
df -h /data/dbstorage/swiss-address
umask 077
backup=$(mktemp -d /data/dbstorage/swiss-address/backup-CHADDRT.XXXXXXXX)
db2 "BACKUP DATABASE CHADDRT TO $backup"
image=("$backup"/CHADDRT.*)
test "${#image[@]}" -eq 1
db2ckbkp "${image[0]}"
```

The recorded check verified the image format and contents at the backup location. On December 8, an offline backup of the nine-record CHADDRI first-install fixture passed db2ckbkp. A disposable Db2 12.1.5 instance restored the image to private storage using its own registry, network and IPC namespaces. The restored database matched all six migration checksums, the original edition digest and the expected row count. The native reader verified the restored publication. The drill used the same Rocky host. Off-VM recovery of a full production backup remains unverified. For a disaster drill, use a separately authorized, isolated replacement instance, verify the saved image, restore there, check the edition digest and counts, reapply migration checksum checks and run the reader acceptance before switching traffic. Overwriting a live database would destroy its current state. The tested recovery for interrupted imports is independent of physical disaster recovery. [Interruption and replay](../ingest/README.md) · [Verification evidence](acceptance.md)

## Use the deployed directory

On an authorized workstation with a verified `swiss-address-vm` SSH alias, leave this tunnel open and visit [the directory](http://127.0.0.1:8786/).

```bash
ssh -F "$HOME/.ssh/config" -o StrictHostKeyChecking=yes -o ForwardAgent=no \
    -o ExitOnForwardFailure=yes -N -L 127.0.0.1:8786:127.0.0.1:8786 swiss-address-vm
```

1. Enter a postcode prefix such as `80` or a locality such as `Winterthur`. Choose a postal locality. An exact four-digit postcode can select its sole eligible combination automatically.
2. Choose a street, then a building from the house-number list. Each selection narrows the next list to actual records. Use the arrow keys to navigate, Enter to select, Escape to dismiss and Tab to move focus.
3. Validate the selection. The server checks the three IDs together against Db2. Editing a parent clears its dependent selections. The page keeps the selected edition stable throughout.

[Mobile view on CHADDR](images/directory-mobile.png) · [Completed validation of the synthetic CHADDRT edition](images/directory-validation.png) · [API behavior, limits and examples](api.md) · [German presentation and live demo](presentation/README.md)

## December 2026 edition on POSTDATA

On December 14 the independent NixOS guest re-inspected the unchanged November 25 ZIP. Its publisher date is **December 19, 2026**, edition code 280275, with 4,092,193 source records. All nine private staged DEL hashes matched their manifest. POSTDATA listed only the October edition. Database referential checks for the new edition take place during import. Staging alone cannot establish their outcome.

The recorded December preparation predates 009. The following commands are for the **upgraded candidate** in an approved publication window. For the released 006 workflow use its matching manual. Before each activation read the active digest and numeric generation from one stable catalogue, following every page. Stop and re-plan on a change. After a restore discard all prior plans even if the pair matches. Run in **root Bash on the independent NixOS guest**. This is an operator action. The regular import stages the authorized ZIP itself and publishes on success. A retained edition that was subsequently rolled back can be selected again with the guarded activation below.

```bash
(
  set -euo pipefail
  today=$(TZ=Europe/Zurich date +%Y%m%d)
  (( 10#$today >= 20261219 ))
  old=4c791e3df6c08c755da6a7079a0cc310a5af243934fb01a4c28483095a379e39
  new=475bf72f42ec9ec166204a6992b03b55ada5748900caa6a4200fc85556773762
  zip=Post_Adressdaten-20261125.zip
  api=http://192.168.56.109:8786/api/v1
  current=$(curl -fsS "$api/edition" | jq -er .id)
  [[ $current == "$old" || $current == "$new" ]]
  printf '%s  %s\n' "$new" "/srv/postdata/incoming/$zip" | sha256sum -c -
  info=$(swiss-address inspect-archive "/srv/postdata/incoming/$zip")
  grep -Fxq effective_date=20261219 <<< "$info"
  grep -Fxq records=4092193 <<< "$info"
  postdata-role chaddrw swiss-address import POSTDATA --archive "/incoming/$zip" --work-parent /work
  active=$(curl -fsS "$api/edition" | jq -er .id)
  if [[ $active != "$new" ]]; then
    postdata-role chaddrm swiss-address dataset list POSTDATA
    read -rp 'Reviewed generation with the old digest active: ' generation
    postdata-role chaddrm swiss-address dataset activate POSTDATA "$new" --expect-active "$old" --expect-generation "$generation"
  fi
  curl -fsS "$api/edition" | jq -e --arg digest "$new" '.id==$digest and .effective_date=="20261219" and .records==4092193'
  postdata-role chaddrm swiss-address dataset list POSTDATA
)
```

If acceptance fails **after December became active**, roll back in guest root Bash. Use a fresh catalogue for rollback. Digest-only checks miss a switch away and back.

```bash
(
  set -euo pipefail
  old=4c791e3df6c08c755da6a7079a0cc310a5af243934fb01a4c28483095a379e39
  new=475bf72f42ec9ec166204a6992b03b55ada5748900caa6a4200fc85556773762
  postdata-role chaddrm swiss-address dataset list POSTDATA
  read -rp 'Reviewed generation with the new digest active: ' generation
  postdata-role chaddrm swiss-address dataset activate POSTDATA "$old" --expect-active "$new" --expect-generation "$generation"
  curl -fsS http://192.168.56.109:8786/api/v1/edition | jq -e --arg digest "$old" '.id==$digest and .records==4094306'
)
```

Use the [offline backup and isolated restore procedure](../examples/greenfield/README.md#back-up-recover-and-uninstall) for physical recovery. Edition rollback uses an existing retained edition and requires no restore.
