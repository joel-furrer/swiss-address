# Architecture and development

One Cargo workspace contains the source parser, configuration, HTTP protocol, client, Db2 access, importer, service and CLI. The CLI and browser query the same read-only HTTP API. The writer stages an original ZIP privately and validates the database attempt before selecting it for readers. The released schema ends at 006. The candidate adds the reader projection in 007, directory integrity and generation tracking in 008 and mandatory independent reconciliation before first publication in 009. On the frozen checkpoint, the rule is “Mutations require schema 009” with nine exact pairs. The forward correction restores management of verified editions. Mutations require schema 010 with that build and its ten exact pairs. [Architecture and diagrams](../architecture.md) · [Requirements](../requirements.md)

## Data and service boundaries

```text
Swiss Post ZIP → writer → private staging → Db2 validation → selected edition
                                                                   │
Browser or API client → HTTP service → read-only ODBC session ──────┘
```

The HTTP service uses the restricted reader identity. An administrator runs provisioning and migration explicitly. The writer imports and validates deliveries before they become available to readers.

## Reproduce the Greenfield startup check

On a Linux builder with the pinned public dependencies already available, run the disconnected fixture under each accelerator separately. The KVM variant requires usable hardware acceleration in the build sandbox. The `-kvm` outputs select one hardware-accelerated vCPU per guest. The unsuffixed outputs explicitly select TCG with two vCPUs per guest. Both use the same functional assertions. Greenfield keeps the empty image store, disconnected NIC, Docker startup policy and 300-second deadline. Run one target at a time, including `module-test`, `remote-transport-test` and `db2-lifecycle-test` with each suffix. Keep the restricted worker's two-boot test separate.

```bash
nix build -L --offline --no-update-lock-file --no-link --max-jobs 1 .#greenfield-test
nix build -L --offline --no-update-lock-file --no-link --max-jobs 1 .#greenfield-test-kvm
```

Use `--rebuild` to re-execute a previously successful fixture on the same builder. Compare guest boot time, CPU and I/O pressure, managed-containerd samples and the first successful Docker socket activation. Run the same inputs on a second builder to investigate host-specific effects.

For a resource-constrained diagnostic run this override from the checkout. The one-vCPU TCG profile can miss the deadline. A pass under KVM or a second virtual CPU does not identify the cause of delayed containerd startup.

```bash
nix build -L --offline --impure --no-link --max-jobs 1 --expr '
    let p = builtins.getFlake ("git+file://" + toString ./.);
    in p.packages.x86_64-linux.greenfield-test.extend {
        modules = [{ nodes.machine.virtualisation.cores = 1; }];
    }'
```

`nix develop --offline --no-update-lock-file -c just consumer` evaluates independent candidate systems without an overlay. `just host-templates` in that shell also requires the locked v0.2.1 source and its flake inputs locally. It evaluates the release CLI host and both candidate guest templates with disposable hardware settings. The guest gets a temporary lock pinning the candidate source hash before evaluating either configuration. Neither command activates a host.

## Build and preview the manual

From a full clone of the public repository's main branch, use Bash on x86_64 Linux with Nix flakes. No IBM client, database credentials or address dataset is needed.

```bash
nix build --no-update-lock-file .#manual
directory=$(mktemp -d)
ln -s "$(readlink -f result)" "$directory/swiss-address"
nix shell --no-update-lock-file --inputs-from . nixpkgs#python3 -c \
    python -m http.server 8000 --bind 127.0.0.1 --directory "$directory"
```

Open <http://127.0.0.1:8000/swiss-address/>. Rebuild after editing, update the preview symlink to the new output and refresh the browser. The build runs strict MkDocs, repository link checks, rendered link and fragment checks, and compares CLI coverage with the packaged executable. The module reference comes from evaluated options. `nix flake check --no-update-lock-file` includes the manual and application checks. [Contributor workflow](../../CONTRIBUTING.md)

The reviewed main branch builds the same static artifact in GitHub Actions. Its deployment job runs after a successful build, with permission to deploy to the repository's Pages environment. [Pages workflow](../../.github/workflows/pages.yml) · [Release history](https://github.com/joel-furrer/swiss-address/releases)
