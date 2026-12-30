# Run SQLite or PostgreSQL

This guide applies to the development checkout. The published 0.2.1 and 0.3.0-rc.1 packages support Db2 only. Use x86_64 Linux with Nix flakes, an authorized **Street directory with sorting data** ZIP and private local storage. Keep the archive, databases, logs, credentials and backups outside the repository and Nix store.

| Choose | Runtime and administration | Concurrent use |
| --- | --- | --- |
| SQLite | One local file, no server. The API opens the file read-only. The NixOS importer and service share a protected OS identity. | One writer, concurrent WAL readers. Use local storage with reliable locking. |
| PostgreSQL | Dedicated UTF8 database with libc C.UTF-8 collation and character classification. Separate reader and owner. | Concurrent snapshot reads and one cooperating publisher. Local peer authentication or certificate-verified TCP. |
| [Db2](first-address.md) | Existing schema 010, entitled IBM client and separate owner, writer, verifier and reader. | Publication locks and deadlines can cause a bounded [read outage](../api.md#search-during-publication). |

All three use HTTP v1, complete snapshots, guarded activation and protected retirement. The open-source variants require no IBM installation or Docker. Keep the API on loopback or behind an authenticating proxy. Anyone who can connect can query it. HTTPS protects transport. Apply authorization separately and disable query-string logging. [Network examples](examples.md#network-boundaries)

## Start with SQLite

From a checkout of the reviewed development revision, enter a shell with the CLI. Work in a new directory on a private local filesystem. For a persistent installation use `nix profile add .#swiss-address-sqlite` instead of the temporary shell.

```bash
nix shell .#swiss-address-sqlite
umask 077
state=$(mktemp -d "$HOME/swiss-address.XXXXXXXX")
cd "$state"
printf 'backend = "sqlite"\nsqlite_path = "%s/directory.db"\n' "$PWD" > reader.toml
swiss-address config check --config reader.toml
swiss-address migrate --config reader.toml
swiss-address doctor --config reader.toml
read -rp 'Absolute path to your authorized sorting ZIP: ' archive
swiss-address inspect-archive "$archive"
```

Compare the reported SHA-256, header date and record counts with the approved delivery. Stop if the edition is unexpected, incomplete or not yet effective. Import immediately publishes a valid newer edition. Inspection alone cannot establish publisher identity.

```bash
read -rp 'Approved lowercase archive SHA-256: ' digest
swiss-address import --config reader.toml --archive "$archive" --expected-sha256 "$digest"
swiss-address dataset list --config reader.toml
swiss-address dataset verify "$digest" --config reader.toml
swiss-address serve --config reader.toml --demo
```

Open [the local demo](http://127.0.0.1:8786/) or use the same CLI in a second terminal. Check the active digest. Use an address from your edition to test a positive match. The example asks for a validation result without assuming the address exists.

```bash
swiss-address health
swiss-address edition
swiss-address search --postcode 8406
swiss-address validate --postcode 8406 --locality Winterthur --street Beispielweg --house 1
```

The service creates no database at startup. A missing or incompatible store gives HTTP 503 on readiness. After migration and before first import, readiness has `published=false`. SQLite expects an absolute path with no symlink components, a single-link private file and a parent directory without group or world write access. Keep its directory mode 0700. WAL uses adjacent shared memory and journal files. The API needs directory access to coordinate readers. It uses read-only SQLite flags, while its OS identity can modify the file. Choose PostgreSQL for separate database privileges.

## Deploy on NixOS

Pin the reviewed development revision in the host flake and commit its lockfile. This example pins the reviewed implementation. For release qualification use the exact candidate commit recorded in the [acceptance record](../reviews/final-acceptance.md).

```nix
inputs.swiss-address.url = "github:joel-furrer/swiss-address/8c23e33a69a5e26037e92100aa39ac800831cf83";
```

Pass `specialArgs = { inherit inputs; };` to `nixosSystem`. Include **one** complete module in the host's modules list. The examples import the public SwissAddress module themselves.

| Module expression | Purpose |
| --- | --- |
| `(inputs.swiss-address + "/examples/nixos/sqlite.nix")` | [Embedded file, manual migration and import](../../examples/nixos/sqlite.nix) |
| `(inputs.swiss-address + "/examples/nixos/postgres.nix")` | [Fresh local PostgreSQL, peer authentication and restricted grants](../../examples/nixos/postgres.nix) |
| `(inputs.swiss-address + "/examples/nixos/postgres-remote.nix")` | [Existing PostgreSQL reader with runtime credential](../../examples/nixos/postgres-remote.nix). Adapt the endpoint and secret path first. |

The local PostgreSQL example assumes a fresh cluster and unused role and database names. The initdb flags affect new clusters only. Keep existing clusters intact. For a dedicated writer host disable `services.swiss-address.enable` in a copy of the example and keep the explicit administration units. For a browser deployment set `services.swiss-address.settings.demo = true;`. Headless is the default. The module opens no firewall ports.

Activate the reviewed host generation. For either local example, make the approved ZIP available at `/srv/swiss-address/delivery.zip` with a protected parent and read access for the writer. Use group `swiss-address` for SQLite or `swiss-address-owner` for local PostgreSQL. A root-owned directory mode 0750 and file mode 0640 suffice. For a public checksum set `services.swiss-address.importer.expectedSha256` to the approved digest. It enters the Nix store. For a confidential digest, verify the file privately before installing it in the root-controlled directory and omit that option. Run the following after checking the delivery.

```bash
sudo systemctl start swiss-address-migrate
sudo systemctl start swiss-address-import
systemctl show swiss-address-import -p Result
curl -fsS http://127.0.0.1:8786/api/v1/ready
curl -fsS http://127.0.0.1:8786/api/v1/edition
```

Rebuilds and reboots do not request another migration or import. When updating data, install the next reviewed ZIP by atomic rename, update the expected digest, activate the new configuration and start the import unit explicitly.

## Use an existing PostgreSQL server

Reserve a dedicated database and schema. Use PostgreSQL 17 or 18 with UTF8 encoding and libc C.UTF-8 locale for both sorting and case conversion. Give the maintenance login ownership in this database only. For a local socket set `postgres_host = "/run/postgresql"` and configure peer authentication. For TCP supply the certificate-matching host and a private password file. The client checks the system trust roots and the server name. There is no plaintext fallback for TCP.

```toml
backend = "postgres"
postgres_host = "db.internal.example.ch"
postgres_port = 5432
database = "swiss_address"
reader = "swiss_address_reader"
password_file = "/run/secrets/swiss-address-reader"
```

For administration use a separate protected file with the same endpoint and database, `reader` set to the maintenance login and its own password file. This field identifies the current connection user. Keep reader and maintenance credentials separate. Disable ambient `SWISS_ADDRESS_*` overrides when switching targets. Run `migrate --config owner.toml` before granting the API login access. Apply the restricted grants in the [local example](../../examples/nixos/postgres.nix) with your database and role names. Remove any obsolete grants from older deployments. The importer refreshes statistics on the nine source tables. Run the same import, verify and serve commands as for SQLite with the appropriate file. Allow time for maintenance and supervise standalone commands with a wall-clock deadline. The NixOS administration units have a four-hour start limit.

## Upgrade a development installation

This revision uses portable schema 003. Back up first. Stop writers, apply `migrate` with the new executable, reapply the PostgreSQL reader grants and check the new reader before accepting traffic. The local module performs the grants after migration. Do not assign a PostgreSQL default role that changes the effective login. Review inherited privileges as well as direct grants.

Empty experimental schemas 001 and 002 can be upgraded. If either contains editions, the command refuses to infer publication receipts from mutable metadata. Leave that database intact. Initialize a fresh target, reimport the original ZIPs in order, verify the result and switch readers. Keep the previous software and store together for fallback. The published Db2 versions never used those formats.

## Activate, retire and recover

Use `dataset list --config owner.toml` to inspect the current digest, generation and retained editions. Replace `owner.toml` with the SQLite settings for an embedded installation. Review all three values before activation.

```bash
read -rp 'Current digest: ' current
read -rp 'Selection generation: ' generation
read -rp 'Retained target digest: ' target
swiss-address dataset verify "$target" --config owner.toml
swiss-address dataset activate "$target" --config owner.toml \
    --expect-active "$current" --expect-generation "$generation"
swiss-address dataset list --config owner.toml
```

Reactivation uses the same command with a fresh guard. A rollback does not allow a new automatic import older than the newest known edition. Inspect retirement eligibility with `dataset prune SHA256 --config owner.toml`. Applying requires `--apply --expect-active CURRENT`. Always add `--expect-generation NUMBER` from a fresh catalogue. Retirement permanently removes source rows, keeps the receipt and prevents reimport of that digest. Current and immediately preceding selections are protected.

After a failed or killed import inspect stderr or the unit journal, readiness and the catalogue. Resolve disk pressure, permissions, timeouts or input errors first. Retry with identical bytes after an uncertain commit. A successful replay verifies the source and stored receipts without reactivating an old edition. No Db2 recovery directory is involved. Long readers can delay SQLite checkpoints. Budget storage for retained editions, new rows, WAL and backups. Use FULL synchronous writes and SQLite's automatic checkpoints. Avoid network filesystems and live file copies.

## Back up and restore

Restrict backup files and their parent directory. Encrypt transfers and off-host copies. Test on an isolated host before replacing service state. Retain the original ZIP and the application revision alongside the backup inventory. Never overwrite a running store.

For SQLite, enter the private directory as the database owner. Use the SQLite online backup API via the shell. Supply fresh destinations. The restored file must have its own configuration.

```bash
(
set -eu
umask 077
for path in private.backup restored.db restored.toml; do
    test ! -e "$path"
    test ! -L "$path"
done
sqlite3 -readonly directory.db ".backup private.backup"
sqlite3 restored.db ".restore private.backup"
sqlite3 -readonly restored.db 'PRAGMA integrity_check; PRAGMA foreign_key_check;'
printf 'backend = "sqlite"\nsqlite_path = "%s/restored.db"\n' "$PWD" > restored.toml
)
```

Expect one `ok` and no foreign-key rows. For PostgreSQL use the server's matching client tools and a protected connection profile. Create the target roles separately. Keep other connections blocked during setup. A single-database dump omits database-level permissions. Reapply them explicitly and confirm that unrelated users cannot connect. Under the database administrator's control, restore to a fresh isolated database with the same encoding and locale. The commands below assume peer authentication and the example role names.

```bash
(
set -eu
umask 077
test ! -e directory.dump
test ! -L directory.dump
pg_dump -Fc -d swiss-address-owner -f directory.dump
createdb -T template0 -E UTF8 --locale=C.UTF-8 -O swiss-address-owner swiss-address-restore
psql -X -v ON_ERROR_STOP=1 -d postgres <<'SQL'
REVOKE ALL ON DATABASE "swiss-address-restore" FROM PUBLIC;
GRANT CONNECT ON DATABASE "swiss-address-restore" TO "swiss-address";
SQL
pg_restore --exit-on-error --single-transaction -d swiss-address-restore directory.dump
)
```

Point a separate `restored.toml` at that target. Run `swiss-address migrate --config restored.toml` with the backed-up application build. Compare the catalogue, migration hashes and route counts with the original. Run `dataset verify` for each retained digest, check known searches and validations using an isolated listener and verify reader permissions. A NixOS rollback changes software only. Restore the corresponding compatible database when downgrading. To switch engines, import the authorized originals in chronological order and verify the new service before redirecting clients.
