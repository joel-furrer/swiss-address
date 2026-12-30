# Connect a NixOS reader to an existing Db2 server

<span id="first-installation-and-first-address"></span>

Run the API and optional browser on a NixOS host. Keep the database, writer, verifier, migrations and backups on the Db2 host. The reader needs no Docker daemon or database administrator credentials.

| Your starting point | Follow |
| --- | --- |
| Existing Db2 server with a TLS listener | [Install on NixOS](#install-on-nixos) below |
| Existing server reachable only through SSH | [Restricted SSH reader](ssh-reader.md) |
| API on the Rocky database host | [Rocky installation](#install-on-rocky-linux) |
| New non-production instance and API on one VM | [Standalone Db2 guest](../../examples/greenfield/README.md) |
| Existing API URL | [Validate the first address](#validate-the-first-address) |

## Install on NixOS

Use x86-64 NixOS with flakes and Bash. Ask the DBA for a dedicated UTF-8 database with a [compatible ledger](database-administration.md#create-and-upgrade), reader grants, TLS hostname, port and issuing CA. The example uses database `CHADDRT`, reader `CHADDRR` and port `50001`. Substitute the DBA's values. A shared server stays under DBA control.

### Check the software and host

From an ordinary user shell, check the unreleased development build. For the tagged Rocky package use its [matching RC1 reader](rocky-vm.md#run-the-api-on-nixos-instead) instead.

```bash
ref=github:joel-furrer/swiss-address/6e970a59883b04601518c8cf62d76d4e3b80a7e0
nix build --no-link --print-out-paths "$ref"
nix shell "$ref" -c bash
```

In that shell run `swiss-address --version` and `swiss-address config check`. Expect `swiss-address 0.3.0` and `Configuration valid`. This checks the CLI defaults before connecting. Keep this shell for later queries or [install the CLI](install.md#install-the-cli). If an older binary runs, inspect `type -a swiss-address`.

In a separate Bash terminal, change to the configuration directory that built the running host. Compare the evaluated and running systems **before editing**.

```bash
read -rp 'Host flake configuration name: ' host
nix eval --raw ".#nixosConfigurations.$host.config.system.build.toplevel.outPath"
readlink -f /run/current-system
```

Resolve any difference with the host owner. Keep the hardware configuration and unrelated inputs pinned. Use the [host flake declaration](install.md#configure-a-declarative-host) with the development revision above and `specialArgs = { inherit inputs; };`.

### Prepare the IBM runtime

Use a separately entitled, verified IBM client. For a new, dedicated guest, [install the full client and create the instance](db2-client.md#explicit-offline-installer) **before** activating the reader. The example expects the IBM 12.1 installation under `/opt/ibm/db2/V12.1` and the `db2cli` instance under `/var/lib/db2cli`.

If the host already has a qualified external DSN, follow the [external ODBC settings](db2-client.md#external-dsn) instead of creating a second profile.

## Connect the remote reader

### Configure TLS and the reader identity

Save [rocky-reader.nix](../../examples/nixos/rocky-reader.nix) and its sibling [ibm-client-runtime.nix](../../examples/nixos/ibm-client-runtime.nix) beside the host flake. Change `database.host`, `port`, `name` and `user` in the reader file. The hostname must match the certificate. Set `settings.demo = false;` for a headless API.

<!-- include: examples/nixos/rocky-reader.nix -->

1. Use `./rocky-reader.nix` in place of `./swiss-address.nix` in the host template. If you used `./client-setup.nix`, keep it alongside the reader for repeat verification and restore the `config.services.swiss-address.package` line. It imports both the public service module and the IBM runtime settings.
2. Install the public CA at `/etc/ssl/swiss-address/db2-ca.pem`. Deliver the reader password as a root-owned mode 0400 or 0600 file at `/run/secrets/swiss-address-db` **before service startup on every boot**. Keep password bytes outside Git and the Nix store.
3. Check file metadata with `sudo stat -c '%a %U:%G' /run/secrets/swiss-address-db`. Track the new public module files if using Git. Run `nix flake lock` and review the lockfile and host changes.

### Build and activate

In the same host configuration shell, build first and compare the proposed generation with the running one.

```bash
nix build --no-update-lock-file ".#nixosConfigurations.$host.config.system.build.toplevel"
nix store diff-closures /run/current-system ./result
```

After approval, activate the generation and test loopback access. Wait for the HTTP listener if systemd reports active before the socket opens.

```bash
sudo nixos-rebuild switch --no-update-lock-file --flake ".#$host"
systemctl is-active swiss-address
curl -fsS http://127.0.0.1:8786/api/v1/live
curl -fsS http://127.0.0.1:8786/api/v1/ready
```

Expect `active`, `{"live":true}` and readiness naming the intended database. An empty compatible database can be ready with `published=false`.

!!! warning "Verify the transport on the server"
    Have the DBA check the actual reader identity and TLS session. A client catalog alias can bypass the intended endpoint even when readiness succeeds. [Check the session and reject plaintext](db2-client.md#verify-tls-on-the-server) before admitting users.

If readiness returns 503, check the [client profile, credentials and timeouts](db2-client.md#boot-outages-and-credential-rotation). If the database has no edition, the database operator must [import the first delivery](#import-the-first-delivery). Otherwise [validate an address](#validate-the-first-address).

## Install on Rocky Linux

For a local API on the existing database host use the [RC1 Rocky installation](rocky-vm.md). It includes the release archive checksum, isolated accounts, service and SSH access. The example requires x86-64 Rocky 9 with Db2 LUW 12.1. Check the [host and catalog](rocky-vm.md#check-the-environment-first) before installing. Keep an existing deployment intact while rehearsing an upgrade.

## Prepare a dedicated database

This step belongs to the DBA. A reader host never provisions a database.

- On Rocky, [create or upgrade CHADDRT](rocky-vm.md#prepare-or-upgrade-the-schema) only after verifying the dedicated target. If `db2level` cannot find its messages, use the instance owner's profiled Bash login shell.
- On a new standalone guest, [initialize POSTDATA](../../examples/greenfield/README.md#initialize-the-server-client-and-empty-database) once. An existing database requires the [upgrade procedure](database-administration.md#create-and-upgrade).

For schema 010 compare both ordered lists to all ten package files and require `matched = 10`. [Cutover queries](database-administration.md#check-the-010-cutover)

## Import the first delivery

Use one procedure on the database host. Each includes inspection and publication of the authorized Swiss Post sorting ZIP.

- [Native Rocky import into CHADDRT](rocky-vm.md#import-and-verify-a-delivery)
- [Standalone guest import into POSTDATA](../../examples/greenfield/README.md#import-or-update-a-dataset)

Compare the digest, date, counts and generation. After a failure or lost reply, [reconcile the outcome](database-administration.md#import-and-publish) before retrying.

## Validate the first address

From the CLI shell choose a known address in the active edition. For another authorized API, replace the loopback URL and retain `/api/v1`.

```bash
export SWISS_ADDRESS_API_URL=http://127.0.0.1:8786/api/v1
swiss-address health
swiss-address edition
read -rp 'Postcode: ' postcode
read -rp 'Locality: ' locality
read -rp 'Street: ' street
read -rp 'House designation: ' house
swiss-address validate --postcode "$postcode" --locality "$locality" --street "$street" --house "$house"
```

| JSON `outcome` | Next action |
| --- | --- |
| `unique` | Compare the returned entrance to the expected one. |
| `multiple` | Ask the user to choose an entrance. |
| `none` | The lookup succeeded without a match. Check the edition digest, locality and spelling. |

## Use the browser

Use the full package with the demo enabled and a published edition. For a Rocky-local reader, first open the [loopback SSH forward](rocky-vm.md#start-and-reach-the-rocky-service).

```bash
curl -fsS http://127.0.0.1:8786/api/v1/edition
xdg-open http://127.0.0.1:8786/
```

Choose a postal locality, street and house. Use arrows and Enter to select, Escape to dismiss and Tab to advance. Validate the selection. Expect the matching canonical entrance. Editing a parent clears its dependent selections.

If the root returns 404 while readiness works, check for a headless package or disabled demo. If the edition changes, refresh and repeat the selection. [Guided selection API](../api.md#guided-selection)
