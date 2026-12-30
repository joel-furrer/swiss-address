# Install a CLI or API host

For the development version, follow [SQLite or PostgreSQL](portable.md#deploy-on-nixos) for complete local and remote modules. The IBM runtime, DSN and separate verifier below apply to Db2.

**[Install 0.3.0-rc.1 on Rocky or NixOS](rocky-vm.md), schema 010.** Keep the released 006 walkthrough and this candidate separate. Pin the reviewed input and record its revision, binary paths and lockfile before installation. For an existing server install the [unmodified reader client](db2-client.md#full-unmodified-installation), supply its service environment and a protected reader credential, then follow the reader steps below. For a database host follow [first local installation](examples.md#first-local-installation) and the [010 cutover](database-administration.md#check-the-010-cutover) before importing. Rehearse on a copy while qualification is open.

From a clean checkout of the approved revision run `git rev-parse HEAD`, `nix run --no-update-lock-file .#default -- --version` and `nix run --no-update-lock-file .#default -- config check`. Expect `swiss-address 0.3.0` and `Configuration valid`. The tagged example below installs the published release.

## Install the CLI

1. On an x86_64 Linux workstation, open Bash as your ordinary user. Install Nix using your system administrator's supported method. Check `nix --version`. Enable the `nix-command` and `flakes` experimental features, or pass `--extra-experimental-features 'nix-command flakes'` to each Nix invocation.
2. Run the released package and validate its defaults. Both commands work before you have a database.

    ```bash
    ref=github:joel-furrer/swiss-address/v0.2.1
    nix run "$ref" -- --version
    nix run "$ref" -- config check
    nix shell "$ref#swiss-address-headless" -c swiss-address --version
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

Use an x86_64 Linux host flake with its existing hardware and boot configuration. The following example assumes a clean local Git checkout containing the **reviewed candidate commit** at `/srv/src/swiss-address`. The new modules and examples are absent from v0.2.1. Use a reviewed Git source available to the host, pin its revision in `flake.lock` and keep the source available for future evaluations.

```nix
{
    inputs.swiss-address.url = "git+file:///srv/src/swiss-address";
    inputs.nixpkgs.follows = "swiss-address/nixpkgs";
    outputs = inputs@{ nixpkgs, swiss-address, ... }: {
        nixosConfigurations.address = nixpkgs.lib.nixosSystem {
            system = "x86_64-linux";
            specialArgs = { inherit inputs; };
            modules = [
                ./configuration.nix
                {
                    environment.systemPackages = [
                        swiss-address.packages.x86_64-linux.swiss-address
                    ];
                }
                # For a reader, also include the following module.
                # (swiss-address + "/examples/nixos/remote-tls.nix")
            ];
        };
    };
}
```

Only the CLI is installed above. Choose `swiss-address-headless` to omit demo assets. The [v0.2.1 host flake](../../examples/host/flake.nix) and [CLI module](../../examples/host/cli.nix) remain a pinned release example. No overlay, development shell, Pages download or copy of the application modules is required.

From the host configuration directory, track any new host files in Git if using a Git flake. Run `nix flake lock`, compare the SwissAddress revision and source hash with the reviewed input, and keep the lock with the host. Build before activation.

```bash
nix build --no-update-lock-file --no-link .#nixosConfigurations.address.config.system.build.toplevel
```

During an approved change window run `nixos-rebuild switch --flake .#address` as the host administrator. Confirm `swiss-address --version`. For CLI-only work, `config check`, `--version` and offline archive inspection need no Db2 client. HTTP queries need the API. Direct database administration needs the appropriate local IBM tools, profile, credentials and authority.

## Serve an existing database

1. Ask the DBA for a dedicated UTF-8 database, compatible [manifest and privileges](database-administration.md), read-only identity, endpoint and trust settings. An existing server may run on any supported Db2 platform. Provisioning and backup stay with its operator.
2. Add the [TLS module](../../examples/nixos/remote-tls.nix) shown above, or select another [deployment example](examples.md). Replace the example host and port using `services.swiss-address.database.host` and `.port`. Install a qualified [IBM client](db2-client.md), supply the public CA and install the runtime reader password before starting the service. Keep the host free of writer and instance credentials.
3. Build and switch the named host. Check `systemctl is-active swiss-address`, then `/api/v1/live` and `/api/v1/ready` on loopback. `swiss-address health` checks readiness. Check `swiss-address edition` after publication. Investigate any 503 before routing traffic. [Driver diagnostics](troubleshooting.md)

## Rocky and other Linux hosts

On x86_64 Linux with Nix, use the CLI package as above. For Rocky 9, build the standalone native service bundle on an x86_64 Nix build host and verify it after transfer. The [Rocky packaging procedure](../product.md#configure-a-reader) identifies the loader, unixODBC and separate IBM runtime. Review service users, directories and unit configuration for the destination before installing. The reference deployment scripts carry site-specific settings. [Supported environments](platforms.md)
