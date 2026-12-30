# Import and manage a delivery

## Obtain the original ZIP

On the administrator's workstation, sign in to the authorized [Swiss Post service](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info). Select the complete **Street directory with sorting data**. Keep the original ZIP and record its acquisition date and SHA-256 privately. Use the effective date from the source header. The filename identifies the delivery. Keep licensed data out of Git, the Nix store and public logs.

## First import or update

Choose the writer for your deployment. Use a complete delivery for each update. Record the previous digest and [test recovery](maintenance.md) before replacing a published edition.

| Writer | Inspection, import and verification |
| --- | --- |
| Standalone SQLite | [Use your local state directory](portable.md#start-with-sqlite) |
| SQLite or local PostgreSQL on NixOS | [Stage the ZIP and run the import job](portable-operations.md#update-a-delivery) |
| Existing PostgreSQL server | [Use the owner profile](postgres-remote.md#4-publish-the-first-edition) |
| Existing Db2 server | [Coordinate with the local writer and verifier](database-administration.md#import-and-publish) |
| Rocky Linux RC1 | [Use the native Rocky tools](rocky-vm.md#import-and-verify-a-delivery) |
| Standalone Db2 guest | [Transfer the ZIP](#transfer-to-the-standalone-db2-guest) |

If the outcome is uncertain, **stop before retrying**. Follow [SQLite or PostgreSQL recovery](portable-operations.md#recover-an-interrupted-import) or [Db2 reconciliation](database-administration.md#import-and-publish).

## Transfer to the standalone Db2 guest

1. Confirm the destination is the [prepared standalone guest](../../examples/greenfield/README.md) and the delivery has been approved.
2. In **workstation Bash** as the authorized operator, send each delivery to a fresh private directory over key-authenticated SSH. Verify the guest host key first. Keep the printed guest path and SHA-256 for step 3.

    ```bash
    set -euo pipefail
    read -rp 'Absolute path to the original sorting ZIP: ' archive
    read -rp 'Verified guest SSH destination: ' guest
    [[ $archive == /* && -f $archive && $archive == *.zip ]]
    sha256sum -- "$archive"
    incoming=$(ssh -o StrictHostKeyChecking=yes "$guest" 'umask 077; mktemp -d "$HOME/swiss-incoming.XXXXXXXX"')
    scp -o StrictHostKeyChecking=yes -- "$archive" "$guest:$incoming/"
    printf 'Guest source path: %s/%s\n' "$incoming" "${archive##*/}"
    ```

3. In **guest root Bash**, install a verified copy in the standalone incoming directory. These commands publish a complete file under its original basename. Repeating an identical delivery is safe. A different file with the same name stops with an error and preserves both originals. For such a collision, keep the new delivery in its private transfer directory and resolve the publisher's delivery identity before import.

    ```bash
    (
        set -euo pipefail
        read -rp 'Absolute guest source path from step 2: ' source
        read -rp 'Expected lowercase SHA-256 from the workstation: ' digest
        [[ $source == /* && -f $source && ! -L $source && $source == *.zip ]]
        [[ $digest =~ ^[0-9a-f]{64}$ ]]
        directory=/srv/postdata/incoming
        target=$directory/${source##*/}
        temp=$(mktemp "$directory/.delivery.XXXXXXXX")
        trap 'rm -f -- "$temp"' EXIT
        install -o root -g 24002 -m 0440 -- "$source" "$temp"
        if ! printf '%s  %s\n' "$digest" "$temp" | sha256sum --check --status; then
            printf 'Transferred ZIP checksum differs from the workstation digest.\n' >&2
            exit 1
        fi
        if ! ln -T -- "$temp" "$target"; then
            if [[ ! -f $target || -L $target ]] || ! cmp --silent -- "$temp" "$target"; then
                printf 'Cannot stage this delivery at %s. Existing contents were preserved.\n' "$target" >&2
                exit 1
            fi
        fi
        printf 'Verified %s at %s\n' "$digest" "$target"
    )
    ```

    Continue with the [archive inspection and publication commands](../../examples/greenfield/README.md#import-or-update-a-dataset). Check the header date and all nine record counts. Stop before publication for a future-dated edition or unexpected delivery.

4. Verify readiness and edition after import. Compare the returned ID to the ZIP digest. Run a search using a postcode in your edition, then pass one returned complete address to `swiss-address validate`. Keep addresses and logs private. Repeating an import of identical published bytes returns the existing attempt.
5. For updates, repeat the same checks on the newer complete delivery. A publication selects one validated snapshot. Existing clients with an obsolete version pin should restart selection using the current edition.

## Interruption and rollback

For the standalone Db2 guest, in root Bash inspect `postdata-role chaddrm swiss-address dataset list POSTDATA`. Keep the original ZIP, receipt, private work directory and the last active digest. Fence other writers and have the DBA confirm the absence of surviving utility and writer activity across hosts. Reconcile the database, attempt, staged manifest, lease and publication events before using the exact reported **container** work path for recovery. Retry only after confirming the previous outcome. If the receipt is missing, stop and reconcile the attempt with the DBA before retrying. The [standalone guide](../../examples/greenfield/README.md#import-or-update-a-dataset) includes both recovery and guarded activation commands. Use the owner role for activation. A digest-only check misses a change away and back. Also supply the inspected generation for guarded changes. After a restore, [discard pending plans](database-administration.md#reconcile-plans-after-restoration) even if both values match. [Retention and dry-run pruning](../product.md#edition-management)

## Independent comparison boundary

For a **new** Db2 attempt on 009 or 010 the writer stages the ZIP, records the receipt, obtains the bulk lease and runs native Db2 IMPORT and statistics. The previous selection remains current throughout loading and comparison. Keep the original ZIP readable and unchanged until completion. Budget for the stage, native utility files and a private temporary copy of the ZIP and receipt during handoff.

The fixed CHADDRV process receives bounded bytes. It revalidates the archive and regenerated staging manifest, then independently splits the original CP1252 member without consulting staged DEL rows. It compares nine ordered streams including source position, field boundaries, UTF-8 bytes and SQL NULL. The database holds shared raw-table locks across comparison and publication. It accepts a successful attestation only through the verifier routine, checks admission and provenance, and commits evidence, validation, the selection event and generation together. A post-insert check also rejects a write queued before the attempt closed.

CHADDRV is trusted for the external comparison. Db2 cannot authenticate the source publisher or decide whether this delivery was approved. Verify the original digest against the authorized delivery independently. A replay of the same retained edition returns the existing attempt without selecting it again. Older editions lack 009 evidence. Explicit rollback to a retained historical edition does not verify it retroactively.

On any uncertain outcome keep the run private, fence other writers and confirm that utilities **and the verifier** have stopped across all hosts. Follow [reconciliation](database-administration.md#import-and-publish) on a new connection. Never use the writer’s work lock, a timing log, an old receipt or a successful post-publication sample as permission to publish. Keep the [independent audit of a published edition](../reviews/database-integrity-triage.md#import-recovery-and-compatibility) separate from the mandatory in-transaction gate.
