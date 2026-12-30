# Install and use SwissAddress

SwissAddress searches and validates postal addresses against a complete edition of the Swiss Post street directory. This development manual covers HTTP API v1, [SQLite and PostgreSQL](portable.md) and Db2 schema 010. The tagged Db2 walkthroughs apply to **0.3.0-rc.1**. The executable prints `0.3.0`. [Prerelease downloads and checksums](https://github.com/joel-furrer/swiss-address/releases/tag/v0.3.0-rc.1) · [Release acceptance](../reviews/rc1-results.md)

| What you want to do | Where to start |
| --- | --- |
| Start without IBM software | [SQLite or PostgreSQL](portable.md) · [Backup and restore](portable.md#back-up-and-restore) |
| Install on a NixOS laptop with an existing Db2 server | [First NixOS installation](first-address.md#install-on-nixos), then [direct Db2 TLS](first-address.md#connect-the-remote-reader) or [restricted SSH](ssh-reader.md) |
| Install where Db2 already runs on Rocky 9 | [First Rocky installation](first-address.md#install-on-rocky-linux) |
| Set up a database and load the directory | [Prepare the database](first-address.md#prepare-a-dedicated-database), then [import the first delivery](first-address.md#import-the-first-delivery) |
| Try an existing service | [Validate an address](first-address.md#validate-the-first-address) or [open the browser](first-address.md#use-the-browser) |
| Recover an installation | [Troubleshoot by symptom](troubleshooting.md) or [restore a backup](operations.md#back-up-transfer-and-restore) |
| Develop a client or change the code | [HTTP contract](../api.md), [workspace map](../architecture.md#rust-packages-and-ownership), [contributor setup](../../CONTRIBUTING.md) |
| Assess a deployment | [Architecture](../architecture.md), [platforms and packages](platforms.md), [release gates](../reviews/rc1-results.md#remaining-actions-on-769b019) |

## What to obtain

1. **For a CLI or browser**, obtain the URL of an authorized SwissAddress service. Local archive inspection needs only the CLI and the original ZIP.
2. **For a Db2 reader**, obtain an x86-64 Linux host, the full entitled IBM client, a compatible database with reader grants, and the approved connection and trust settings. [Client installation](db2-client.md#full-unmodified-installation)
3. **For Db2 imports**, obtain an authorized original **Street directory with sorting data**, its independently recorded digest, and protected space for spools, Db2 logs, retained editions and backups. Keep the ZIP, backups and IBM installation in private custody. [Swiss Post download service](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info) · [Database administration](database-administration.md)

A new standalone database host has different licensing, storage and network prerequisites. Its measured guest configuration and capacity planning are in the [standalone guide](../../examples/greenfield/README.md). The 0.2.1 host examples explicitly pin the earlier schema 006 release.
