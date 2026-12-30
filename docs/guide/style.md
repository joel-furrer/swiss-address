# Write and check a guide

Write for the person doing the task. Keep qualification history in [engineering records](../reviews/manual-ux.md). Use the [preview procedure](development.md#build-and-preview-the-manual) before review.

## Write a procedure

1. Title the task with the action and object. Use one H1 and descriptive H2s. Keep existing heading links when moving content.
2. State the outcome, version, backend, prerequisites, shell, directory and required identity. Name the target host before changing it.
3. Give ordered actions in short blocks. Separate inspection from publication, deletion, credential rotation or service interruption. Put a visible warning **before** the affected command.
4. Use fenced `bash`, `nix`, `toml` or `sql` examples. Indent by four spaces where the formatter allows. Omit prompts, keep output separate and use `read -rp` or clearly named example values for site inputs. Keep secrets out of commands and the Nix store.
5. Give a visible success test and next step. For failures name the symptom, likely cause, diagnostic, safe response and verification.

## Keep one source

- Use **delivery** for the original Swiss Post ZIP, **edition** for its imported data and **publication** for selecting it for readers. A live process can be unready. A ready database can be empty.
- Use SQLite, PostgreSQL and IBM Db2 in prose. Keep literal values such as `postgres` and `db2` in code.
- For a NixOS example link the repository file and put `<!-- include: examples/nixos/sqlite.nix -->` on its own line. The manual inserts the checked-in source. Update the example and test it instead of copying it.
- Link to a task by name using a relative Markdown link. Put option defaults in the generated reference and keep operational instructions in one guide.
- Label development work unreleased. Check the software revision, lockfile and command flags. Keep historical commands under their original version and preserve the published manual pins.

## Review the rendered page

Use a new browser profile. On desktop and at 320 CSS pixels, try the following without reading the source.

- Choose a backend and find its first import. Can you tell which release it needs?
- Find a setting using search and the menu. Check the value against a built example.
- Follow the backup path for that backend. Identify the safe restore target and the verification step.
- Use Tab, Enter and Escape, both themes and 400% zoom. Inspect focus, headings, link labels, copy buttons, example scrolling and the version switcher. Confirm critical warnings are visible.
- Report the revision, device, task, observed result and any extra steps. Keep browser automation and human observations separate.
