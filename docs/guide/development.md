# Architecture and development

One Cargo workspace contains the source parser, configuration, HTTP protocol, client, Db2 access, importer, service and CLI. The CLI and browser query the same read-only HTTP API. The writer stages an original ZIP privately and validates the database attempt before selecting it for readers. Six immutable SQL migrations define the schema. [Architecture and diagrams](../architecture.md) · [Requirements](../requirements.md)

## Data and service boundaries

```text
Swiss Post ZIP → writer → private staging → Db2 validation → selected edition
                                                                   │
Browser or API client → HTTP service → read-only ODBC session ──────┘
```

The HTTP service uses the restricted reader identity. An administrator runs provisioning and migration explicitly. The writer imports and validates deliveries before they become available to readers.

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
