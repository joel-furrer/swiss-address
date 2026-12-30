# Administer Db2 databases

<span id="database-administration"></span>

For a native installation use the [Rocky VM procedure](rocky-vm.md). It uses the same 010 ledger and needs no Community container.

| Task | Start here |
| --- | --- |
| Create or upgrade a database | [Check the target](#create-and-upgrade), then [verify schema 010](#check-the-010-cutover) |
| Check a reader or writer's authority | [Verify privileges](#verify-privileges-and-reader-access) |
| Recover a failed import or a lost reply | [Determine the durable outcome](#import-and-publish) |
| Protect or restore a standalone guest | [Use an offline backup set](#offline-backup-and-isolated-restore) |
| Resume work after restoring | [Discard plans from the old history](#reconcile-plans-after-restoration) |

## Select NixOS maintenance units

These units are available from the candidate flake's default NixOS module. Pin the reviewed revision on each host. The API can run against a separately administered Db2 LUW server on another operating system. Its reader credential never supplies OS authentication for maintenance. The database host can select the units with the API disabled.

| Selection under services.swiss-address | Manual unit or policy |
| --- | --- |
| `admin.execution`, `admin.containerName` | `host` uses the site's local IBM client and identities. `docker-exec` requires the enabled local Community profile, the admitted `postdata` container ID, instance db2inst1 and target POSTDATA. The supported containerName is postdata. Docker administrators are trusted host administrators. |
| `database.name`, `admin.instance`, `admin.odbcDirectory`, `admin.clpDirectory` | Native target, OS-authentication instance, DSN directory and CLP binary directory. The owner needs ODBC for migration. The writer and statistics owner also need CLP. Provision local accounts and owner homes in advance for native jobs. |
| `provisioning.enable`, `provisioning.dataDirectory` | Start swiss-address-provision once. Specify /database/data for the admitted container. Native creation retains the reference Rocky host, instance, target and storage guards in db/provision.sh. |
| `migration.enable` | Start swiss-address-migrate as the schema owner CHADDRM during an approved upgrade window. |
| `importer.enable`, `archive`, `workDirectory`, `expectedSha256`, `calendar` under importer | Start swiss-address-import as CHADDRW. Native execution uses the existing importer.instance, clpDirectory and statisticsHelper options with admin.instance and admin.clpDirectory as optional shared settings. Only the writer's fixed-target owner helper performs statistics. |
| `statistics.enable` | Start swiss-address-statistics as CHADDRM to refresh the nine fixed project tables. |
| `backup.enable`, `backup.directory`, `backup.minimumFreeMiB`, `backup.stopUnits`, `backup.calendar` | Start swiss-address-backup on the local Community database host. The directory defaults to its verified backup mount. An explicit calendar selects the offline maintenance window. |
| `recovery.enable`, `recovery.backupSet`, `recovery.timestamp` | Start swiss-address-restore-database only on an authorized isolated empty instance. Supply the exact set directory and 14-digit Db2 timestamp. |

All switches default off. Both calendars default to null. Site administrators may delegate starting an individual unit through their systemd authorization policy. The local backup and provisioning jobs use the instance owner inside the admitted container. They receive neither a copy of the reader password nor reusable migration/writer credentials. Timers skip missed windows. A system switch installs selected unit definitions. Provisioning, migration and restore require an operator start. The generated module reference gives each option's type, default and full name.

For an initialized local development instance, this database-only configuration exposes a manual migration and backup. The server module has its own license, image, credential and storage prerequisites. [Local Db2 setup](db2-server.md)

```nix
{ inputs, ... }:
{
    imports = [
        inputs.swiss-address.nixosModules.default
        inputs.swiss-address.nixosModules.db2
    ];
    services.swiss-address-db2 = {
        enable = true;
        # Set this only after reviewing the terms for the selected image.
        acceptLicense = true;
        credentials.environmentFile = "/run/secrets/db2-bootstrap";
        credentials.readerPasswordFile = "/run/secrets/db2-reader";
    };
    services.swiss-address = {
        database.name = "POSTDATA";
        admin.execution = "docker-exec";
        migration.enable = true;
        backup.enable = true;
    };
}
```

## Schema upgrade

```mermaid
flowchart TD
    accTitle: Rehearse on a copy
    accDescr: Capture the manifest, active edition and grants before taking a verified backup. Restore into unused rehearsal storage.
    Record[Record current state] --> Backup[Verify physical backup]
    Backup --> Restore[Restore to empty target]
    Restore --> Check[Check ordered ledger]
```

```mermaid
flowchart TD
    accTitle: Admit the upgrade
    accDescr: CHADDRM applies missing migrations. Compare all ten ledger pairs and the schema seal, then check grants, selection and reader queries before scheduling cutover.
    Owner[Apply missing migrations] --> Seal[Verify ledger and seal]
    Seal --> Read[Test reader and privileges]
    Read --> Cutover[Schedule site cutover]
```

The migrator appends missing versions and checks earlier checksums. Upgrade participants must agree on schema and helper versions. Migration 010 admits verified 009 and 010 editions for guarded management. Existing historical rows retain their original evidence. [Compatibility and cutover queries](database-administration.md#check-the-010-cutover)

## Create and upgrade

Verify the host, target, instance, pinned image or native installation, mounted storage, capacity and distinct CHADDRM, CHADDRW, CHADDRV and CHADDRR identities.

- **Fresh dedicated instance.** Start `swiss-address-provision` once. Creation precedes authorization. Stop on pending or completed receipts, occupied catalogs or existing storage. Preserve all receipts. With a creation receipt the read-only probe distinguishes a missing ledger, wrong owner, incompatible ledger and complete manifest. Reconcile partial setup with the DBA on an isolated copy, including storage, schema owner and grants.
- **Existing project database.** Skip provisioning. Verify a protected backup and rehearse restore. Record every ledger row, the active digest, retained editions, counts and known search and validation results. Keep the old generation. Drain readers across hosts, stop timers, exclude manual and remote work and reconcile incomplete imports.

Start `swiss-address-migrate` manually. The migrator verifies target and owner, locks the ledger and checks the ordered prefix. It locks the attempt table and rejects unfinished staging before upgrading. Each file commits with its checksum.

!!! warning "Mismatch, timeout or uncertain commit"
    Preserve source and failure evidence. Reconnect as CHADDRM. Compare durable versions and hashes to the candidate files and inspect objects and privileges before retrying. Never edit an applied migration or copy a hash into the ledger to repair a mismatch.

Use the [010 checks](#check-the-010-cutover) or the [historical 009 procedure](#check-the-009-cutover) for the exact binary. Keep the prior serving system until cutover verification succeeds.

### Check binary compatibility

| Binary and schema | Candidate policy |
| --- | --- |
| Released 0.2.1 on 006 | Historical release behavior. Drain this reader for all schema changes. It does not attest the full ledger. |
| Candidate reader on unchanged 006 | Only an exact 001–006 manifest succeeds, with explicit existing reader SELECT on the base ledger. A stock restricted reader without this grant is unavailable. Migration 007 introduces the narrower view. Each migrator continues to its own final schema. No unit grants base-table access automatically. |
| Candidate reader on 007 | Exact 001–007 via CHADDR.READER_MANIFEST. Use matching writer and edition tools only on their final schema. Finish 007 recovery with matching tools before upgrading. |
| Candidate reader on 008 | Require eight exact hashes, a valid seal and one directory status row. Finish outstanding work with compatible tools before upgrading. |
| Frozen 009 binary on 009 | Require all nine hashes and the full seal for admission, verification, publication and edition changes. The reader needs the manifest and publication status projections. The frozen checkpoint cannot reselect a verified 009 edition after a rollback. Keep management fenced. |
| Candidate on 010 | The development and RC1 writers require ten exact pairs. The reader also accepts exact 009 with its directory projections. Keep all earlier binaries fenced after cutover. No downgrade in place. |
| Earlier 007 binaries on 008 | Unsupported. Verify refusals on a copy, including direct older CLI paths. Fence old identities and binaries during the entire cutover. |
| Partial, older or future manifest | Fail closed. /live remains independent. /ready can succeed on a compatible empty database with published=false. |
| Released writer/migrator or released reader on 007 | Outside the supported downgrade path. Keep compatible software with the upgraded database. A generation rollback changes binaries and units. To return to 006, route to a separately verified compatible restored database and reconcile writes since the backup. |

Grant a custom reader only the same application views, manifest and directory status as CHADDRR. The owner alone maintains both the ledger and the checksum reference. The migrator installs the first eight reference rows at 008 and the ninth at 009 and the forward correction adds the tenth at 010, each inside its version transaction. Running the SQL file alone is insufficient.

Before 008, check every published date against the original receipts, the unique singleton and its selection history, all STAGING IDs and the bulk lease, including a lease on a closed attempt. Stop on a mismatch. Preserve unknown historical input, importer build and event generations as NULL. Compare admission and selection evidence on the restored copy. Never use a later digest, current filename or wall clock to invent past validation. Restore and reconcile a separate compatible copy for a database downgrade. A NixOS rollback only changes the deployed software.

### Prepare for schema 009 or 010

1. Review the [native evidence and open gates](../reviews/database-integrity-triage.md#db-05-publication-contract) on a disposable rehearsal copy. Stop if the server, alias, instance, identities, expected edition or reviewed build differ.
2. Verify a backup before changing versions. Never repeat provisioning on an existing instance. Install the matching runtime and CHADDRV identity. For Community, rehearse container recreation with the existing volume and [verify TLS again](db2-server.md#check-remote-tls-after-recreation). Restart alone cannot apply changed mounts.
3. Have the instance owner review and apply the matching `db/authorize.sh` grants on the intended restrictive database. Use the owner migrator for the selected version.

### Check the 010 cutover

Use only on a rehearsal copy with the reviewed forward correction. Review [instance prerequisites](#prepare-for-schema-009-or-010) and [role checks](#verify-privileges-and-reader-access) first. On 009, SQLSTATE 75022 can prevent activation or retirement of a verified edition. Do not edit its metadata or force another import. Preserve the active selection, all verification records and a verified pre-upgrade backup. Resolve any lease and unfinished attempt with the matching previous tools. Drain all participants including readers, external clients, schedules and utilities.

Pin the new server tools and readers together. Check `sha256sum db/migrations/*.sql` against the approved release manifest. On a fresh database provision once before migration. Use `systemctl start swiss-address-migrate` on the configured administration host and check its result. The migrator applies all missing versions. Do not run individual SQL files or insert your own seals.

In a fresh authenticated CHADDRM session run these statements in order.

```sql
SELECT version, sha256 FROM chaddr.schema_migration ORDER BY version;
SELECT version, sha256 FROM chaddr.expected_migration
UNION ALL SELECT version, sha256 FROM chaddr.verification_migration
UNION ALL SELECT version, sha256 FROM chaddr.management_migration ORDER BY 1;
SELECT matched FROM chaddr.compatible_schema;
SELECT p.edition_id, s.generation FROM chaddr.publication p
JOIN chaddr.publication_status s ON s.generation=p.generation WHERE p.slot=1;
SELECT a.attempt_id FROM chaddr.attempt a
WHERE a.import_schema IN (9,10) AND a.state='PUBLISHED'
AND NOT EXISTS (SELECT 1 FROM chaddr.completed_import c WHERE c.attempt_id=a.attempt_id);
```

1. Compare both ordered lists against all ten approved files. Require versions 1 through 10 and exactly one `matched` row with 10.
2. Require one selection row. A new installation has a null edition and generation zero. The last query must return **no rows**. Keep legacy data distinct from verified imports.
3. Compare full verification records, selection, generation and retained editions with the pre-cutover inventory. [Check privileges and reader access](#verify-privileges-and-reader-access).
4. Test guarded rollback and return on the disposable copy. Take the selected digest and generation from the same read for each change. Expect one generation increment per change and none for import replay. Reconcile a missing acknowledgement before further action.

A binary rollback cannot undo this migration. To return to a previous schema, verify an isolated restore with its matching tools, account for later writes, retire prior administration plans and obtain cutover approval. The same digest and generation can occur on divergent histories.

### Check the 009 cutover

Use the [common prerequisites](#prepare-for-schema-009-or-010) on a disposable copy. This section covers historical 009 only.

For the frozen 009 checkout run `sha256sum db/migrations/*.sql`. On the target use a fresh authenticated CHADDRM session in the maintenance window. Compare the **ordered version and digest pairs** in each of the first two results against those nine files. Both lists must contain exactly versions 1 through 9. Expect one row with 9 from the third query and one row from the fourth. For an empty installation require a null edition and generation zero. For an upgrade reconcile the active ID, generation and retained digests with the pre-upgrade record. The last query must return zero rows.

```sql
SELECT version, sha256 FROM chaddr.schema_migration ORDER BY version;
SELECT version, sha256 FROM chaddr.expected_migration
UNION ALL SELECT version, sha256 FROM chaddr.verification_migration ORDER BY 1;
SELECT matched FROM chaddr.compatible_schema;
SELECT p.edition_id, s.generation FROM chaddr.publication p
JOIN chaddr.publication_status s ON s.generation=p.generation WHERE p.slot=1;
SELECT a.attempt_id FROM chaddr.attempt a
WHERE a.import_schema=9 AND a.state='PUBLISHED'
AND NOT EXISTS (SELECT 1 FROM chaddr.completed_import c WHERE c.attempt_id=a.attempt_id);
```

### Verify privileges and reader access

Check effective grants including group and PUBLIC grants. CHADDRR reads the published views, manifest and status. CHADDRW can stage data, invoke the fixed launchers and reconcile state. Its existing direct publication grant cannot supply the required evidence. Only the protected CHADDRV login should have non-owner access to the nine verification views and verification routines. Keep its credentials, launchers and ODBC configuration inaccessible for modification by the writer. Never delegate an arbitrary command, SQL session or user-controlled environment. Check the [native launcher requirements](../../db/README.md#verifier-installation) before enabling imports.

Run `swiss-address dataset list POSTDATA` as CHADDRM through `postdata-role` for the container. Check every page under the same maintenance fence. Use the selected alias on native installations. Confirm live, ready, expected empty or selected state, and representative positive and negative validation before reopening traffic. Preserve the prior selection and keep writers fenced on a mismatch. Never roll back to a binary that does not understand the upgraded manifest.

The candidate checks server, session identity and the ordered manifest for **each data transaction**, including reused connections. The bounded ordered query uses Db2 repeatable read through the final edition/data query and commit. Exclusive migration locks conflict with that transaction. An unsupported ledger, timeout, connection loss or failed verification closes admission for that request. Restore, arbitrary external catalog changes and old binaries also require operational exclusion. A checksum ledger cannot attest an owner who deliberately changes an object while leaving recorded history intact. Check real locking, transparent reconnect, performance and downgrade behavior on an isolated copy of the site deployment. [Schema compatibility decision](../adr/0004-nixos-deployment.md#schema-compatibility-and-upgrades)

## Import and publish

Follow the [independent comparison procedure](datasets.md#independent-comparison-boundary). The writer records its build, original source name and sizes with the lease and private receipt. Keep the ZIP, stage manifest, receipt and first failure private. The verifier has a one-hour child execution budget including publication.

### Resolve a failed or uncertain import

1. Pause schedules and fence writers. Confirm quiescence with the DBA on all hosts, including native utilities, verifier sessions, waiting writes and open transactions.
2. Reconnect to the exact server and database. Verify the identity, attempt ID, source and stage digests, receipt, lease, counters and initial selection event. Check the durable verification and completed import for 009 or 010.
3. Act on the **durable state** below. A receipt can survive an aborted commit. A later selection can supersede a successful publication.

| Observed state | Operator action |
| --- | --- |
| Confirmed PUBLISHED | Verify the initial selection, evidence and data. A later activation can change the current selection. Do not reimport to resolve a lost acknowledgement. |
| STAGING with a matching lease, no evidence and confirmed quiescence | Use the matching writer's `import DATABASE --recover RUN_DIRECTORY` once, then recheck FAILED and lease release. Recovery never approves publication. |
| Confirmed FAILED | Preserve the receipt and logs, correct the cause and initiate a fresh import and comparison. |
| Any inconsistent, unknown or still active outcome | Keep the database isolated. Preserve the original ZIP, receipts and backup. Have the DBA reconcile before any retry. Never construct a missing receipt or clear a lease manually. |

### Schedule a digest-pinned import

Stage the authorized ZIP outside the store. In the container profile select a file under /incoming and a private writer directory under /work. Publish the completed file by an atomic rename on the same filesystem. To enable scheduling, select a specific lowercase 64-digit importer.expectedSha256 and importer.calendar. Reconfigure the digest deliberately for each newly approved edition. Missing, unreadable, malformed, incomplete or mismatched archives fail before opening a writer connection or changing the active edition. Digest-pinned jobs discard pre-connection staging on failure. Manual jobs and admitted imports retain their private work for diagnosis. A deliberate repeat of an active validated digest follows the existing replay policy. The writer confirms publication and applies the same receipt, native IMPORT, bulk lease, row validation and guarded publication as a manual run.

### Understand receipts and cancellation

The importer writes the database and attempt ID to a private temporary file, syncs it, publishes it without overwriting an existing receipt and syncs the work directory and parent before committing admission. A write failure rolls back admission. A receipt can therefore precede a failed commit. On an ambiguous outcome preserve the run directory, stop competing work and inspect the actual target, archive digest, attempt, active edition, lease and utility status through a fresh connection. A missing row or unreadable receipt requires operator reconciliation. Never guess an ID, fabricate a receipt or automatically replay a failed commit.

The container unit creates a unique cancellation marker on the admitted work mount. On unit exit systemd removes that marker. The in-container writer checks it at its normal cancellation boundaries, including while waiting for CLP. A transaction already committing can still complete. Inspect the private attempt receipt after timeout, interruption or uncertain publication. Check for a still-running utility inside the container even if its host-side docker exec client exited. Use the state table above to decide whether recovery is appropriate. Never delete a lease solely because a host lock was released. A conflicting writer or publication fails without switching the prior edition. Owner-controlled retained edition activation requires the expected active digest. [Import and edition operations](../cli.md)

### Coordinate multiple hosts

Each host unit holds a nonblocking flock on the same root-owned maintenance directory. Cross-host writers rely on Db2's staging/lease and publication transaction, readers on transaction isolation and migrations on database locks. The offline backup engine must acquire exclusive database access. Statistics use the existing owner lock and Db2 utility locking. Operators must exclude external administrative sessions and utilities during upgrades, backup and restore. Separate remote API support does not qualify off-host CLI IMPORT. Qualify local OS login mapping, CLP and ODBC target identity, staging file locality and permissions, receipt recovery and the fixed owner RUNSTATS delegation on any proposed off-host topology.

## Offline backup and isolated restore

Use these units only with the admitted Community container. A unit creates a **verified set**. A [manual Db2 image](operations.md#back-up-transfer-and-restore) by itself cannot satisfy the restore unit. Remote and native DBAs own their backups.

### Create and protect a verified set

Reserve an idle window and set minimumFreeMiB from measured image size and growth. Pause scheduled and external writers and migrations. The backup unit checks mount ownership/mode, free space, expected instance and target, leases, staging attempts and other connections. By default it stops no services. Explicitly selecting the local swiss-address.service in backup.stopUnits authorizes stopping that reader only when active. The unit saves a private restart receipt, resumes that reader on success or failure, and checks interrupted receipts at boot. Other sessions cause refusal. Monitor unit failure and the age of the last independently protected, restored backup.

In guest root Bash with `backup.enable = true;` and all other clients drained, start and inspect the unit.

```bash
systemctl start swiss-address-backup
systemctl show swiss-address-backup -p Result
journalctl -b -u swiss-address-backup --no-pager
```

Expect `Result=success` and `Verified local backup in /backup/set.XXXXXXXX` with a unique suffix. Check the reader's readiness separately.

On 009 and 010 the source, post-backup and restored snapshots also include the ordered durable attestation fields and nine counts. Preserve the exact candidate, backup set, private receipt and approved ZIP separately. After restore verify them independently before opening traffic. A snapshot match cannot prove external field fidelity. From 008 the administrative preflight also requires a valid seal and a single directory generation. The before, after and restored snapshots include that generation so selecting the same edition again cannot hide an intervening change. On 006/007 the original snapshot layout is preserved. The helper rejects legacy ledger prefixes accompanied by newer schema markers. Keep the maintenance exclusion in force across the separate CLP calls.

Each attempt reserves a fresh private `/backup/set.XXXXXXXX` directory. The physical helper captures ledger, edition identity and counts, performs an offline compressed backup, compares the post-backup evidence and runs db2ckbkp and SHA-256. VERIFIED records local image checks and reader resumption.

**On failure**, preserve partial evidence and the private `backup.log`. A free-space check cannot reserve capacity. Never restore a partial set or retry into an occupied target. A lost Docker client can also leave an engine utility running. Inspect Db2 LIST UTILITIES SHOW DETAIL and actual reader readiness before ending the maintenance window. Keep the last verified set.

**On success**, copy the entire verified set with authenticated encrypted transfer to independently protected storage. Preserve source ownership or map back to the instance owner on the drill host (directory 0700, image, source.snapshot and SHA256SUMS 0400). Verify checksums against the source through a separately trusted channel.

If corruption or an unsupported ledger prevents automated backup, isolate the damaged source and preserve existing verified sets. Have the DBA take a separately authorized physical image using the manual Db2 workflow for investigation. Keep it clearly identified as unverified. Rehearse recovery from the last known good set into an empty instance before deciding cutover or reconciling later writes. The site owns retention, access control and alerting. These units never prune backups.

### Restore into an empty instance

1. [Prepare an isolated guest](../../examples/greenfield/README.md#initialize-the-server-client-and-empty-database) with the same admitted profile. Stop **before provisioning**. Keep the original database and off-host copy.
2. Transfer the complete verified set into the guest's private backup mount (container `/backup`). Preserve the `VERIFIED` marker and permissions.
3. Under `services.swiss-address.recovery` enable the unit and set `backupSet` to the directory **basename** (`set.` plus eight alphanumeric characters) and `timestamp` to the image's 14-digit Db2 timestamp. Build and switch only the isolated guest.
4. With separate restore authorization, run in guest root Bash.

```bash
systemctl start swiss-address-restore-database
systemctl show swiss-address-restore-database -p Result
journalctl -b -u swiss-address-restore-database --no-pager
```

Expect `Result=success`. The unit checks the image, empty catalog, empty admitted data directory and exclusive fresh /database/postdr path. The volume must support POSIX ACLs. The unit clears inherited default and access ACLs on the fresh directory. It gives db2inst1 full access, chaddrm group and chaddrr traversal alone, and no access to others. Traversal lets local Db2 open its database catalog. An ACL failure stops the unit before restore.

The unit restores into POSTDR, checks the actual server and compares the restored ledger, selected/retained identities and nine counts. A failed drill retains the target for investigation. Use a fresh isolated target for another drill. Before any traffic switch independently compare expected hashes with the binary manifest, exercise role denials, and compare actual search and validation against the source. Verify the reader can traverse /database/postdr without directory listing or write access. Use a **dedicated POSTDR reader**. Never use the normal POSTDATA endpoint for this check.

On a recovery host with the standalone guest's client files and matching credentials, use **only step 2** of the [temporary reader setup](operations.md#verify-a-restored-database-through-an-isolated-reader) as root. The source comparison in steps 1 and 3 requires both databases. On other hosts provide an equivalent isolated POSTDR profile. In Bash on the recovery host, verify the destination and compare the digest with the trusted backup inventory.

```bash
restored_url=http://127.0.0.1:18787/api/v1
swiss-address health --url "$restored_url" | jq -e '.database == "POSTDR" and .ready and .published'
swiss-address edition --url "$restored_url"
```

Stop on any discrepancy. Repeat [a known search and validation](../cli.md#query-an-api) with `--url "$restored_url"` on each command. Stop the temporary unit with `systemctl stop swiss-address-restore`, including on failure. [Reconcile pending plans](#reconcile-plans-after-restoration) before cutover.

## Private qualification

The following 006–008 probes are version-specific historical controls. Use matching binaries and pinned fixtures. They do not qualify the 009 publication path. For 009 require separate verification of first publication, queued inserts, interruption, replay, rollback and isolated restore. Do not run a failure drill on a live installation.

Record release and candidate revisions, Db2 server and client builds, image digest, DSN/TLS policy, host, fixture origin and digest, ledger, timings and outcomes privately. Use synthetic editions or explicitly licensed input. Authorization for each destructive rehearsal and isolated storage is required.

* On the approved disposable guest, run `bash acceptance/admin-units.sh DRILL EXPECTED_MACHINE_ID`. Select fresh-provision, existing-target, import-replay, authenticated-restart (combined loopback host), offline-backup, backup-refusal (hold an independently connected session) and isolated-restore on the appropriate distinct guests. The machine ID must come from the operator's inventory. Compare editions after recreation, reboot and verified restoration.
* On an independently restored disposable CHADDRT, run the candidate API on loopback with a short query timeout, quiesce all other clients and run as CHADDRM with the local instance profile: `python3 acceptance/schema_compatibility.py --disposable-database CHADDRT --schema 8 --port 8786`. Repeat with --schema 7 on the pre-upgrade copy and --schema 6 on a 006 clone under the explicitly authorized legacy read policy. It deliberately commits invalid ledger states and exercises reused connections and recovery. On the quiesced populated clone repeat with --concurrent and a 20-second reader statement deadline. This establishes ledger contention only. The status query itself accesses the publication pointer. For REV-87 separately observe the authenticated session waiting on a dependent raw-table query, show a conflicting ledger operation waiting on that same session, release the raw-table wait and require the original request to complete. Record session handles and timings. Keep CLP timings separate from ODBC request latency. If interrupted, isolate the database and restore the disposable clone. Test the default 006 reader denial before granting any optional test access.
* Run db/test-live.py as its documented CHADDRT writer, acceptance/edition_update.py for retained, invalid and concurrent publications and ingest/test_interruption.py with both supported signals. Compare the last active edition and receipts. On the compatible 006 clone run `python3 acceptance/reader_generation.py capture EVIDENCE --expected-system CANDIDATE_STORE_PATH --port 8786 --postcode KNOWN_PLZ`. After the separately approved generation rollback, run verify with the same evidence file, port and postcode and the previous generation's expected store path. Compare the independently collected ledger before and after, and run both binaries' endpoint and CLI contract checks before changing the database.
* Run `bash acceptance/admin-privileges.sh CHADDRT` separately as the restricted CHADDRR and CHADDRW accounts on the restored 008 clone. Verify reader denial on the base ledger and writes, writer denial of ledger modification, protected tables and arbitrary owner work, then check the authorized fixed statistics operation. Test reconnect after Db2 restart and an isolated restore. For TLS use `python3 acceptance/tls_reader.py --cli CLI --config TOML --valid GOOD --wrong-ca BAD_CA --wrong-hostname BAD_NAME --plaintext CLEAR_PORT`. Supply four managed ODBC directories, identical driver and reader identity, trusted fixture credential file and a known populated or compatible empty CHADDRT. The alternate hostname must resolve to the same server and the plaintext port must accept TCP. The harness checks handshake controls and runs the actual IBM doctor for each case. For concurrency and overhead record warm and cold p50/p95/p99, round trips, lock waits, throughput, timeouts and readiness recovery under concurrent traffic and a migration on the clone. Connection-only verification and TTL caching admit stale handles without a separately proven database fence.

On the quiescent synthetic 008 clone, run `python3 acceptance/manifest_timing.py --disposable-database CHADDRT --samples 100` as the locally authenticated CHADDRR. It compares once-per-physical-connection verification, per-transaction verification and verification after reconnect. Each run checks the manifest and active edition count. The reported CLP wall times include process invocation overhead. Use the existing acceptance/live_api.py request timings and Db2 lock monitoring for the deployed ODBC reader. Record the actual environment and run the concurrent rehearsal separately before drawing conclusions about service latency or safety.

For target-specific authorization, the hardened reader probe, service restrictions and cancellation outcomes, use the [security and recovery guide](security-and-recovery.md).

## Reconcile plans after restoration

Before reopening a restored database, fence old and new writers, schedulers and maintenance clients. Discard pending activation, retirement and pruning commands, including commands with an expected generation. Two histories can have the same selected digest and generation after independent changes. Confirm the intended instance, target and backup set out of band. Compare the restored ledger, event history, active and retained editions, leases, audit counts and original import receipts with the recovery record. Check for surviving utilities and sessions on all participating hosts. Never replay an old recovery receipt just because its attempt number matches. If the outcome is ambiguous, retain the private run and stop for DBA reconciliation. Only then inspect the restored selection and authorize a new plan against that branch.
