# Backup, restore and upgrades

Match the recovery method to the artifact you actually have. Use an isolated destination with its own storage and credentials. Preserve the original backup, its checksum and the application revision.

## Choose a restore procedure

| Backup | Restore destination and procedure |
| --- | --- |
| SQLite online backup | [Restore a separate SQLite file](portable-operations.md#restore-sqlite). A copy of the live main file can miss committed WAL data. |
| PostgreSQL custom dump | [Restore a fresh PostgreSQL database](portable-operations.md#restore-postgresql). Check roles and database permissions separately. |
| Db2 verified set with `VERIFIED`, `source.snapshot` and `SHA256SUMS` | [Restore the complete backup set](database-administration.md#offline-backup-and-isolated-restore) into a fresh, empty instance. |
| Rocky Linux RC1 native backup | [Restore to separate storage](rocky-vm.md#restore-to-separate-storage-on-a-shared-instance) with the matching Rocky tools and a fresh alias. |
| Db2 standalone image ending in `.001` with a separately retained SHA-256 | [Transfer and restore the image](operations.md#back-up-transfer-and-restore). Use the separate rehearsal alias. |

**Stop on a checksum mismatch.** Restrict backup access, encrypt transfers and off-host copies, and keep test readers away from live traffic.

## Verify the recovered service

1. Compare migration versions and hashes, active digest, selection generation, retained editions, provenance and counts for all nine record types.
2. Run the backend's verification procedure. Check [readiness, a known search and validation](../api.md) through the recovered reader. Include a known miss. Confirm unauthorized access still fails.
3. Check the original remained intact. Reconcile pending operations and discard old activation plans. Review [Db2 recovery controls](security-and-recovery.md#cancellation-and-reconciliation) before allowing traffic.

## Upgrade SwissAddress

Take a verified backup first. Drain writers and scheduled jobs, record the installed revision and keep compatible executables and configuration.

- [SQLite and PostgreSQL schema upgrades](portable-operations.md#upgrade-a-development-installation) cover existing development installations.
- [Db2 schema cutover](database-administration.md#check-the-010-cutover) covers the application ledger. An [IBM server upgrade](security-and-recovery.md#restored-instance-upgrade-prerequisite) requires a separate rehearsal on restored state.

A NixOS rollback switches software. It leaves application data and the database schema in place. To undo a selection, use [guarded activation](portable-operations.md#activate-retire-and-recover) or [Db2 edition management](../product.md#edition-management). To undo an incompatible migration, recover a matching database backup before restarting the old software.
