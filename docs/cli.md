# SwissAddress CLI reference

Run `swiss-address --help` to list commands, `swiss-address help COMMAND` or `swiss-address COMMAND --help` for syntax, and `swiss-address --version` for the application version. In the tables below, omit the brackets around optional arguments and replace uppercase metavariables with your values.

## Query an API

These commands accept `--url BASE`. The flag overrides `SWISS_ADDRESS_API_URL`, which defaults to `http://127.0.0.1:8786/api/v1`. Include the API path. HTTP(S) URLs must have a host and omit embedded credentials, query and fragment. The client uses a 35-second deadline, disables redirects and limits JSON responses to 256 KiB.

| Command after `swiss-address` | Result on stdout |
| --- | --- |
| `health` | JSON readiness, including whether an edition is published |
| `edition` or `dataset status` | JSON metadata for the active edition |
| `search [--postcode CODE] [--locality NAME] [--street NAME] [--house TEXT]` | JSON candidates. Supply at least a postcode or locality. |
| `validate --postcode CODE --locality NAME --street NAME [--house TEXT]` | JSON match outcome and entrance IDs. Omit the house for an unnumbered entrance. |

For example, `swiss-address search --postcode 8406` queries the active edition. For guided selection or an explicit edition pin, use the [HTTP API](api.md).

## Inspect a delivery locally

| Command | Input and output |
| --- | --- |
| `inspect INPUT` | Read an uncompressed sorting member or use `-` for stdin. Print a plain-text inspection report. |
| `inspect-archive ZIP` | Read the complete sorting ZIP, check framing and integrity, and print its hashes and edition report. |
| `stage ZIP DIRECTORY` | Write the verified DEL files and manifest to a new directory and print a report. Supply a private, writable parent directory. |

These commands require only filesystem access. Preserve original ZIPs, derived files and reports under the publisher's usage terms.

## Configure and serve

`serve`, `config-check`, `config check` and `doctor` accept `--config FILE`, `--listen IP:PORT` and either `--demo` or `--no-demo`. The two check spellings run the same syntax, range and credential-readability checks. `doctor` also connects as the configured reader and checks the schema and edition. An accessible schema awaiting its first import is a successful diagnostic. `serve` starts the HTTP listener. The full package can serve the browser demo at `/`. The headless build rejects a request to enable it.

Flags take precedence over environment variables, file settings and built-in defaults in that order. The [configuration table](product.md#server-configuration) gives every reader setting, its environment override where supported, and its limits. Use `--config FILE` or `SWISS_ADDRESS_CONFIG` to select a TOML file. For example, from a source checkout run `swiss-address config check --config examples/config.toml`.

## Administer SQLite or PostgreSQL

Supply the protected writer configuration and omit the positional Db2 alias. See [import, recovery and backup](guide/portable.md). Use lowercase 64-character SHA-256 values.

| Command | Effect |
| --- | --- |
| `migrate --config FILE` | Initialize or verify the ordered schema history. |
| `import --config FILE --archive ZIP [--expected-sha256 HEX]` | Verify and publish a newer edition or recheck identical retained bytes. Returns a JSON receipt. |
| `dataset list --config FILE [--after ATTEMPT]` | Inspect the catalogue and current selection. |
| `dataset verify SHA256 --config FILE` | Recompute retained field fingerprints and check relationships. |
| `dataset activate SHA256 --config FILE --expect-active CURRENT [--expect-generation NUMBER]` | Verify the target and append a selection. Use both guards. |
| `dataset prune SHA256 --config FILE [--apply --expect-active CURRENT --expect-generation NUMBER]` | Preview retirement. Applying removes source rows permanently. |

## Administer a project database

Run these commands with the appropriate local identity and Db2 environment. For an independently named database, set `SWISS_ADDRESS_ADMIN_DATABASE` to its exact uppercase name. The ODBC DSN, Db2 alias and connected server must match. The fallback allows only CHADDR and CHADDRT. Provision the identities and database first. [Database preparation](product.md#independent-database-preparation)

| Command | Identity and effect |
| --- | --- |
| `migrate DATABASE` | Schema owner CHADDRM. Apply embedded migrations or verify their recorded checksums. |
| `import DATABASE --archive ZIP [--expected-sha256 HEX] [--work-parent DIR] [--batch-size N] [--config FILE]` | Writer CHADDRW. Stage, load, validate and publish. Supply a private work parent by flag, environment or TOML. The optional approved SHA-256 is checked against the staged archive snapshot before opening a writer connection. The report includes the run directory. |
| `import DATABASE --recover DIR` | Writer. Reconcile the interrupted run using its existing private receipt before retrying the ZIP. |
| `refresh-stats DATABASE` | Table owner. Run the fixed Db2 statistics operations using the IBM CLP. |
| `dataset list DATABASE [--after ATTEMPT]` | Owner. JSON catalogue of up to 100 attempts after a nonnegative ID (default 0). |
| `dataset activate DATABASE SHA256 --expect-active CURRENT [--expect-generation NUMBER]` | Owner. Switch to a retained edition if CURRENT is still active. Returns JSON. |
| `dataset prune DATABASE SHA256 [--apply --expect-active CURRENT [--expect-generation NUMBER]]` | Owner. Returns a JSON dry-run status by default. Applying permanently retires the edition and reclaims its rows in batches. |

Before recovery, [reconcile the database state](guide/database-administration.md) and confirm all import utilities have stopped. Use the original writer-owned run directory and its private `stage` directory. Keep directory modes at 0700 and `lock`, `attempt` and `stage/manifest` at 0600. Each file must be a regular file with a single link. Recovery refuses substituted links and incomplete attempt receipts, including a missing final newline. Preserve damaged evidence for the DBA. Never reconstruct a receipt from an assumed attempt number.

The schema 010 tools support the generation guard. Pass both the digest and generation from a stable selection. See the [cutover limitations](guide/database-administration.md#check-the-010-cutover) before activation or retirement. Use lowercase 64-character digests for edition administration. The database protects the current and previous selections from retirement. Import uses `--config` or `SWISS_ADDRESS_CONFIG` and the file's `[import]` section. `--work-parent` and `--batch-size` override `SWISS_ADDRESS_WORK_PARENT` and `SWISS_ADDRESS_BATCH_SIZE`, then file values. The batch range is 1–65535 with default 5000. Set `SWISS_ADDRESS_STATS_HELPER` to the absolute path of your restricted owner launcher. See the [writer configuration and rollback procedure](product.md#edition-management).

## Diagnostics and exit status

Every command accepts `--log-level LEVEL`. It overrides `SWISS_ADDRESS_LOG` and defaults to `info`. Supported levels are `off`, `error`, `warn`, `info`, `debug` and `trace`. Application diagnostics go to stderr. HTTP commands and catalogues return JSON on stdout. SQLite and PostgreSQL verification and activation are silent on success. Inspection, configuration and Db2 import commands use text reports. Scripts should check the exit status before consuming stdout.

Exit 0 indicates successful execution, including a validation with no matches or multiple matches. Exit 1 indicates an execution failure such as a refused connection, rejected database operation or unreadable input. Invalid CLI syntax exits 2. Help and version requests exit 0.
