# Install SQLite on NixOS

Choose SQLite for a single host with local storage, concurrent readers and one writer. The NixOS module runs a headless API on `127.0.0.1:8786` and supplies two manual jobs for migration and import.

**Development only.** Use an x86_64 NixOS host with flakes, administrator access and space for the ZIP, retained editions, write-ahead log (WAL) and backups. Keep the database off network filesystems.

## 1. Configure the service

Save the following module as `swiss-address.nix` beside your host flake. The example imports the application module for you.

[Download the SQLite module](../../examples/nixos/sqlite.nix)

<!-- include: examples/nixos/sqlite.nix -->

For the optional browser demo set `services.swiss-address.settings.demo = true;` in your host configuration. The module leaves firewall ports closed. Follow [the host flake setup](install.md#configure-a-declarative-host) to build and switch the reviewed generation.

## 2. Initialize the file

Run in Bash on the service host with sudo. Use the default path on a new installation. If it already contains a database, follow the [upgrade procedure](portable-operations.md#upgrade-a-development-installation).

```bash
sudo systemctl start swiss-address-migrate
sudo stat -c '%a %U %n' /var/lib/swiss-address/directory.db
curl -fsS http://127.0.0.1:8786/api/v1/ready
```

Expect a mode `600` file owned by `swiss-address`. Readiness should report `published=false`. The API opens SQLite read-only, but its OS account also runs imports and can change the file. Choose [PostgreSQL](postgres.md) if you need different database privileges.

## 3. Publish and verify

[Install the licensed ZIP and start the import](portable-operations.md#update-a-delivery). Use the `swiss-address` group. Check the edition digest and run a known postcode search. Rebuilds and reboots do not trigger an import.

## If readiness fails

Check `sudo journalctl -u swiss-address-migrate -u swiss-address -b` privately. A missing schema, symlink, extra hard link or overly broad permissions can prevent access. Keep the parent directory at mode `0700` and writable by the service for adjacent WAL files. Never remove the log to clear a lock.

Next, [test a SQLite backup](portable-operations.md#restore-sqlite) before the first update.
