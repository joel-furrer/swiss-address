# Architecture and development

Run `nix build --no-update-lock-file --no-link .#checks.x86_64-linux.portable` for disposable SQLite and PostgreSQL tests. With KVM enabled, build `.#portable-test-kvm` for appliance, peer authentication and remote TLS checks. Keep real archives outside CI. [Private test procedure and results](../reviews/portable-results.md)

One Cargo workspace contains the source parser, configuration, HTTP protocol, client, Db2 access, portable directory, importer, service and CLI. The CLI and browser query the same read-only HTTP API. The writer loads nine families of rows. The independent verifier compares each field before requesting first publication. Mutations require schema 010 and its exact ordered checksums on Db2. Portable backends use a separate migration history. Historical reader compatibility is described in the cutover guide. [Architecture and diagrams](../architecture.md) · [Requirements](../requirements.md)

## Reproducibility and qualification

```mermaid
flowchart TD
    accTitle: Compare independent builds
    accDescr: The same reviewed commit and lockfiles feed both Nix builds. Compare all five outputs using NAR hashes and closure manifests.
    Nix[Locked Nix derivations] --> Local[Reference]
    Nix --> Hosted[Hosted]
    Local --> Compare[Compare outputs]
    Hosted --> Compare
```

Public reproduction checks five build outputs. The offline restricted job and sandboxed browser test have separate inputs and acceptance criteria. Real-driver behavior, licensed data and physical recovery require native evidence. The public installer can reproduce its own tooling while the operator retains the vendor installation privately. [Frozen RC1 evidence](../reviews/rc1-results.md)

## Data and service boundaries

The writer stages the ZIP privately and loads it through Db2 IMPORT. Independent verification precedes selection. Browser and CLI lookups go through the HTTP service to the selected edition.

The HTTP service uses the restricted reader identity. An administrator runs provisioning and migration explicitly. The verifier checks staged data against the original delivery before a new attempt can become available to readers.

## Reproduce the Greenfield startup check

On a Linux builder with the pinned public dependencies already available, run the disconnected fixture under each accelerator separately. The KVM variant requires usable hardware acceleration in the build sandbox. The `-kvm` outputs select one hardware-accelerated vCPU per guest. The unsuffixed outputs explicitly select TCG with two vCPUs per guest. Both use the same functional assertions. Greenfield keeps the empty image store, disconnected NIC, Docker startup policy and 300-second deadline. Run one target at a time, including `module-test`, `remote-transport-test` and `db2-lifecycle-test` with each suffix. Keep the restricted worker's two-boot test separate.

```bash
nix build -L --offline --no-update-lock-file --no-link \
    --max-jobs 1 .#greenfield-test
nix build -L --offline --no-update-lock-file --no-link \
    --max-jobs 1 .#greenfield-test-kvm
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

From a full clone at the documentation revision you want to preview, use Bash on x86_64 Linux with Nix flakes. No IBM client, database credentials or address dataset is needed.

```bash
nix build --no-update-lock-file .#manual
directory=$(mktemp -d)
ln -s "$(readlink -f result)" "$directory/swiss-address"
nix shell --no-update-lock-file --inputs-from . nixpkgs#python3 -c \
    python -m http.server 8000 --bind 127.0.0.1 --directory "$directory"
```

Open <http://127.0.0.1:8000/swiss-address/>. Rebuild after editing, update the preview symlink to the new output and refresh the browser. The build runs strict MkDocs, repository link checks, rendered link and fragment checks, and compares CLI coverage with the packaged executable. The module reference comes from evaluated options. `nix flake check --no-update-lock-file` includes the manual and application checks. [Contributor workflow](../../CONTRIBUTING.md)

To check diagram typography, contrast, live palette changes and page width, use the [browser environment](../acceptance.md#reproduce) and the preview URL. The optional final argument saves screenshots from all six viewport widths.

```bash
node acceptance/manual-diagrams.cjs http://127.0.0.1:8000/swiss-address/
```

To rehearse the version selector, run `python3 scripts/publish-pages.py "$directory/assembled"` from a committed checkout. It builds the development manual from HEAD, checks each pinned release revision and preserves stable deep links. The development manual has its own URL and is excluded from search engine indexing.

Pull requests targeting main build the prospective manual in a read-only GitHub Actions job. A successful main-branch build can deploy to the Pages environment. [Pages workflow](../../.github/workflows/pages.yml) · [Release history](https://github.com/joel-furrer/swiss-address/releases)

The offline manual includes the original Mermaid browser bundle from the locked mdBook Mermaid source. Keep its embedded notices and [Mermaid license](../mermaid-LICENSE.txt) with the generated files. The generated `assets/notices/` directory includes the pinned Material theme and icon notices. SwissAddress documentation and examples use the [project license](../../LICENSE).
