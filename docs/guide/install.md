# Install the CLI or a NixOS service

<span id="install-a-cli-or-api-host"></span>

Use Bash on x86_64 Linux with Nix flakes. Check `nix --version`. If necessary, add `--extra-experimental-features 'nix-command flakes'` after `nix` in each command.

For an isolated trial, [run the sample directory](try.md). For a persistent service, [choose a backend](#configure-a-declarative-host). A client can inspect an archive or query an existing API without any database software.

## Install the CLI

As your ordinary user, choose **one** input. The published 0.2.1 CLI targets Db2. Choose development for local SQLite and PostgreSQL administration.

```bash
ref=github:joel-furrer/swiss-address/26918539c3fc2cd872cf8e9e2f7ebb5beb9e9fec
```

Or use the reviewed development revision.

```bash
ref=github:joel-furrer/swiss-address/6e970a59883b04601518c8cf62d76d4e3b80a7e0
```

Verify your choice before installing it.

```bash
nix run "$ref" -- --version
nix run "$ref" -- config check
nix profile add "$ref"
swiss-address --version
```

Expect `Configuration valid` and the same version in both checks, `0.2.1` for stable or `0.3.0` for development. On older Nix versions use `nix profile install`. If the executable is missing, open a new login shell and check `nix profile list`. For one command without a profile, use `nix shell "$ref#swiss-address-headless" -c swiss-address --version`.

To query a service, ask its operator for the base URL including `/api/v1`. In Bash run

```bash
read -rp 'SwissAddress API base URL: ' SWISS_ADDRESS_API_URL
export SWISS_ADDRESS_API_URL
swiss-address health
swiss-address edition
```

A database can be ready before the first edition is published. Require `published: true` in the health result before [searching](../cli.md#query-an-api).

## Remove a user-profile installation

Use the same account. Check the entry name or index before removing it. Manage system packages through the host configuration.

```bash
nix profile list
read -rp 'SwissAddress profile entry name or index: ' entry
test -n "$entry" && nix profile remove "$entry"
nix profile list
```

## Configure a declarative host

Start with a dedicated NixOS host and its working `configuration.nix`, including hardware, boot and network settings. This example names the host output `address`. On an existing flake, merge the input, `specialArgs` and modules into your host. Preserve its other inputs, Nixpkgs revision and recovery access.

1. Choose one deployment. Save the indicated module as `swiss-address.nix` beside your host's `flake.nix`. Review paths, credentials and any companion files first.

    | Deployment | Module and prerequisites |
    | --- | --- |
    | Embedded file | [SQLite](sqlite.md) |
    | New local cluster | [PostgreSQL](postgres.md) |
    | Existing server with TLS | [Remote PostgreSQL](postgres-remote.md) or [Db2 reader](first-address.md#install-on-nixos) |

2. For a new host flake, use this `flake.nix`. It installs the same executable selected by the service. For **client setup only** or a **database-only Db2 guest**, omit the line containing `config.services.swiss-address.package` and skip both reader checks after switching. Those stages have no API module. The separate [standalone Db2 guest](../../examples/greenfield/README.md) has its own host flake.

    ```nix
    {
        inputs.swiss-address.url = "github:joel-furrer/swiss-address/6e970a59883b04601518c8cf62d76d4e3b80a7e0";
        inputs.nixpkgs.follows = "swiss-address/nixpkgs";
        outputs = inputs@{ nixpkgs, ... }: {
            nixosConfigurations.address = nixpkgs.lib.nixosSystem {
                system = "x86_64-linux";
                specialArgs = { inherit inputs; };
                modules = [
                    ./configuration.nix
                    ./swiss-address.nix
                    ({ config, pkgs, ... }: {
                        environment.systemPackages = [
                            config.services.swiss-address.package
                            pkgs.curl
                            pkgs.jq
                            pkgs.openssl
                        ];
                    })
                ];
            };
        };
    }
    ```

3. In the host flake directory, track new configuration files in Git if the flake is a Git checkout. Keep private keys, password files, databases and ZIPs outside the repository and Nix store. Lock the input, inspect the revision and build.

    ```bash
    nix flake lock
    nix flake metadata --no-update-lock-file
    nix build --no-update-lock-file --no-link .#nixosConfigurations.address.config.system.build.toplevel
    ```

4. Retain the reviewed lockfile. After the build succeeds, activate during an approved change window as the host administrator.

    ```bash
    sudo nixos-rebuild switch --flake .#address
    swiss-address --version
    systemctl status swiss-address --no-pager
    ```

5. Return to your backend guide for **initialization and import**. Switching a generation never replaces those steps. A live reader may still report [HTTP 503](troubleshooting.md) until migration and credentials are in place.

For CLI-only declarative installation, see the pinned 0.2.1 [host flake](../../examples/host/flake.nix) and [CLI module](../../examples/host/cli.nix). Keep the release lockfile with them.

## Serve an existing database

Choose [remote PostgreSQL](postgres-remote.md) or [existing Db2](first-address.md#connect-the-remote-reader). Use a dedicated reader and verify the database identity, certificate and published edition before opening traffic. Keep provisioning and backup with the database owner.

## Rocky and other Linux hosts

For the 0.3.0-rc.1 Db2 bundle use the [Rocky 9 installation procedure](rocky-vm.md). It covers transfer, the native loader, unixODBC and the entitled IBM client. Review site-specific users and service settings before installation. [Packages and platforms](platforms.md)
