# Import and manage a delivery

1. On the administrator's workstation, sign in to the authorized [Swiss Post service](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info). Select the complete **Street directory with sorting data**. Keep the original ZIP and record its acquisition date and SHA-256 privately. Filename dates identify deliveries; read the effective date from the source header.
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

In guest root Bash, inspect `postdata-role chaddrm swiss-address dataset list POSTDATA`. Keep the original ZIP, receipt, private work directory and the last active digest. Use the writer recovery command with the exact reported **container** work path, then retry the original ZIP. If the receipt is missing, stop and reconcile the attempt with the DBA before retrying. The [standalone guide](../../examples/greenfield/README.md#import-or-update-a-dataset) includes both recovery and guarded activation commands. Use the owner role for activation. The expected-active guard prevents changing a selection that another operator has already updated. [Retention and dry-run pruning](../product.md#edition-management)
