# SwissAddress

SwissAddress imports the Swiss Post sorting directory into IBM Db2 and serves edition-aware address search, autocomplete and validation from Rocky Linux.

## Use the deployed directory

From the workstation, open an SSH tunnel and leave it running while using the directory:

```bash
ssh -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ExitOnForwardFailure=yes -N -L 8786:127.0.0.1:8786 swiss-address-vm
```

Open [the postal directory](http://127.0.0.1:8786/). Search by postcode or locality and optionally a street prefix and house number. For exact validation, supply postcode, locality and street. Leave the house field empty to check a building with no house designation. Results include the canonical locality, street and source building ID. The web client pins its first published edition for the page session.

| HTTP GET route | Parameters and result |
| --- | --- |
| `/api/v1/ready` | Verifies the database connection and reader identity, and reports whether an edition is published. |
| `/api/v1/edition` | Current edition metadata. An optional `version` on directory queries selects a previously published archive SHA-256. |
| `/api/v1/autocomplete` | `kind=locality&prefix=La` or `kind=street&postcode=1000&prefix=Ru`. Returns up to 12 distinct suggestions. |
| `/api/v1/search` | `postcode` or `locality`, optional `street` and `house`. Returns up to 20 deterministic candidates and a truncation flag. |
| `/api/v1/validate` | `postcode`, `locality`, `street`, optional `house`. Returns `none`, `unique` or `multiple` and the selected edition. |

Matching is case-insensitive and accent-sensitive. Prefixes treat SQL wildcard characters literally. Exact locality matching includes addressable type-2 aliases. Search can discover alternative street names. Exact validation accepts official street forms and the guide's documented French-language exception in Biel/Bienne. API errors distinguish invalid requests (400), unknown versions (404) and unavailable database/capacity (503). Ordinary consumers have read-only access to published editions. [Import and recovery](ingest/README.md) · [Operations](docs/operator-setup.md) · [Delivery acceptance](docs/acceptance.md) · [Current status](STATUS.md)

## Development

On x86_64-linux with Nix and the `nix-command` and `flakes` features enabled, enter the locked shell with `nix develop --no-update-lock-file`. The first run needs access to the pinned inputs and the Nix package cache or build dependencies. Alternatively, review `.envrc` and run `direnv allow` if you use direnv.

- `just setup` installs the pre-commit and commit-msg stages in the current checkout. Rerun it after changes to the gates, their tools, or the root ignore rules. The installed hooks use the pinned tools outside the shell too.
- `just fmt` formats Nix and Rust files. `just lint` rejects tracked paths covered by the project's root `.gitignore` and scans staged changes with Gitleaks.
- `just test` builds and tests the Rust application, exercises the toolchain and runs repository-gate tests in disposable Git repositories.
- `just coverage` runs the application tests with the pinned LLVM coverage tools and reports covered/mapped lines separately for production code in `src/` and for inline unit tests. Both unit and integration tests exercise the production code.
- `just check` runs the index checks and locked flake checks, including formatting and tests. Stage intended new flake sources before evaluation.
- `nix develop --no-update-lock-file -c just ci` also audits the history reachable from the checked-out HEAD. Use a full clone.

These commands work without the local upstream PDF and ZIP. Keep source archives under the ignored `data/` directory.

Both operational procedures are in the [runner and CHADDRT operator setup](docs/operator-setup.md).

## Reviewing a change

Within the locked shell, run `repository-check history --base "$base" --head "$head"` with the reviewed Git revisions. It checks all introduced commits, their tracked paths, and added content, including merge diffs. A full audit reports the single historical bootstrap message at `439b4fb612973ead2fa6964401ee1f3f4668b2e3`. A range audit rejects every invalid message in the range.

Pass the current PR title to `repository-check title` on standard input. Immediately before an authorized squash merge, validate the exact final subject and body with `repository-check message < message.txt`, then submit that message against the reviewed head. Review scope meaning and imperative English in the diff review. Audit the resulting old-main to new-main range after integration. Forgejo status checks and merge settings are managed separately.

## Inspect a sorting directory

Run `nix run --no-update-lock-file . -- inspect path/to/member.csv`, or pass `-` to read the original member bytes from standard input. Input is Windows-1252 with semicolons and CRLF. A read or validation failure returns a nonzero status and a one-based record number. The command emits edition metadata and counts after reaching EOF.

The inspector validates the lexical shape and required values of all 74 fields, and exposes typed identifiers and relationships for all nine record kinds. Both inspection commands report row-local edition counts for undocumented locality aliases, zero agglomeration codes, absent house designations, suffix-only buildings and routes with two zero postal codes. These counters require constant space and are emitted after successful inspection. Use the discovery profile for cross-record relationships. Run `nix develop --no-update-lock-file -c just test` for the application, Rust toolchain and repository checks.

For an original local ZIP, run `nix run --no-update-lock-file . -- inspect-archive data/raw/Post_Adressdaten-20261006.zip`. This command checks a single regular sorting-directory member and reports SHA-256 for both the archive and the uncompressed bytes. The ZIP32 profile accepts stored or deflated data under a flat name matching `Post_AdressdatenYYYYMMDD.csv`. Limits are 64 MiB for the compressed snapshot, 512 MiB for the streaming member and 4 KiB per physical record. The snapshot binds validation and the archive digest to the same bytes. The inspector accepts classic single-disk ZIP32, a single contiguous member, DOS or Unix attributes and a central directory up to 4 KiB. Data descriptors and archive comments are outside this profile. The effective date comes from the type 00 header and can differ from the date in the member name.

Rust import consumers can use `SortingReader::next_record` to borrow one validated row at a time. `fields()` preserves every lexical field, and `projection()` exposes the edition-scoped identifiers and relationships for that row type. Handle each read error and consume the member through EOF before accepting its contents.

Build the [standalone Rocky Linux 9 inspector](docs/feasibility/rocky-inspector.md) with `nix build --no-update-lock-file .#rocky-inspector`.
