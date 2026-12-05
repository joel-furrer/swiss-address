# SwissAddress

SwissAddress is an analysis-first Rust and IBM Db2 project for Swiss postal address data.
See [STATUS.md](STATUS.md) for the current task and [AGENTS.md](AGENTS.md) for project instructions.

## Development

On x86_64-linux with Nix and the `nix-command` and `flakes` features enabled, enter the locked shell with `nix develop --no-update-lock-file`. The first run needs access to the pinned inputs and the Nix package cache or build dependencies. Alternatively, review `.envrc` and run `direnv allow` if you use direnv.

- `just setup` installs the pre-commit and commit-msg stages in the current checkout. Rerun it after changes to the gates, their tools, or the root ignore rules. The installed hooks use the pinned tools outside the shell too.
- `just fmt` formats Nix files. `just lint` rejects tracked paths covered by the project's root `.gitignore` and scans staged changes with Gitleaks.
- `just test` runs the offline Rust toolchain probe and positive and negative repository tests in disposable Git repositories.
- `just coverage` runs the application tests with the pinned LLVM coverage tools and reports line and region coverage. The summary includes inline unit tests.
- `just check` runs the index checks and locked flake checks, including formatting and tests. Stage intended new flake sources before evaluation.
- `nix develop --no-update-lock-file -c just ci` also audits the history reachable from the checked-out HEAD. Use a full clone.

These commands work without the local upstream PDF and ZIP. Keep source archives under the ignored `data/` directory.

## Reviewing a change

Within the locked shell, run `repository-check history --base "$base" --head "$head"` with the reviewed Git revisions. It checks all introduced commits, their tracked paths, and added content, including merge diffs. A full audit reports the single historical bootstrap message at `439b4fb612973ead2fa6964401ee1f3f4668b2e3`. A range audit rejects every invalid message in the range.

Pass the current PR title to `repository-check title` on standard input. Immediately before a user-approved squash merge, validate the exact final subject and body with `repository-check message < message.txt`, then submit that message against the reviewed head. Review scope meaning and imperative English in the diff review. Audit the resulting old-main to new-main range after integration. Forgejo status checks and merge settings are managed separately.

## Inspect a sorting-directory member

Run `nix run --no-update-lock-file . -- inspect path/to/member.csv`, or pass `-` to read the original member bytes from standard input. Input is Windows-1252 with semicolons and CRLF. A read or validation failure returns a nonzero status and a one-based record number. The command emits edition metadata and counts after reaching EOF.

The inspector validates the lexical shape and required values of all 74 fields, and constructs typed header and building records. Use the discovery profile for cross-record relationships. Run `nix develop --no-update-lock-file -c just test` for the application, Rust toolchain and repository checks.

Rust import consumers can use `SortingReader::next_record` to borrow one validated row at a time. `fields()` preserves every lexical field, and `projection()` exposes the edition-scoped identifiers and relationships for that row type. Handle each read error and consume the member through EOF before accepting its contents.
