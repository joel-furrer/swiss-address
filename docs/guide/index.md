# Choose an installation

**[Install 0.3.0-rc.1 with an existing Rocky VM](rocky-vm.md)** · [What has passed and what remains open](../reviews/rc1-results.md)

SwissAddress validates Swiss postal addresses and serves search and autocomplete from a local or remote IBM Db2 database. The CLI can also inspect a Swiss Post sorting archive offline. This manual covers the **0.3.0 candidate**, HTTP API **v1** and [migrations through 010](database-administration.md#check-the-010-cutover). The published 0.2.1 examples stay pinned to schema 006. [Software releases](https://github.com/joel-furrer/swiss-address/releases)

| You have | Install | What you need |
| --- | --- | --- |
| An API URL or a sorting ZIP | [CLI](install.md#install-the-cli) | x86_64 Linux with Nix and flakes |
| A managed Db2 LUW instance | [API reader](install.md#serve-an-existing-database) | Dedicated database, IBM client, reader identity and managed endpoint or external DSN |
| A fresh NixOS server and an authorized sorting ZIP | [Standalone installation](../../examples/greenfield/README.md#prepare-the-independent-guest) | Dedicated x86_64 NixOS guest, administrator access, IBM terms and persistent storage |
| A separate writer on a Db2 host | [Dedicated importer](examples.md#dedicated-importer) | Full CLP, writer and table-owner identities, private staging space |

## Plan the standalone host

Use a dedicated, non-production x86_64 guest for the privileged Community container. The independent installation used four vCPUs, 8 GiB RAM and a 52 GiB virtual disk. With one 4.09-million-record edition, guest root usage reached 17.291 GiB during import and 18.192 GiB during a restore into a second database. These readings cover the measured intervals. Plan extra capacity for retained editions, Docker layers, database logs and backup copies. [Independent installation measurements](../qualification.md#isolated-installation-replay) · [Earlier qualification](../acceptance.md#independent-nixos-installation)

Arrange outbound HTTPS for GitHub, the Nix binary cache and IBM Container Registry. Provide console recovery and a non-root administrator with key-based SSH and sudo. Record the management interface and restrict incoming traffic before starting services. Decide where a separate system will retain encrypted backups.

## Licensing and access

SwissAddress ships under the [MIT license](../../LICENSE). Obtain the **Street directory with sorting data** from Swiss Post using your authorized account. Retain its original ZIP and distribution terms. Obtain the Db2 server and matching client from IBM under the terms applicable to your installation. The standalone workflow requires the administrator to record explicit acceptance. Keep datasets, credentials, private keys and backups outside Git and the Nix store. IBM media and binaries require a separate authorized distribution boundary. Use the [full unmodified client](db2-client.md#full-unmodified-installation) outside the Nix store. [Swiss Post download service](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info) · [IBM Community container](https://www.ibm.com/docs/en/db2/12.1.x?topic=deployments-db2-community-edition-docker)

After installation, use [day-to-day operations](operations.md) for readiness, service recovery and backups. The [troubleshooting table](troubleshooting.md) starts from an observed symptom.

## Before evaluating the candidate

Use only an explicitly pinned, reviewed revision. The public build comparison covers application and installer outputs. Native evidence uses a synthetic directory. An independent operator still needs to rehearse the complete deployment, restore and rollback. Read the [known limitations](troubleshooting.md#candidate-release-hold) before a trial.
