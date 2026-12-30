# Install PostgreSQL on NixOS

Run PostgreSQL and the SwissAddress API on one host. Local peer authentication keeps passwords out of this deployment. The API reads published data as `swiss-address`. The separate `swiss-address-owner` identity migrates and imports.

**Development only.** Reserve a fresh x86_64 NixOS host with flakes, sudo and enough disk space for the directory, WAL and backups. The example creates a cluster, two logins and a database named `swiss-address-owner`. Use [the existing-server procedure](postgres-remote.md) if the cluster or names are already in use.

## 1. Configure the cluster and API

Save the following module as `swiss-address.nix` beside your host flake. The example includes the application module and reapplies reader grants after each explicit migration.

[Download the local PostgreSQL module](../../examples/nixos/postgres.nix)

<!-- include: examples/nixos/postgres.nix -->

Follow [the host flake setup](install.md#configure-a-declarative-host) to build and switch the reviewed generation. The API listens on loopback without a browser demo.

**Optional writer-only host.** In your copy, change `services.swiss-address.enable` to `false`. Keep migration and import jobs enabled. Skip `systemctl status swiss-address` in the host setup. In step 2 run only the migration command. There is no local reader service or reader OS account.

For a separate API host, the DBA must configure the server certificate, verified TLS and restricted `hostssl` access. The example creates passwordless roles for peer authentication. In `sudo -u postgres psql -X -d postgres`, set the reader password with `\password "swiss-address"` at the psql prompt. Deliver it securely to the [remote reader](postgres-remote.md#connect-the-reader). Use database `swiss-address-owner` and login `swiss-address` throughout its configuration and tests, including the TLS query. Check reader grants as that login before admitting traffic.

## 2. Initialize the schema and check permissions

Use Bash on the database host. The following checks use local peer authentication.

```bash
sudo systemctl start swiss-address-migrate
sudo -u swiss-address psql -X -d swiss-address-owner -c \
    "SELECT current_user, has_table_privilege('swiss_address.r01', 'SELECT') AS can_read,
        has_table_privilege('swiss_address.r01', 'DELETE') AS can_delete"
curl -fsS http://127.0.0.1:8786/api/v1/ready
```

Expect `swiss-address`, `t`, `f` and a ready but unpublished directory. Stop if the API can delete rows. Check inherited privileges and database ownership before granting access.

## 3. Publish and verify

[Install the licensed ZIP and start the import](portable-operations.md#update-a-delivery) with group `swiss-address-owner`. Verify the active digest and a known address. The importer refreshes statistics for all nine source tables.

## If migration fails

Inspect `sudo journalctl -b -u postgresql -u swiss-address-migrate` privately. Check the [database locale and identity](postgres-remote.md#prepare-the-database). The example's `initdbArgs` affect new clusters only. Preserve existing data and create an isolated compatible target if needed.

Next, [test a PostgreSQL backup](portable-operations.md#restore-postgresql) or [connect a separate reader](postgres-remote.md).
