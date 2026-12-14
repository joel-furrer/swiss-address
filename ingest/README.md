# Importing a sorting edition

This runbook records the Rocky reference installation. For independent deployments, follow the [dataset import and update procedure](../docs/product.md#initial-import-and-update).

On the Rocky target, run the released importer under the dedicated local writer. Supply a read-only original ZIP accessible to `chaddrw`. For a new delivery, verify CHADDRT before running the same command with CHADDR. The first line of output identifies the private run directory. Source validation errors identify the failed check on stderr. Db2 utility output remains in private run files.

```bash
sudo -u chaddrw bash -se -- CHADDRT /absolute/path/to/delivery.zip <<'IMPORT'
set -a
source /etc/swiss-address/runtime.env
set +a
export PATH=/opt/swiss-address/current/bin:/opt/ibm/db2/V12.1/bin:/usr/bin:/bin
swiss-address import "$1" --archive "$2" --work-parent /var/lib/swiss-address/imports
IMPORT
```

The Rust stage streams the verified directory into nine private UTF-8 Db2 DEL files. Each row starts with its original record number. Nonempty values are quoted and embedded quotes are doubled. Unquoted empty fields represent missing optional values. The archive and expanded member digests, record counts, edition observations and individual DEL digests appear in the manifest after all input checks and flushes succeed. The expanded staging budget is 2 GiB.

The importer uses verified source metadata to allocate an attempt or identify an already published digest. It records the local archive's escaped basename and the verified archive/member byte lengths on each new attempt. It verifies every DEL digest and count while adding the attempt ID, then imports in online mode with logged 5,000-row commits, allowing readers to access the published edition. Every utility summary must agree with the input count and report zero skips, updates and rejections. IBM's start, completion and commit status codes are expected. If IMPORT reports SQL27981W, a separate catalog query must confirm exactly one normal partition with ID and sequence zero. Both the warning and the independent catalog result remain in the private logs. Other warnings fail the attempt. After a new load, the importer refreshes optimizer statistics on the nine staging tables through the fixed table-owner command. Failure leaves the previous publication available and records `stats.log` in the run. Db2 validates the complete candidate and changes the published pointer in a separate transaction. A retry of the published edition prints its existing attempt ID. Keep each run directory private. Utility messages may contain source field values. Successful runs keep the receipt, manifests and logs and remove derived DEL files.

For a terminated importer with a recorded attempt ID, run recovery with the same account and environment. The run lock prevents recovery while the importer is active. Recovery checks the database state and marks an interrupted staging attempt failed. A confirmed publication remains available. Retry the original ZIP using the first command.

```bash
swiss-address import CHADDRT --recover /absolute/path/to/import-run
```

If interruption occurred before writing the receipt, reconcile the database attempt by its archive digest with the migration owner. Database staging rows are attempt-scoped. Inspect private logs and retain the failed attempt for diagnosis. The recovery command does not remove rows. [IBM IMPORT command](https://www.ibm.com/docs/en/db2/12.1.x?topic=commands-import) · [IBM DEL input types](https://www.ibm.com/docs/en/db2/12.1.x?topic=format-del-data-type-descriptions)

Under `chaddrw` with the same environment, `python3 -B /opt/swiss-address/current/ingest/test_interruption.py --work-parent /var/lib/swiss-address/imports` runs the non-production crash test. It starts an ineligible synthetic delivery on CHADDRT, stops only that importer after its first commit, invokes receipt recovery and checks the previous publication and retained diagnostic state.


For an independent read-only check after publication, stage the unchanged ZIP into a fresh private directory and compare every source field's UTF-8 byte total and NULL count with Db2. The check resolves the attempt by the verified archive digest. The tag is implicit in each table. This check supplements the per-file digest and utility counts.

```bash
swiss-address stage /absolute/path/to/delivery.zip /var/lib/swiss-address/imports/edition-check
python3 -B /opt/swiss-address/current/ingest/verify_edition.py CHADDRT \
    /var/lib/swiss-address/imports/edition-check --dictionary /opt/swiss-address/current/share/dictionary.tsv
```

For another project database, set `SWISS_ADDRESS_ADMIN_DATABASE` to its uppercase database name and pass the same name to the verifier. It checks CURRENT SERVER and the writer identity before reading the edition.
