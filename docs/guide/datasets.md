# Import and manage a delivery

1. On the administrator's workstation, sign in to the authorized [Swiss Post service](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info). Select the complete **Street directory with sorting data**. Keep the original ZIP and record its acquisition date and SHA-256 privately. Filename dates identify deliveries; read the effective date from the source header.
2. From workstation Bash, transfer a separate copy over authenticated SSH. Enter your authorized source path and verified guest login. Use a private directory in your own guest home.

    ```bash
    read -rp 'Path to the original sorting ZIP: ' archive
    read -rp 'Verified SSH destination: ' guest
    sha256sum "$archive"
    ssh -o StrictHostKeyChecking=yes "$guest" 'umask 077; mkdir -p ~/swiss-incoming; chmod 700 ~/swiss-incoming'
    scp -o StrictHostKeyChecking=yes "$archive" "$guest:swiss-incoming/"
    ```

3. In guest Bash as the receiving administrator, copy the ZIP to the root-managed incoming directory. Run the guest installation's [inspection and publication commands](../../examples/greenfield/README.md#import-or-update-a-dataset) as root. Compare both checksums, the header date and all nine record counts. Stop before publication for a future-dated edition or an unexpected delivery.

    ```bash
    read -rp 'Original ZIP basename: ' name
    [[ "$name" == *.zip && "$name" != */* ]] || exit 1
    sudo install -o root -g 24002 -m 0440 -- "$HOME/swiss-incoming/$name" "/srv/postdata/incoming/$name"
    ```

4. Verify readiness and edition after import. Compare the returned ID to the ZIP digest. Run a search using a postcode in your edition, then pass one returned complete address to `swiss-address validate`. Keep addresses and logs private. Repeating an import of identical published bytes returns the existing attempt.
5. For updates, repeat the same checks on the newer complete delivery. A publication selects one validated snapshot. Existing clients with an obsolete version pin should restart selection using the current edition.

## Interruption and rollback

In guest root Bash, inspect `postdata-role chaddrm swiss-address dataset list POSTDATA`. Keep the original ZIP, receipt, private work directory and the last active digest. Use the writer recovery command with the exact reported **container** work path, then retry the original ZIP. If the receipt is missing, stop and reconcile the attempt with the DBA before retrying. The [standalone guide](../../examples/greenfield/README.md#import-or-update-a-dataset) includes both recovery and guarded activation commands. Use the owner role for activation. The expected-active guard prevents changing a selection that another operator has already updated. [Retention and dry-run pruning](../product.md#edition-management)
