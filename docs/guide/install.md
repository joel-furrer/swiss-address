# Install a CLI or API host

## Install the CLI

1. On an x86_64 Linux workstation, open Bash as your ordinary user. Install Nix using your system administrator's supported method. Check `nix --version`. Enable the `nix-command` and `flakes` experimental features, or pass `--extra-experimental-features 'nix-command flakes'` to each Nix invocation.
2. Run the released package and validate its defaults. Both commands work before you have a database.

    ```bash
    ref=github:joel-furrer/swiss-address/v0.2.1
    nix run "$ref" -- --version
    nix run "$ref" -- config check
    ```

    Expect `swiss-address 0.2.1` and `Configuration valid`. For a persistent user installation run `nix profile install "$ref"`. Open a new login shell and run `swiss-address --version`. On newer Nix, `nix profile add` is the preferred spelling.

3. To query an existing API, use its operator-provided base URL, including `/api/v1`.

    ```bash
    read -rp 'SwissAddress API base URL: ' SWISS_ADDRESS_API_URL
    export SWISS_ADDRESS_API_URL
    swiss-address health
    swiss-address edition
    ```

    Readiness reports whether an edition is published. An empty installation can accept a database connection before its first edition is available. [Connection diagnostics](troubleshooting.md)

## Remove a user-profile installation

In workstation Bash, as the same user that installed the CLI, run `nix profile list`. Identify the entry for the SwissAddress flake by its name or index and remove only that entry. Check the resulting profile. A system-wide or declarative installation is managed separately by the host configuration.

```bash
nix profile list
read -rp 'SwissAddress profile entry name or index: ' entry
test -n "$entry" && nix profile remove "$entry"
nix profile list
```

## Configure a declarative host

In a root Bash shell on the NixOS host, retain its existing boot and hardware configuration. For a host already managed by a flake, merge the input and module into its current configuration. On a fresh host with `/etc/nixos/configuration.nix` and no host flake, the following installs the complete template. The template selects the CLI and names the configuration `address`.

```bash
set -euo pipefail
cd /etc/nixos
test -f configuration.nix
for file in flake.nix flake.lock cli.nix; do
    test ! -e "$file"
done
base=https://joel-furrer.github.io/swiss-address/examples/host
for file in flake.nix flake.lock cli.nix; do
    curl --fail --show-error --location "$base/$file" --output "$file" || exit 1
done
nixos-rebuild build --flake path:/etc/nixos#address
nixos-rebuild switch --flake path:/etc/nixos#address
swiss-address --version
```

Check for a successful generation switch and version 0.2.1. Keep the lock with the host configuration. [Host flake](../../examples/host/flake.nix) · [CLI module](../../examples/host/cli.nix)

## Serve an existing database

1. Have the DBA prepare a dedicated UTF-8 Db2 database, the compatible migration manifest and reader metadata permissions and restricted reader. Obtain the exact database name, DSN, reader identity, server address and TLS trust configuration. Install an entitled full IBM client and configure its instance, adapter and driver cache using the [reader procedure](../product.md#configure-a-reader).
2. On the NixOS API host as root, save the [existing-server module](../../examples/nixos.nix) as `/etc/nixos/reader.nix`. Add `./reader.nix` to the host flake's modules beside `./cli.nix`. Set the existing database, DSN, IBM client paths and runtime credential file. Create that file with restrictive permissions using the host's secret manager.
3. Build and switch the host as above. In guest Bash run `systemctl is-active swiss-address`, `swiss-address health` and `swiss-address edition`. A published installation returns its archive digest. Use the [configuration reference](../product.md#server-configuration) and [driver diagnostics](troubleshooting.md) if readiness fails.

## Rocky and other Linux hosts

On x86_64 Linux with Nix, use the CLI package as above. For Rocky 9, build the standalone native service bundle on an x86_64 Nix build host and verify it after transfer. The [Rocky packaging procedure](../product.md#configure-a-reader) identifies the loader, unixODBC and separate IBM runtime. Review service users, directories and unit configuration for the destination before installing. The reference deployment scripts carry site-specific settings. [Supported environments](platforms.md)
