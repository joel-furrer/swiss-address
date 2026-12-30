# Build and preview SwissAddress

<span id="architecture-and-development"></span>

Use Bash from the root of a full Git clone on x86_64 Linux with Nix flakes. Public checks use synthetic data and need no IBM client or database credentials. Keep private deliveries, media, credentials and logs out of commits and issue reports.

## Run a first check

Use a task branch. For a documentation change, check repository links and headings first. Add new files to Git so Nix can see them.

```bash
nix build --no-update-lock-file --no-link .#checks.x86_64-linux.documentation
```

A successful check exits with status 0. Resolve any reported file, line or fragment before [previewing the site](#build-and-preview-the-manual). For code changes, enter the locked shell, install the repository hooks once per checkout and run the workspace checks.

```bash
nix develop --no-update-lock-file
just setup
just test
```

Use `just ci` for the full repository checks and `just coverage` for coverage. Follow the [contributor workflow](../../CONTRIBUTING.md) for review and hosted CI.

## Build and preview the manual

Follow the [writing guide](style.md). Build the development manual and serve it on loopback from a private temporary directory.

```bash
manual=$(nix build --no-update-lock-file --no-link --print-out-paths .#manual)
directory=$(mktemp -d)
ln -s "$manual" "$directory/swiss-address"
nix shell --no-update-lock-file --inputs-from . nixpkgs#python3 -c \
    python3 -m http.server 8000 --bind 127.0.0.1 --directory "$directory"
```

Open <http://127.0.0.1:8000/swiss-address/>. Follow your links and test search on desktop and mobile. Stop with Ctrl+C and rerun the block after editing.

The build runs strict MkDocs, checks source and rendered links and fragments, evaluates the module options and compares CLI coverage with the packaged executable. `nix flake check --no-update-lock-file` includes the manual and application checks.

### Check diagrams and versions

While the server runs, open a second Bash shell at the repository root. Set up Playwright and Chromium once for both browser checks. Check diagram typography, contrast, palette changes and overflow. An optional final directory argument saves screenshots at six widths.

```bash
export PLAYWRIGHT_DRIVER=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#playwright-driver)
export CHROMIUM=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#chromium)/bin/chromium
nix shell --inputs-from . nixpkgs#nodejs -c node acceptance/manual-diagrams.cjs http://127.0.0.1:8000/swiss-address/
```

To rehearse the version selector, stop the preview and run the following from a **committed** checkout with Python 3. It builds development from HEAD and each published manual from its own documentation pin.

```bash
versions=$(mktemp -d)
python3 scripts/publish-pages.py "$versions/swiss-address"
python3 -m http.server 8000 --bind 127.0.0.1 --directory "$versions"
```

Check the assembled site in the browser shell. Expect 12 working entry links at each width, keyboard access to mobile navigation, a version round trip and relevant search results.

```bash
nix shell --inputs-from . nixpkgs#nodejs -c node acceptance/manual-journeys.cjs http://127.0.0.1:8000/swiss-address/
```

Reopen the same URL. Check that stable deep links still work and development is marked unreleased. Development pages exclude search engine indexing. Pull requests build the site with read-only permissions. A successful build on main can deploy through the [Pages workflow](../../.github/workflows/pages.yml). [Publishing a documentation version](../../CONTRIBUTING.md#publish-a-documentation-version)

Keep the offline Mermaid bundle from the locked mdBook Mermaid source, its embedded notices and [license](../mermaid-LICENSE.txt). The build also includes Material theme and icon notices under `assets/notices/`. The [project license](../../LICENSE) covers SwissAddress documentation and examples.

## Data and service boundaries

The [nine-crate workspace](../architecture.md) separates parsing, configuration, the HTTP protocol, clients, persistence, import, service and CLI. Both browser and CLI query the selected edition through the read-only service. An administrator provisions the database and applies migrations separately.

- **SQLite and PostgreSQL** use their own migration history and [storage design](../adr/0005-portable-directory.md).
- **Db2** stages a private ZIP and loads nine record families through IMPORT. A separate verifier checks source fields before publication. Mutations require schema 010 and its exact ordered checksums. See [reader compatibility](database-administration.md#check-the-010-cutover) and [requirements](../requirements.md).

## Reproducibility and qualification

Run the SQLite and PostgreSQL contract tests in disposable databases. With KVM enabled in the build sandbox, also test the SQLite appliance, PostgreSQL peer authentication and remote TLS.

```bash
nix build --no-update-lock-file --no-link .#checks.x86_64-linux.portable
nix build --no-update-lock-file --no-link .#portable-test-kvm
```

From the same clean revision as hosted CI, run `bash .github/qualification/portable-identities.sh` with Nix and jq. Compare both digest lines with the Portable directory job. The first covers nine output paths and NAR hashes. The second includes the runtime closure. A match can include cached builds.

```mermaid
flowchart TD
    accTitle: Compare independent builds
    accDescr: Rebuild the same reviewed revision and lockfiles on separate builders. Compare NAR hashes and closure manifests.
    Nix[Locked Nix derivations] --> Local[Reference]
    Nix --> Hosted[Hosted]
    Local --> Compare[Compare outputs]
    Hosted --> Compare
```

The [five-output release reproduction](../reviews/release-acceptance.md) requires independent builds. The restricted offline job and browser checks have separate criteria. Reproducing public installer tooling leaves the vendor installation private. Real drivers, authorized deliveries and physical recovery require separate evidence. [Development qualification](../reviews/portable-results.md) · [Frozen RC1 evidence](../reviews/rc1-results.md)

## Reproduce the Greenfield startup check

Start with all pinned public dependencies available locally. Run each target separately. Both profiles use an empty image store, disconnected NIC, the same Docker startup policy and a 300-second deadline.

```bash
nix build -L --offline --no-update-lock-file --no-link \
    --max-jobs 1 .#greenfield-test
nix build -L --offline --no-update-lock-file --no-link \
    --max-jobs 1 .#greenfield-test-kvm
```

The first uses TCG with two vCPUs per guest. The second requires KVM and uses one vCPU. Repeat with `module-test`, `remote-transport-test` and `db2-lifecycle-test` under both accelerators. Keep the restricted worker's two-boot test separate.

Use `--rebuild` to repeat a previously successful fixture. On a second builder compare boot time, CPU and I/O pressure, managed-containerd samples and first Docker socket activation.

### Diagnose startup timing

The one-vCPU TCG profile below can miss the deadline. A pass with KVM or a second vCPU alone cannot explain a slow containerd startup.

```bash
nix build -L --offline --impure --no-link --max-jobs 1 --expr '
    let p = builtins.getFlake ("git+file://" + toString ./.);
    in p.packages.x86_64-linux.greenfield-test.extend {
        modules = [{ nodes.machine.virtualisation.cores = 1; }];
    }'
```

### Evaluate host templates

In the development shell, run `just consumer` to evaluate independent candidate systems without an overlay. Run `just host-templates` with the locked v0.2.1 source and its inputs available locally. It evaluates the release CLI host and both candidate guest configurations with disposable hardware settings and a temporary guest lock pinning the candidate source hash. Neither check activates a host.
