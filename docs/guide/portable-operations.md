# Operate SQLite and PostgreSQL

Use these procedures with [SQLite](sqlite.md), [local PostgreSQL](postgres.md) or [a remote PostgreSQL reader](postgres-remote.md). For Db2, use [Db2 administration](database-administration.md) and its separate [restore procedure](operations.md#back-up-transfer-and-restore).

## Update a delivery

Use this procedure for the **first import and subsequent updates** on a local NixOS installation. Run in Bash with sudo on the writer host. Complete migration first. Stop other publishers, keep the previous ZIP and make a [tested backup](#back-up-and-restore) before an update.

### 1. Check the source

Obtain the complete [Swiss Post sorting ZIP](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info). Keep it on private storage outside the Nix store and Git. Allow space for retained editions, the new rows, WAL and backups.

```bash
read -rp 'Absolute path to the authorized ZIP: ' archive
swiss-address inspect-archive "$archive"
```

Compare the effective date, nine counts and SHA-256 with the authorized delivery. **Stop for a future date or mismatch.** Import immediately publishes a valid newer edition. Save the current edition digest if one exists.

### 2. Replace the input atomically

Use `swiss-address` for SQLite or `swiss-address-owner` for local PostgreSQL. Reserve `/srv/swiss-address` for this deployment. The following block verifies the private copy before renaming it on the same filesystem. On failure, stop and inspect any leftover staging file privately.

```bash
(
    set -euo pipefail
    read -rp 'Writer group: ' writer
    case "$writer" in
        swiss-address|swiss-address-owner) ;;
        *) exit 1 ;;
    esac
    read -rp 'Approved lowercase SHA-256: ' digest
    [[ $digest =~ ^[a-f0-9]{64}$ ]]
    dir=/srv/swiss-address
    sudo install -d -o root -g "$writer" -m0750 "$dir"
    stage=$(sudo mktemp "$dir/.delivery.XXXXXXXX")
    sudo install -o root -g "$writer" -m0640 -- "$archive" "$stage"
    printf '%s  %s\n' "$digest" "$stage" | sudo sha256sum --check --strict -
    sudo mv -T -- "$stage" "$dir/delivery.zip"
)
```

Require `OK` and a successful exit before continuing. If you set `services.swiss-address.importer.expectedSha256`, update it and activate the reviewed generation first. That option puts the digest in the Nix store. For confidential digests omit it and use the private comparison above.

### 3. Start the job and check the API

```bash
sudo systemctl start swiss-address-import
systemctl show swiss-address-import -p Result
```

Expect `Result=success`. The manual maintenance jobs have a four-hour start timeout. A rebuild or reboot does not request another migration or import.

On the **reader host** run

```bash
swiss-address health
swiss-address edition
swiss-address search --postcode 8406
```

Require `published=true`, the intended edition digest and a successful query. [Validate a known address](../cli.md#query-an-api). A replay checks an existing edition without reactivating it.

For standalone CLI deployments, repeat the [SQLite import](portable.md#start-with-sqlite) from the original state directory or [PostgreSQL publication](postgres-remote.md#4-publish-the-first-edition) with the owner profile. Keep the existing database.

## Recover an interrupted import

1. Stop competing jobs. On NixOS inspect `sudo journalctl -u swiss-address-import -b` privately. For a direct CLI import check stderr. Check disk space, input and database permissions, lock waits and timeouts.
2. Read the current edition and [catalogue](#activate-retire-and-recover) on a fresh connection. A lost connection can leave the commit outcome unclear.
3. Correct the cause and retry with the **same archive bytes and filename**. A replay verifies the retained source and stored receipts. No Db2 recovery directory is required.
4. Compare the active digest, generation and verification result with the intended outcome. Stop if they disagree. A later publication may already have replaced the selection.

SQLite supports concurrent WAL readers and one writer. Long reads can delay checkpoints. Keep FULL synchronous writes and automatic checkpoints. Never remove journal files or copy a live database file directly. PostgreSQL uses snapshot reads and serializes cooperating publishers.

## Activate, retire and recover

Use Bash on the writer host. For standalone SQLite set `config=reader.toml` in the original state directory. For remote PostgreSQL use `config=owner.toml` on the maintenance host.

For either **local NixOS example** use the corresponding writer account. Start a shell with `sudo -u swiss-address bash` for SQLite or `sudo -u swiss-address-owner bash` for PostgreSQL. Run this block only for the default paths and names.

```bash
umask 077
config=$(mktemp)
case "$(id -un)" in
    swiss-address)
        printf '%s\n' 'backend = "sqlite"' \
            'sqlite_path = "/var/lib/swiss-address/directory.db"' > "$config" ;;
    swiss-address-owner)
        printf '%s\n' 'backend = "postgres"' 'postgres_host = "/run/postgresql"' \
            'database = "swiss-address-owner"' 'reader = "swiss-address-owner"' > "$config" ;;
    *) exit 1 ;;
esac
swiss-address doctor --config "$config"
```

Check the selected database and run

```bash
swiss-address dataset list --config "$config"
```

If `more` is true, [page through the catalogue](../cli.md#guard-edition-changes) with `--after` and the last attempt ID. Start over if the generation changes. Inspect the current digest, generation and retained target. For a rollback select an earlier retained edition. Always take both guards from a fresh catalogue, including after restore.

```bash
read -rp 'Current digest: ' current
read -rp 'Selection generation: ' generation
read -rp 'Retained target digest: ' target
swiss-address dataset verify "$target" --config "$config" &&
    swiss-address dataset activate "$target" --config "$config" \
        --expect-active "$current" --expect-generation "$generation"
swiss-address dataset list --config "$config"
```

Confirm the target is active and the generation advanced. A rollback does not let you automatically import a delivery older than the newest known edition.

**Retirement is permanent.** It removes the edition's source rows, retains its receipt and prevents reimport of that digest. The current and immediately preceding selections are protected. Preview with `swiss-address dataset prune "$target" --config "$config"` using a separately chosen retirement target. Only after approval and a new catalogue check append `--apply --expect-active "$current" --expect-generation "$generation"` with fresh values.

After the local NixOS checks, remove only the temporary file created by `mktemp` and exit the writer shell.

## Upgrade a development installation

1. Stop writers. Back up and test restoration first. Keep the matching application pin, configuration and original archives.
2. Check the source schema. This candidate uses schema 003. Empty experimental 001 and 002 databases can upgrade. If either contains editions, migration refuses to infer provenance from mutable metadata. Preserve that database and reimport the original ZIPs in chronological order into a new target. Use the same approach when changing engines.
3. Run `sudo systemctl start swiss-address-migrate` on the local NixOS writer, or `swiss-address migrate --config "$config"` with the new CLI and owner profile. The local PostgreSQL module refreshes grants. For existing servers [reapply reader privileges](postgres-remote.md#3-grant-read-access).
4. Verify the catalogue, edition and reader queries before switching traffic.

A NixOS generation rollback changes software only. A downgrade may require restoring a compatible database alongside its original software. The released Db2 versions never used the portable schemas.

## Back up and restore

Use a clean shell without `SWISS_ADDRESS_*` or PostgreSQL connection overrides. Environment variables can redirect a command even with `--config`. Restrict the backup directory and files. Encrypt transfers and off-host copies. Record checksums separately and verify them before restoration. Retain the original ZIP, application revision, catalogue, ledger hashes and known query results. Use fresh paths and an isolated restore target. **Never overwrite the running store.**

### Restore SQLite

**Before starting**, clear `SWISS_ADDRESS_*` overrides and confirm a separate restore path. Keep the live file intact.

As the file owner, enter the private database directory in Bash. For the default NixOS installation use `sudo -u swiss-address bash` and `cd /var/lib/swiss-address`. Install the SQLite CLI first. The online backup API includes committed WAL changes.

```bash
(
    set -eu
    umask 077
    test ! -e private.backup
    test ! -L private.backup
    sqlite3 -readonly directory.db '.backup private.backup'
    sha256sum private.backup
)
```

Save the digest independently. **To restore an existing backup**, start here in a new private directory with the verified software and a copy named `private.backup`. Check the digest against your trusted record.

```bash
(
    set -eu
    umask 077
    read -rp 'Trusted backup SHA-256: ' digest
    [[ $digest =~ ^[0-9a-f]{64}$ ]]
    printf '%s  private.backup\n' "$digest" | sha256sum --check --strict -
    for file in restored.db restored.toml; do
        test ! -e "$file"
        test ! -L "$file"
    done
    sqlite3 restored.db '.restore private.backup'
    sqlite3 -readonly restored.db 'PRAGMA integrity_check; PRAGMA foreign_key_check;'
    printf 'backend = "sqlite"\nsqlite_path = "%s/restored.db"\n' "$PWD" > restored.toml
)
```

Require one `ok` and no foreign-key rows. Keep `restored.toml` for [verification](#verify-recovery).

### Restore PostgreSQL

**Before starting**, use a shell without `PG*` connection settings or `SWISS_ADDRESS_*` overrides. Check `psql -X -d postgres -c '\conninfo'` against the intended cluster before each phase.

Use matching PostgreSQL client tools and a protected connection profile. The commands below run in Bash as a database administrator using local peer authentication, the [local example's names](postgres.md) and a private working directory. Create the same roles separately if restoring on another cluster.

A database dump omits database-level permissions. Only restore a trusted dump. Save its digest independently. Keep other clients disconnected throughout recovery.

```bash
(
    set -eu
    umask 077
    test ! -e directory.dump
    test ! -L directory.dump
    pg_dump -Fc -d swiss-address-owner -f directory.dump
    sha256sum directory.dump
)
```

**To restore an existing dump**, start here with a private copy named `directory.dump`, the trusted digest and an unused database name. For remote servers adapt the connection profile, database and role names.

```bash
(
    set -euo pipefail
    read -rp 'Trusted dump SHA-256: ' digest
    [[ $digest =~ ^[0-9a-f]{64}$ ]]
    printf '%s  directory.dump\n' "$digest" | sha256sum --check --strict -
    psql -X -v ON_ERROR_STOP=1 -d postgres <<'SQL'
CREATE DATABASE "swiss-address-restore" WITH OWNER "swiss-address-owner"
    TEMPLATE template0 ENCODING 'UTF8' LOCALE_PROVIDER libc
    LOCALE 'C.UTF-8' ALLOW_CONNECTIONS false;
REVOKE ALL ON DATABASE "swiss-address-restore" FROM PUBLIC;
ALTER DATABASE "swiss-address-restore" ALLOW_CONNECTIONS true;
SQL
    pg_restore --exit-on-error --single-transaction -d swiss-address-restore directory.dump
    psql -X -v ON_ERROR_STOP=1 -d postgres \
        -c 'GRANT CONNECT ON DATABASE "swiss-address-restore" TO "swiss-address";'
)
```

As the owner, create a private `restored.toml` pointing only to the recovered database.

```toml
backend = "postgres"
postgres_host = "/run/postgresql"
database = "swiss-address-restore"
reader = "swiss-address-owner"
```

Confirm an unrelated login cannot connect and the reader cannot write rows.

### Verify recovery

Confirm the target and clear `SWISS_ADDRESS_*` overrides first. Use the backed-up software revision and the restored owner configuration. Compare the migration ledger, selected digest, generation, provenance, nine counts and routing observations with the saved records. Check [every catalogue page](../cli.md#guard-edition-changes) under a stable generation. Verify each retained published digest.

```bash
swiss-address migrate --config restored.toml
swiss-address dataset list --config restored.toml
read -rp 'Retained digest to verify: ' digest
swiss-address dataset verify "$digest" --config restored.toml
```

For PostgreSQL, make a separate copy of the restored profile with `reader = "swiss-address"` and use that login for the API. In the reader’s directory run `swiss-address serve --config restored.toml --listen 127.0.0.1:18787` with the reader profile. Query `swiss-address edition --url http://127.0.0.1:18787/api/v1`, then compare known searches and validations at the same URL before resuming service.
