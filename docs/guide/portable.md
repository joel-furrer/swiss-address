# SQLite quick start

<span id="run-sqlite-or-postgresql"></span>

Run the API and browser demo on one Linux computer. SQLite keeps your directory in a local file. You need no database server, Docker or IBM software.

**Development only.** The released 0.2.1 and prerelease 0.3.0-rc.1 packages support Db2 only. [Try synthetic addresses](try.md) if you do not have a licensed ZIP. For a persistent service, [deploy on NixOS](#deploy-on-nixos).

## Start with SQLite

Use Bash as your ordinary user on x86_64 Linux with Nix flakes. Start in a clean shell without `SWISS_ADDRESS_*` overrides. Keep the database on a private local filesystem with reliable locking.

### 1. Open a temporary shell

```bash
ref=github:joel-furrer/swiss-address/6e970a59883b04601518c8cf62d76d4e3b80a7e0
nix shell "$ref#swiss-address-sqlite" -c bash
```

Continue in that shell. Expect `swiss-address --version` to print `swiss-address 0.3.0`. The commit identifies the build. To keep the CLI after exiting, use `nix profile add "$ref#swiss-address-sqlite"` in the original shell.

### 2. Initialize an empty directory

```bash
umask 077
state=$(mktemp -d "$HOME/swiss-address.XXXXXXXX")
cd "$state"
printf 'backend = "sqlite"\nsqlite_path = "%s/directory.db"\n' "$PWD" > reader.toml
swiss-address config check --config reader.toml
swiss-address migrate --config reader.toml
swiss-address doctor --config reader.toml
```

Expect `Configuration valid` and a verified schema awaiting the first edition. Keep the directory path for subsequent updates. Starting the service alone does not create the database.

### 3. Inspect and publish your delivery

Obtain the complete **Street directory with sorting data** ZIP from the [Swiss Post download service](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info). Keep the original, state and backups outside Git and the Nix store.

```bash
read -rp 'Absolute path to your authorized ZIP: ' archive
swiss-address inspect-archive "$archive"
```

**A successful import publishes immediately.** Check the header date, nine record counts and SHA-256 against the approved delivery. Stop if the source is uncertain, the counts are unexpected or the date is in the future. Inspection alone cannot establish publisher identity.

```bash
read -rp 'Approved lowercase SHA-256: ' digest
swiss-address import --config reader.toml --archive "$archive" --expected-sha256 "$digest"
swiss-address dataset list --config reader.toml
swiss-address dataset verify "$digest" --config reader.toml
```

Expect the first selection at generation 1. Check that its digest matches the ZIP and verification succeeds before serving.

### 4. Make a first request

```bash
swiss-address serve --config reader.toml --demo
```

Open the [local demo](http://127.0.0.1:8786/) and validate an address you know is in the edition. Keep the server running. In a second terminal use curl to check readiness, the active digest and a postcode search.

```bash
api=http://127.0.0.1:8786/api/v1
curl -fsS "$api/ready"
curl -fsS "$api/edition"
curl -fsS "$api/search?postcode=8406"
```

Expect `ready` and `published` to be true. A valid query can return no addresses. Press Ctrl+C in the server terminal to stop. Keep the listener on loopback unless you [control access](examples.md#network-boundaries). Anyone who can reach it can query it.

## Deploy on NixOS

- [SQLite on one host](sqlite.md) uses a local file and a shared service identity.
- [Local PostgreSQL](postgres.md) separates the reader from the database owner.
- [Existing Db2](first-address.md) requires an entitled IBM client and compatible schema.

## Use an existing PostgreSQL server

[Configure a remote PostgreSQL reader](postgres-remote.md) with verified TLS and a dedicated login.

## Upgrade a development installation

[Check schema compatibility](portable-operations.md#upgrade-a-development-installation) before changing software.

## Activate, retire and recover

[Update a delivery](portable-operations.md#update-a-delivery), [change the active edition](portable-operations.md#activate-retire-and-recover) or [recover a failed import](portable-operations.md#recover-an-interrupted-import).

## Back up and restore

[Restore SQLite](portable-operations.md#restore-sqlite) or [restore PostgreSQL](portable-operations.md#restore-postgresql) into separate state.
