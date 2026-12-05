# SwissAddress

SwissAddress is an analysis-first Rust and IBM Db2 project for Swiss postal address data.
See [STATUS.md](STATUS.md) for the current task and [AGENTS.md](AGENTS.md) for project instructions.

## Development

On x86_64-linux with Nix and the `nix-command` and `flakes` features enabled, enter the locked shell with `nix develop --no-update-lock-file`. The first run needs access to the pinned inputs and the Nix package cache or build dependencies. Alternatively, review `.envrc` and run `direnv allow` if you use direnv.

- `just fmt` formats the repository's Nix files.
- `just test` checks the pinned Rust tools together against a temporary, dependency-free library.
- `just check` checks the flake, formatting, and toolchain. Stage new source files before checking a Git-backed flake.
- `nix develop --no-update-lock-file -c just ci` runs the same checks from outside the development shell.

These commands work without the local upstream PDF and ZIP. Keep source archives under the ignored `data/` directory.
