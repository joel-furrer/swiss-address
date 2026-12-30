# Manual design review

[Issue #20](https://github.com/joel-furrer/swiss-address/issues/20) covers the manual during the software freeze. The baseline is b682664. Findings below come from Chromium, source inspection and agent walkthroughs. They measure the interface and procedures, not human comprehension.

## Evidence and decisions

| Evidence consulted | Application to SwissAddress |
| --- | --- |
| [NN/g reading studies](https://www.nngroup.com/articles/how-people-read-online/) and [link choice](https://www.nngroup.com/articles/information-scent/) describe scanning and the importance of the link label and its context. | Put the backend, task or symptom in the link. Make the release distinction clear before a command. |
| [Diátaxis](https://diataxis.fr/) distinguishes learning, task completion, lookup and explanation. Its [how-to guidance](https://diataxis.fr/how-to-guides/) starts from a goal. | Separate an invented-data exercise from installing a persistent directory. Give API users a short request before listing the complete contract. |
| [Google procedures](https://developers.google.com/style/procedures) and [Microsoft scannable content](https://learn.microsoft.com/en-us/style-guide/scannable-content/) recommend short, ordered actions and navigable long pages. | Identify the shell, host and role before a command. Put the success check and stop conditions beside it. Group option names by area. |
| W3C guidance covers [headings](https://www.w3.org/WAI/tutorials/page-structure/headings/), [320 CSS pixel reflow](https://www.w3.org/WAI/WCAG22/Understanding/reflow.html), [focus visibility](https://www.w3.org/WAI/WCAG22/Understanding/focus-not-obscured-minimum.html) and [link cues](https://www.w3.org/WAI/WCAG22/Techniques/general/G183). | Test keyboard navigation and narrow widths. Keep links recognizable without color. Isolate wide code and tables from the page scroll. |
| [Write the Docs](https://www.writethedocs.org/guide/docs-as-code/) connects documentation to code review. Material supports [navigation](https://squidfunk.github.io/mkdocs-material/setup/setting-up-navigation/), [search weighting](https://squidfunk.github.io/mkdocs-material/setup/setting-up-site-search/) and [code copying](https://squidfunk.github.io/mkdocs-material/reference/code-blocks/). | Keep the pinned build. Render the actual examples, derive options and help from the product, and check links and tasks on the resulting HTML. |

## Product patterns

These comparisons inform local design choices. They do not establish that a particular layout will work for every reader.

- [Tailscale](https://tailscale.com/docs), [Caddy](https://caddyserver.com/docs/) and [Docker](https://docs.docker.com/) give first use, installation and deeper administration separate routes. Keep the synthetic quick start independent of licensed deliveries.
- [Grafana](https://grafana.com/docs/grafana/latest/) distinguishes editions and upgrade work. [PostgreSQL](https://www.postgresql.org/docs/current/index.html) separates the tutorial from server operation and makes [recovery methods](https://www.postgresql.org/docs/current/backup.html) explicit. Keep version selection and recovery choices visible before executing a procedure.
- The [NixOS manual](https://nixos.org/manual/nixos/stable/) separates declarative setup from rollback. [SQLite](https://sqlite.org/docs.html) links concise descriptions to specific interfaces such as [online backup](https://www.sqlite.org/backup.html). Pair the service module with its actual file and distinguish a generation switch from restoring data.
- [Syncthing](https://docs.syncthing.net/intro/getting-started.html) shows recognizable results along the way. Use the synthetic edition and three validation outcomes as checkpoints.

## Baseline

At 390 × 844 the version strip took 143 px. The shared portable page placed SQLite at y=1419, existing PostgreSQL at y=4693 and backups at y=7607. The home page's generic setup and recovery links led to Db2. The option reference put 84 options under one heading. The HTTP page had no copyable request. The 22-row troubleshooting table mixed Nix, networking and server failures. Searching for “Db2 TLS” prioritized a design decision over installation. The Rocky introduction sent users through the import procedure twice.

The design uses six sections, short backend labels and a restrained palette. Those are editorial choices. Keep previous manuals pinned, retain direct paths and measure the resulting routes. Use the [manual checklist](../guide/style.md) for repeatable review.

## Walkthrough results

The comparison used the deployed b682664 site and a locally assembled preview with the same historical pins. At 390 × 844 in Chromium the closed version control took 39 px instead of 143. The API link moved into the first screen. Instead of scanning the shared guide, readers can open a dedicated installation in one link from the development home page. The option reference now has eight sections. The HTTP API begins with a copyable request and a known result.

| Search | Before | First result after |
| --- | --- | --- |
| HTTP 503 | Troubleshooting was fourth | Troubleshooting |
| Db2 TLS | Design decision | IBM client and TLS |
| backup restore | Rocky VM | Backup, restore and upgrades |
| SQLite NixOS | Shared portable guide | Install SQLite on NixOS |
| PostgreSQL backup | Shared portable guide | Backup, restore and upgrades |

The [browser check](../../acceptance/manual-journeys.cjs) follows 12 home links at 320, 390 and 1440 px, checks the API version round trip and exercises keyboard and search behavior. Compare old article fragment IDs with the new rendered articles when renaming headings. The preview retained all 251 previous heading and compatibility IDs. Separate reviews caught offscreen keyboard focus during drawer transitions, a reader-only dependency in the IBM setup instructions and an unsafe trust boundary in a manual backup transfer. Check the [linked work](https://github.com/joel-furrer/swiss-address/issues/20) for revision-specific results.

For a short human check, ask someone unfamiliar with the site to choose a manual, try a synthetic address, find the reader credential option and choose the right recovery procedure for a PostgreSQL dump. Repeat one task by keyboard at high zoom. Record the first wrong turn, unclear command or missing success condition. Keep these observations separate from software release acceptance.
