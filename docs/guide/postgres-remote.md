# Connect to an existing PostgreSQL server

Use a separate NixOS API host with a dedicated reader login. TCP connections require a trusted certificate for the configured hostname. SwissAddress does not fall back to plaintext.

**Development only.** Arrange PostgreSQL 17 or 18, an x86_64 Linux maintenance host with Nix flakes and a NixOS reader. Allow only authorized clients through the database firewall and `hostssl` rules. Install the issuing CA in both hosts' system trust stores.

If the DBA already migrated, granted access and published a verified edition, [connect the reader](#connect-the-reader) directly.

## Prepare the database

Use a new, dedicated database on the existing cluster. These steps assume a DBA with local peer access as `postgres`. Replace the example DNS name and use consistent database and login names throughout. Never repurpose a populated database.

### 1. Reserve the database and roles

Run `sudo -u postgres psql -X -v ON_ERROR_STOP=1 -d postgres` on the database host. For **unused names only**, enter the following SQL. Keep the example roles separate and grant neither role cluster administration.

```sql
CREATE ROLE swiss_address_owner LOGIN;
CREATE ROLE swiss_address_reader LOGIN;
CREATE DATABASE swiss_address WITH OWNER swiss_address_owner
    TEMPLATE template0 ENCODING 'UTF8' LOCALE_PROVIDER libc
    LOCALE 'C.UTF-8' ALLOW_CONNECTIONS false;
REVOKE ALL ON DATABASE swiss_address FROM PUBLIC;
ALTER DATABASE swiss_address ALLOW_CONNECTIONS true;
```

In psql run `\password swiss_address_owner` and `\password swiss_address_reader` separately. Use a different secret at each hidden prompt. Deliver only the required secret to each machine through your runtime secret manager. Keep passwords out of Git, shell arguments and the Nix store.

Confirm the database settings in the same session.

```sql
SELECT pg_encoding_to_char(encoding), datlocprovider, datcollate, datctype
FROM pg_database WHERE datname = 'swiss_address';
```

Expect `UTF8`, provider `c` (libc) and `C.UTF-8` or `C.utf8` for **both** locale fields. The login must remain the effective role throughout the connection. Review inherited grants and remove unintended access before proceeding.

### 2. Run the migration

On the **maintenance host**, as the authorized operator, open Bash without `SWISS_ADDRESS_*` overrides. Start a shell with the development CLI.

```bash
ref=github:joel-furrer/swiss-address/6e970a59883b04601518c8cf62d76d4e3b80a7e0
nix shell "$ref#swiss-address-postgres" -c bash
```

Create `owner.toml` in a private working directory. The `reader` field selects the login for this process, including maintenance commands. Store the owner password alone in the indicated private file.

```toml
backend = "postgres"
postgres_host = "db.internal.example.ch"
postgres_port = 5432
database = "swiss_address"
reader = "swiss_address_owner"
password_file = "/run/secrets/swiss-address-owner"
```

```bash
swiss-address config check --config owner.toml
swiss-address migrate --config owner.toml
swiss-address doctor --config owner.toml
```

Expect a verified schema waiting for an edition. The owner creates the `swiss_address` schema. For a local maintenance connection use `postgres_host = "/run/postgresql"` and matching peer authentication instead.

### 3. Grant read access

Back on the **database host**, connect as the DBA to the new database with `sudo -u postgres psql -X -v ON_ERROR_STOP=1 -d swiss_address`. Run after migration and after future schema upgrades.

```sql
BEGIN;
REVOKE ALL ON SCHEMA swiss_address FROM PUBLIC;
GRANT USAGE ON SCHEMA swiss_address TO swiss_address_reader;
GRANT SELECT ON swiss_address.directory_migrations, swiss_address.selections,
    swiss_address.directory_index, swiss_address.r01, swiss_address.r02,
    swiss_address.r04, swiss_address.r05, swiss_address.r06 TO swiss_address_reader;
GRANT CONNECT ON DATABASE swiss_address TO swiss_address_reader;
COMMIT;
SELECT has_table_privilege('swiss_address_reader', 'swiss_address.r01', 'SELECT'),
    has_table_privilege('swiss_address_reader', 'swiss_address.r01', 'DELETE');
```

Require `t` and `f`. Confirm an unrelated login cannot connect. Retain the owner credential only on the maintenance host.

### 4. Publish the first edition

On the **maintenance host** in the same directory as `owner.toml`, inspect the [authorized ZIP](datasets.md) first. Confirm the approved SHA-256, record counts and effective date. A successful import publishes immediately.

```bash
read -rp 'Absolute path to the authorized ZIP: ' archive
swiss-address inspect-archive "$archive"
```

```bash
read -rp 'Approved lowercase SHA-256: ' digest
swiss-address import --config owner.toml --archive "$archive" --expected-sha256 "$digest"
swiss-address dataset verify "$digest" --config owner.toml
swiss-address dataset list --config owner.toml
```

Check that verification succeeds and the catalogue selects the intended digest. Supervise standalone maintenance commands with a wall-clock deadline.

## Connect the reader

On the **NixOS API host**, save this module as `swiss-address.nix` beside your host flake. Match the DNS name, database, reader and secret path. Provision the runtime password file before activation and at every boot. The module passes it to the service via a systemd credential.

[Download the PostgreSQL reader module](../../examples/nixos/postgres-remote.nix)

<!-- include: examples/nixos/postgres-remote.nix -->

Follow [the host flake setup](install.md#configure-a-declarative-host) to build and switch the reviewed generation. This host needs no migration or importer jobs. Run in Bash on the API host.

```bash
swiss-address health
swiss-address edition
swiss-address search --postcode 8406
```

Expect `published=true`, the approved digest and a successful search. Ask the DBA to confirm TLS while the reader is connected.

```sql
SELECT a.usename, s.ssl, s.version
FROM pg_stat_activity a JOIN pg_stat_ssl s USING (pid)
WHERE a.datname = 'swiss_address' AND a.usename = 'swiss_address_reader'
    AND a.application_name = 'swiss-address';
```

Require at least one session and `ssl=true` on every row. If readiness returns 503, check the [service diagnostics](troubleshooting.md), certificate name and issuer, password delivery, database locale and grants. Keep the listener private until these checks pass.
