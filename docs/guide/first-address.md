# First installation and first address

Choose the NixOS or Rocky reader path. Complete database administration on a dedicated rehearsal target. Shell examples use Bash. Use a terminal on the named machine for each step.

## Install on NixOS

**Goal.** Run the candidate CLI on the laptop. You need x86-64 NixOS, flakes and access to the published source. These checks work before connecting to Db2.

```bash
ref=github:joel-furrer/swiss-address/769b0193bc36a5f51fe8a4023eadea10e8d12c89
nix build --no-link --print-out-paths "$ref"
nix run "$ref" -- --version
nix run "$ref" -- config check
```

Expect a store path, `swiss-address 0.3.0` and `Configuration valid`. If your normal shell reports an older version, run `type -a swiss-address` to locate the profile taking precedence. For a persistent independent installation use `nix profile add --profile "$HOME/.local/state/swiss-rc1" "$ref"`; invoke its `bin/swiss-address` explicitly.

For system integration, identify the host flake that built the running generation. A laptop can retain an older recovery configuration under `/etc/nixos`. In the existing host checkout, supply its real configuration name and compare these paths **before editing**.

```bash
read -rp 'Host flake configuration name: ' host
nix eval --raw ".#nixosConfigurations.$host.config.system.build.toplevel.outPath"
readlink -f /run/current-system
```

Resolve any difference with the host owner. Keep hardware and unrelated inputs pinned. Next, [connect the remote reader](#connect-the-remote-reader).

## Connect the remote reader

**Goal.** Serve a verified database through a loopback HTTP API on NixOS. For an existing SSH-only site follow the [restricted forwarding procedure](ssh-reader.md). For direct Db2 TLS obtain the approved private TLS hostname, port, issuing CA, database name and reader account from the DBA. Use the [complete typed host module and flake declaration](rocky-vm.md#run-the-api-on-nixos-instead). It scopes the IBM libraries to the service.

1. Reserve the client and service identities, then complete the [full IBM client installation and verification](db2-client.md#explicit-offline-installer). Prepare the accounts before enabling a unit that binds files from the client instance.
2. Configure the endpoint and public CA. Supply the reader password through a root-restricted runtime file provisioned on every boot. Verify its metadata privately with `sudo stat -c '%a %U:%G' /run/secrets/swiss-address-db`.
3. From the host flake directory, after reviewing its diff, run the following with the host name from the previous step.

```bash
nix build --no-update-lock-file ".#nixosConfigurations.$host.config.system.build.toplevel"
nix store diff-closures /run/current-system ./result
sudo nixos-rebuild switch --no-update-lock-file --flake ".#$host"
systemctl is-active swiss-address
curl -fsS http://127.0.0.1:8786/api/v1/live
curl -fsS http://127.0.0.1:8786/api/v1/ready
```

Expect `active`, `{"live":true}` and a readiness response naming the intended database. Verify the authenticated identity and SSL session on Db2. A live process can still return 503 for readiness. An existing TCP listener alone does not supply the TLS certificate or listener. If the server is shared, leave its instance configuration under the DBA's control. See [ODBC and TLS diagnostics](db2-client.md#configure-the-reader). Continue to [first validation](#validate-the-first-address) once an edition is published.

## Install on Rocky Linux

**Goal.** Run the published native bundle beside an existing x86-64 Db2 installation. Check the server version, architecture, disk, IBM adapter and unixODBC first. A system already serving addresses needs a parallel release directory and a backup before upgrade.

```bash
cat /etc/rocky-release
uname -m
rpm -q unixODBC
test -r /opt/ibm/db2/V12.1/lib64/libdb2o.so
systemctl show swiss-address -p ActiveState -p User -p FragmentPath
```

Follow [verify and install the Rocky bundle](rocky-vm.md#verify-and-install-the-rocky-bundle) for the exact release checksum and install commands. Verify the installed executable independently.

```bash
cd /opt/swiss-address/releases/v0.3.0-rc.1
sha256sum -c SHA256SUMS
bin/swiss-address --version
bin/swiss-address config check
```

Expect all entries to report `OK`. If `db2level` reports missing message files in an ordinary SSH shell, run it in the profiled instance owner's Bash environment. Continue to [database preparation](#prepare-a-dedicated-database).

## Prepare a dedicated database

**Goal.** Establish a compatible schema and four application identities. The DBA needs a dedicated restrictive UTF-8 database or a reserved fresh name, verified storage, and a recovery copy for existing data. From the instance owner's Bash shell inspect the catalog first.

```bash
. "$HOME/sqllib/db2profile"
db2level
db2 list db directory
```

1. Match the database name and storage location to the project inventory. If the name already exists, inspect the owner and ordered ledger using [the preflight queries](rocky-vm.md#check-the-environment-first).
2. For a new database use the [creation, authorization and migration commands](rocky-vm.md#prepare-or-upgrade-the-schema). For an upgrade rehearse on a restored copy. Preserve the original edition, attempts, selection and source archives.
3. As the schema owner repeat `swiss_local chaddrm migrate CHADDRT` in the shell prepared by that guide. Expect a successful no-op. Compare **both** ordered hash lists with all ten package files and require `matched = 10`. [Cutover queries](database-administration.md#check-the-010-cutover)

Stop on any differing hash. Reconcile against the exact backup and package before continuing. Next, [import a delivery](#import-the-first-delivery).

## Import the first delivery

**Goal.** Make one authorized edition readable. You need the original ZIP, its approved digest, adequate work space and the restricted writer, statistics and verifier launchers on the database host.

1. Stage the immutable input with the [protected inbox commands](rocky-vm.md#import-and-verify-a-delivery). Keep the publisher's original filename for provenance. The prepared shell defines `swiss_local`, `zip` and `digest`.
2. Inspect, import and read the catalogue as separate identities.

```bash
swiss_local chaddrw inspect-archive "$zip"
swiss_local chaddrw import CHADDRT --archive "$zip" --expected-sha256 "$digest" --work-parent /var/lib/swiss-address/work
swiss_local chaddrm dataset list CHADDRT
```

Match the active digest, date, counts and generation. Native IMPORT stages nine families. A separate verifier compares the original fields with Db2 before first publication. Successful IMPORT removes the DEL files. For a later independent audit, stage the unchanged ZIP into a new protected directory and compare its manifest with the original run. [Post-publication field checks](../../ingest/README.md)

A failed command or lost reply requires a fresh catalogue and lease check before another import. [Reconciliation and recovery](database-administration.md#import-and-publish)

## Validate the first address

**Goal.** Check an address against a published edition. Use the CLI from the first step and an API address supplied by the operator. Choose a known example from your authorized edition.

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

Read the JSON `outcome`. A known single entrance gives `unique`; `multiple` requires choosing an entrance; `none` is a successful lookup with no match. Compare the edition digest before investigating spelling or locality. For a 503, check readiness and the reader profile. Next, [use the browser](#use-the-browser).

## Use the browser

**Goal.** Select a real entrance without typing its database identifiers. Use the full package with the demo enabled and a ready, published API. For a Rocky-local reader, first open the [loopback SSH port forward](rocky-vm.md#start-and-reach-the-rocky-service).

```bash
curl -fsS http://127.0.0.1:8786/api/v1/edition
xdg-open http://127.0.0.1:8786/
```

Choose a postal locality, then a street and house. Use arrow keys and Enter to select a suggestion, Escape to dismiss it, and Tab to advance. Validate the selection. Expect the matching canonical entrance. Editing a parent clears its dependent selections. A 404 at the root with working readiness can indicate a headless package or disabled demo. If an edition changes, refresh and repeat the selection. [Guided selection API](../api.md#guided-selection)
