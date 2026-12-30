# Search and validate Swiss addresses

<span id="install-and-use-swissaddress"></span>

Use SwissAddress to suggest streets, find entrances and check addresses against a Swiss Post directory. Run it on your own host and query it through the CLI, HTTP API or browser.

[Try sample data](try.md){ .md-button .md-button--primary }
[Make an API request](../api.md){ .md-button }

## Choose a database

<div class="backend-grid" markdown="1">

<section markdown="1">

### SQLite

**One host, one file.** Start here for a small deployment with a single writer. No database server required.

[Start locally](portable.md#start-with-sqlite) · [SQLite on NixOS](sqlite.md)

</section>

<section markdown="1">

### PostgreSQL

**Separate database roles.** Give the API read access and let a dedicated owner manage imports.

[Local server](postgres.md) · [Existing server](postgres-remote.md)

</section>

<section markdown="1">

### IBM Db2

**Existing IBM infrastructure.** Connect a reader to an authorized server or build an isolated Community test guest.

[Connect to Db2](first-address.md) · [Standalone guest](../../examples/greenfield/README.md)

</section>

</div>

SQLite and PostgreSQL are **unreleased**. Stable 0.2.1 and prerelease 0.3.0-rc.1 use Db2 only.

## What to obtain

For [CLI access](install.md#install-the-cli), ask for the private API URL. For real data, [obtain and import the authorized ZIP](datasets.md). Db2 also requires an [entitled IBM client](db2-client.md). Keep the API private. It has no built-in access control.

## Already running SwissAddress?

[Configure a reader](../product.md) · [Back up or upgrade](maintenance.md) · [Troubleshoot a failure](troubleshooting.md) · [Contribute](development.md)
