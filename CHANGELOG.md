# Changelog

## Unreleased

- Add explicit SQLite and PostgreSQL configuration, versioned migrations, verified imports, guarded publication and retained-edition administration. Existing Db2 configurations keep their default backend and migrations 001–010.
- Add narrow Nix packages, declarative deployment examples and public synthetic integration checks. See [installation and backup](docs/guide/portable.md) and [qualification limits](docs/reviews/portable-results.md).
- Reject mixed database targets and nonregular credential inputs. Review credential paths before upgrading. HTTP v1 remains unchanged.
- Align Db2 sharp S searches with the SQLite and PostgreSQL adapters. Keep Rocky release executables accessible to the reader under a restrictive administrator umask.

## 0.3.0-rc.1 — 2026-12-19

[Install the prerelease](docs/guide/rocky-vm.md) for evaluation. The binary reports 0.3.0. Stable acceptance remains [open](docs/reviews/rc1-results.md). HTTP v1 is retained. Upgrade the database through 010 before starting the new reader.

- Expose separate NixOS reader, Community server and manual administration configurations, managed ODBC, external DSN compatibility and service-scoped credentials.
- Provide public tooling for hash-checked installation of the operator-supplied full unmodified IBM client outside the Nix store.
- Verify the migration manifest on the reader connection, preserve publication locks across reads and bound diagnostic worker cleanup.
- Add publication generations, guarded edition management and native IMPORT with independent verification before first publication. A separate verifier identity and new database grants are mandatory.
- Preserve the HTTP v1 contract. Upgrade only in an offline maintenance window with compatible tools, a protected backup and an isolated restore rehearsal.
- Restore guarded activation and retirement of verified editions with forward migration 010. Keep 001–009 unchanged and use matching 010 administrative tools.

## 0.2.1 — 2026-12-14

- Document release-pinned CLI and NixOS installation, reader configuration, CLI commands and HTTP integration examples. Separate site qualification results from the public API guide.
- Add a documentation index and contributor guide, and check local Markdown links and headings in CI.
- Include the project license in the standalone Rocky package as well as in the deployment bundle.

## 0.2.0 — 2026-12-14

- Qualify independent NixOS and Rocky deployments, direct private web access, and recovery from a verified physical backup. Package the optional local Db2 administration commands in the NixOS generation.
- Replace the Python CLI and importer, shell migration runner and statistics scripts with one installed Rust executable. Preserve API v1, schema 006, existing import receipts and the documented public commands.
- Build and test all production crates against a shared Cargo lockfile.

- Package the read-only API, archive utilities and public CLI for x86_64-linux with a NixOS module.
- Configure the listener, pool, DSN, reader credential and optional demo through validated service settings.
- Query address search, validation, readiness and the active edition through the public CLI.
- Default service queries to the active edition and reject stale pins. The reference school deployment explicitly enables its previous historical browsing behavior.
- Schema 005 records import build information, guards edition chronology, supports explicit rollback and protects the selected and previous editions during resumable cleanup.
- License SwissAddress project code under MIT. Supply the Swiss Post archive and the licensed IBM runtime separately.
- Schema 006 preserves resolved route/locality postcode differences, reports them per edition and rejects unresolved required postcodes. All address queries continue to use the street locality.
