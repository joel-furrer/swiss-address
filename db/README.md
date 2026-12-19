# Db2 deployment and verification

For a new database on an existing server use the [independent provisioning procedure](../docs/product.md#independent-database-preparation). The following commands target the qualified Rocky reference installation.

The reference Rocky installation uses restrictive UTF-8 Db2 LUW databases. CHADDR serves the directory, CHADDRT holds update and recovery tests, CHADDRI exercises first installation and CHADDRQ qualifies original publisher snapshots. Other installations choose their own database names. The verified engine is Db2 Community 12.1.5.0, instance `db2inst1`. Its local IPC connection uses the effective OS identity. The project uses the existing instance and listener configuration.

| Local identity | Database privileges |
| --- | --- |
| `chaddrm` | Owns schema CHADDR and its tables, views, triggers and procedures. Runs the checksum-locked migrations. |
| `chaddrw` | Inserts staging rows, reads staging state and invokes the begin/fail/publish routines. Native IMPORT requires explicit utility packages and catalog reads in this restrictive database. |
| `chaddrv` | Reads the sealed manifest and staged field projections. Runs the comparison and calls the verification and publication routines. No utility, schema or direct evidence write grant. |
| `chaddrr` | Queries the published current and historical edition views. |

## Apply a reviewed release

Run from the reviewed checkout on the workstation. The SSH alias must resolve to the verified project VM. The admin login needs existing VM sudo rights for project database creation, service identities and release staging. The instance owner creates each database and grants its limited privileges. Migration runs as `chaddrm`. Operations stop on unknown catalog or OS account collisions. On an interrupted initial creation without a matching root-owned receipt, have the instance owner inspect the existing database before proceeding. Preserve it.

```bash
(
    set -euo pipefail
    host=swiss-address-vm-admin
    opts=(-F "$HOME/.ssh/config" -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no)
    ssh "${opts[@]}" "$host" 'hostname -s; df -h /data/dbstorage; rpm -q unixODBC libxcrypt-compat'
    release=$(ssh "${opts[@]}" "$host" 'mktemp -d /tmp/swiss-db.XXXXXXXX')
    [[ $release =~ ^/tmp/swiss-db\.[[:alnum:]]{8}$ ]]
    scp "${opts[@]}" -qr db "$host:$release/"
    for database in CHADDRT CHADDR; do
        ssh "${opts[@]}" "$host" "sudo -n bash $release/db/provision.sh $database"
        ssh "${opts[@]}" "$host" "sudo -n -Hu chaddrm env DB2INSTANCE=db2inst1 ODBCSYSINI=/etc/swiss-address ODBCINI=/etc/swiss-address/odbc.ini LD_LIBRARY_PATH=/opt/ibm/db2/V12.1/lib64 /opt/swiss-address/current/bin/swiss-address migrate $database"
    done
)
```

The default storage volume had 52 GiB available at initial inspection. Files live under `/data/dbstorage/swiss-address`. The instance owner owns this project directory. Each service identity can traverse it for Db2's local database catalog. Provisioning requires at least 8 GiB free before creating a database, and disables instance-wide configuration tuning for the creation. The CHADDR and CHADDRT database names, SSH host identity and exact VM hostname are checked. The release directory contains only project scripts. Operator authorization is required for a new host or additional privileges on a different Db2 release.

`swiss-address migrate` serializes application of each version with the migration ledger. It applies the DDL and records its checksum in the same transaction. Reapplying the migrations verifies the stored digests. A checksum mismatch fails before executing the changed SQL. Keep applied migrations immutable.

The frozen checkpoint requires 009 for mutations and has a verified-edition management defect. The [forward correction](../docs/guide/database-administration.md#check-the-010-cutover) requires 010 for writes. Preserve migrations 001–009 byte for byte. Install the new verifier identity and launcher, reconcile old attempts, then apply migrations with the matching owner binary during a drained maintenance window. [Cutover, full ledger and seal checks](../docs/guide/database-administration.md#check-the-009-cutover)

Migration 004 adds the archive basename, acquisition type and both byte counts to the durable per-attempt input audit. The importer records them from the verified Rust manifest. Some historical synthetic SQL fixtures omit this acquisition row. The original CHADDRT import 362 preceded the migration. Its [one-time verified receipt](receipts/chaddrt-362.sql) joins the two digests, member, version and row count before filling the measured basename and sizes. Two private import receipts and an independent rehash of the local original agreed. Re-execution verifies existing facts and rejects conflicting values. The source identifier records local acquisition and does not authenticate the upstream publisher.

## Verifier installation

The Community module supplies the dedicated identity, fixed no-argument launcher and matching loader. For Rocky, `db/provision.sh` includes CHADDRV on the reference host. For existing installations have the DBA check identity ownership, local catalog traversal and effective grants before upgrading. The Rocky bundle contains `deploy/verify-publish`. The existing release installer manages the statistics rule separately. The operator must install the verifier launcher as root at `/opt/swiss-address/libexec/verify-publish` with mode 0755 under protected root-owned directories and verify the matching `/opt/swiss-address/libexec/swiss-address` binary. Validate the fixed instance, home, library and ODBC paths in the launcher. Delegate only the approved database using a separate reviewed sudoers rule, for example on the test host:

```text
chaddrw ALL=(chaddrv) NOPASSWD: NOSETENV: /opt/swiss-address/libexec/verify-publish CHADDRT
```

Validate with `visudo -cf` before enabling the rule. Select the exact authorized alias, never a wildcard. On generic Linux and native NixOS use a site-owned equivalent with the selected runtime, absolute executable and one fixed database. POSTDATA uses `/usr/local/sbin/postdata-verifier` with no arguments. Other aliases use the libexec path above and one literal alias. The launcher must preserve standard input, clear the environment, and run `swiss-address verify-publish DATABASE` as CHADDRV. No operator should construct verification input manually. Keep the profile and executable outside writer control. Rehearse with synthetic data before enabling scheduled work.

## Publication

On 009 the [independent verifier](../docs/guide/datasets.md#independent-comparison-boundary) compares the unpublished attempt under shared raw-table locks and invokes PUBLISH_VERIFIED. Its atomic body writes evidence and invokes the 008 publication checks. A transition trigger requires matching evidence and all nine AFTER INSERT guards reject late inserts. Legacy selections retain their original evidence status.

On 008, BEGIN_IMPORT captures the previous edition and generation. The normal writer records its build, lease and input provenance before committing admission. Triggers restrict raw writes to admitted attempts. PUBLISH checks the control row, freezes input tables in order, verifies the predecessor and highest published date and validates the staged edition before changing the selection. Historical views expose only retained editions. FAIL_IMPORT distinguishes matching failure replay from unknown, conflicting or published attempts. Keep failed rows and receipts for diagnosis. See the [transaction and qualification limits](../docs/adr/0002-db2-delivery.md#directory-integrity-amendment-for-008).

The publisher checks the manifest/header, row count, gapless unique source positions, business codes, municipality/locality/street/building dependencies, office postcodes and routing alignment. Source entity and alias identities have unique edition-scoped keys. Documented exceptions have per-attempt counts in `CHADDR.AUDIT`. The insert utility uses logged transactions and separately verifies row counts, source checksums and publication status.

## Refresh optimizer statistics

Each new import runs online `RUNSTATS` on R00 through R08 and their indexes after bulk insertion and before validation/publication. A failure fails that attempt and preserves the previous published edition. Replay of an already published archive skips the load. The owner can repeat this maintenance after an interruption. From Rocky, using the project admin login:

```bash
sudo -n -Hu chaddrw /usr/bin/sudo -n -u chaddrm -- /opt/swiss-address/libexec/swiss-address refresh-stats CHADDRT
sudo -n -Hu chaddrw /usr/bin/sudo -n -u chaddrm -- /opt/swiss-address/libexec/swiss-address refresh-stats CHADDR
```

Each command reports nine refreshed tables. Deployment installs the root-owned executable and a validated sudoers rule permitting exactly those two invocations as the migration owner. The helper verifies the connected database and identity, serializes refreshes by database, and bounds its lock and execution times. The writer retains its limited Db2 grants.

On the first production import R06/R08 cardinalities were unknown. The exact-address query read about two million rows per call. With the same postcode, sample and four concurrent clients, 32 exact validations measured 12,135 ms p95 before refreshing and 86 ms p95 afterward.

## Test on CHADDRT

`db/test-live.py` is a real database integration test. Use only a separately authorized disposable 008 CHADDRT clone with synthetic inputs. Never mix these future-dated fixtures with original deliveries. It intentionally publishes a small synthetic edition with two building identities sharing one address. Each execution leaves its explicitly labeled attempts available for inspection. It requires the repository layout including `research/discovery/dictionary.tsv` and `research/discovery/fixtures/sorting.utf8`. The transaction test also needs the Rocky-compatible `transaction_writer` binary built with the locked `research/db2` Cargo manifest, plus the project's deployed unixODBC environment.

```bash
# On the VM, from a released project tree that chaddrw can read.
sudo -n -Hu chaddrw python3 "$PWD/db/test-live.py"
sudo -n -Hu chaddrw python3 "$PWD/db/test-live.py" --provenance
sudo -n -Hu chaddrw bash -c '
    set -a
    . /etc/swiss-address/runtime.env
    set +a
    python3 "$1/db/test-live.py" --transactions "$2"
' bash "$PWD" "$PWD/transaction_writer"
```

The target tests exercised duplicate key SQLSTATE 23505, invalid relation 75015, duplicate position 75017, unknown classification 75018, stale predecessor 75016 and post-publication insert 75003. A second connection observed only committed rows. While the writer held a staging insert, publication timed out with SQLSTATE 40001. Killing that writer before commit left the staged row absent. The same insert survived explicit commit. No test connects to a school database.
