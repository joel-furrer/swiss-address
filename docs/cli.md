# SwissAddress CLI reference

Run `swiss-address --version` to identify the installed build and `swiss-address --help` to list commands. For syntax, run `swiss-address help COMMAND` or append `--help` to a subcommand. In the tables, replace uppercase names with your values and omit brackets around optional arguments.

## Query an API

These commands need a reachable service and the [CLI on your PATH](guide/install.md). They work without local database software. In the [synthetic directory](guide/try.md) shell, substitute `"$app"` for `swiss-address` if you skipped installing the CLI.

```bash
swiss-address health
swiss-address edition
swiss-address search --postcode 2500
swiss-address validate --postcode 2500 --locality 'Biel Bienne' \
    --street 'École Straße' --house 10
```

The CLI uses `SWISS_ADDRESS_API_URL` if set, otherwise the local API on port 8786. Only the synthetic example guarantees 41 records and `multiple` for this request. With your own service, substitute an address from the published edition. Check the [outcome and exit status](#diagnostics-and-exit-status) independently.

| Command after `swiss-address` | JSON result |
| --- | --- |
| `health` | Readiness, including whether an edition is published |
| `edition` or `dataset status` | Active edition metadata |
| `search [--postcode CODE] [--locality NAME] [--street NAME] [--house TEXT]` | Candidates. Supply at least a postcode or locality. |
| `validate --postcode CODE --locality NAME --street NAME [--house TEXT]` | Match outcome and entrance IDs. Omit the house for an unnumbered entrance. |

`--url BASE` overrides `SWISS_ADDRESS_API_URL`. The default is `http://127.0.0.1:8786/api/v1`. Include the path and a host. Omit credentials, query and fragment. The client accepts HTTP or HTTPS, disables redirects, uses a 35-second deadline and limits JSON responses to 256 KiB.

Use the [HTTP API](api.md) for guided selection or to pin an edition across requests.

## Inspect a delivery locally

| Command | Action |
| --- | --- |
| `inspect INPUT` | Read an uncompressed sorting member or `-` for stdin. Print a text report. |
| `inspect-archive ZIP` | Verify the sorting ZIP, then report hashes and edition metadata. |
| `stage ZIP DIRECTORY` | Write verified Db2 DEL files and a manifest to a new directory under a private, writable parent. |

These commands need only filesystem access. Protect the ZIP, derived files and reports under the publisher's usage terms.

## Configure and serve

| Command | What it checks or starts |
| --- | --- |
| `config check` or `config-check` | Syntax, ranges, build capabilities and credential readability |
| `doctor` | Reader connection, schema and edition access. An empty migrated database can pass. |
| `serve` | Read-only API. Enable the browser at `/` with `--demo` on a build with demo assets. |

All four accept `--config FILE`, `--listen IP:PORT` and either `--demo` or `--no-demo`. See [settings and precedence](product.md#server-configuration).

## Administer SQLite or PostgreSQL

Supply a protected writer configuration. Omit the positional Db2 alias. Use lowercase 64-character SHA-256 values. [Import, recovery and backup](guide/portable-operations.md)

| Command | Effect |
| --- | --- |
| `migrate --config FILE` | Initialize or verify the ordered schema history. |
| `import --config FILE --archive ZIP [--expected-sha256 HEX]` | Publish a newer edition or recheck identical retained bytes. Print a JSON receipt. |
| `dataset list --config FILE [--after ATTEMPT]` | List the catalogue and current selection. |
| `dataset verify SHA256 --config FILE` | Recompute retained field fingerprints and check relationships. |
| `dataset activate SHA256 --config FILE --expect-active CURRENT [--expect-generation NUMBER]` | Verify the target and select it if different. |
| `dataset prune SHA256 --config FILE [--apply --expect-active CURRENT [--expect-generation NUMBER]]` | Preview retirement. Applying permanently removes source rows. |

## Administer a project database

For **Db2**, use the local identity listed below. The administration alias, ODBC DSN and connected server name must match. For names other than CHADDR or CHADDRT, explicitly select `SWISS_ADDRESS_ADMIN_DATABASE`. [Prepare the database and privileges](product.md#independent-database-preparation)

| Command | Identity and effect |
| --- | --- |
| `migrate DATABASE` | CHADDRM applies embedded migrations or verifies their checksums. |
| `import DATABASE --archive ZIP [--expected-sha256 HEX] [--work-parent DIR] [--batch-size N] [--config FILE]` | CHADDRW stages, loads, validates and publishes. The digest check precedes the writer connection. Retain the reported run directory. |
| `import DATABASE --recover DIR` | CHADDRW reconciles the interrupted run using its original private receipt. |
| `refresh-stats DATABASE` | The table owner runs fixed statistics operations using the IBM CLP. |
| `dataset list DATABASE [--after ATTEMPT]` | The owner reads the catalogue as JSON. |
| `dataset activate DATABASE SHA256 --expect-active CURRENT [--expect-generation NUMBER]` | The owner switches to a retained edition and receives JSON. |
| `dataset prune DATABASE SHA256 [--apply --expect-active CURRENT [--expect-generation NUMBER]]` | The owner previews retirement. Applying permanently retires the edition and reclaims rows in batches. |

Before recovery, [reconcile the attempt](guide/database-administration.md#import-and-publish) and confirm all utilities have stopped. Preserve the original writer-owned run and `stage` directories at mode 0700. Keep `lock`, `attempt` and `stage/manifest` at 0600 as single-link regular files. Recovery refuses substituted links and incomplete receipts, including a missing final newline. Never reconstruct a receipt from an assumed attempt number. Preserve damaged evidence for the DBA.

See [Db2 import settings](product.md#initial-import-and-update) and [schema 010 cutover limits](guide/database-administration.md#check-the-010-cutover).

## Guard edition changes

On all three backends, `dataset list` returns up to 100 entries after a nonnegative attempt ID (default 0). If `more` is true, repeat with the last returned ID as `--after`.

**Before activation or applied pruning**, use both `--expect-active` and `--expect-generation` from the same stable catalogue. The generation detects an intervening switch away and back. Discard old plans after a restore. Always preview pruning without `--apply` first. The active and previous selections are protected. [Retention and rollback](product.md#edition-management)

## Diagnostics and exit status

| Exit | Meaning |
| --- | --- |
| 0 | Success, including help, version and valid `none` or `multiple` results |
| 1 | Execution failure, such as a refused connection, rejected operation or unreadable input |
| 2 | Invalid CLI syntax |

Check the exit status before parsing stdout. HTTP commands and catalogues return JSON. Inspection, configuration and Db2 imports print text reports. SQLite and PostgreSQL verification and activation are silent on success.

Diagnostics go to stderr. Every command accepts `--log-level LEVEL`. It overrides `SWISS_ADDRESS_LOG` and defaults to `info`. Choices are `off`, `error`, `warn`, `info`, `debug` and `trace`.
