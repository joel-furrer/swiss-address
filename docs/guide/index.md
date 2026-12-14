# Choose an installation

SwissAddress validates Swiss postal addresses and serves search and autocomplete from a local IBM Db2 database. The CLI can also inspect a Swiss Post sorting archive offline. This manual covers SwissAddress **0.2.1**, HTTP API **v1** and database schema **006**. [Software releases](https://github.com/joel-furrer/swiss-address/releases)

| You have | Install | What you need |
| --- | --- | --- |
| An API URL or a sorting ZIP | [CLI](install.md#install-the-cli) | x86_64 Linux with Nix and flakes |
| A managed Db2 LUW instance | [API reader](install.md#serve-an-existing-database) | Dedicated database, IBM client, reader identity and DSN |
| A fresh NixOS server and an authorized sorting ZIP | [Standalone installation](../../examples/greenfield/README.md#prepare-the-independent-guest) | Dedicated x86_64 NixOS guest, administrator access, IBM terms and persistent storage |
| A separate writer on a Db2 host | [Dedicated importer](examples.md#dedicated-importer) | Full CLP, writer and table-owner identities, private staging space |

## Plan the standalone host

Use a dedicated non-production guest for the privileged Community container. A previously qualified NixOS 26.05 installation used four vCPUs, 8 GiB RAM and an 80 GiB virtual disk. Its measured root filesystem peak was 19.16 GiB. Allow additional space for edition history, Docker layers, database logs, physical backups and a second restored database. The earlier measurement covers one installation. Check free space before each import or restore. [Qualification measurements](../acceptance.md#independent-nixos-installation)

Arrange outbound HTTPS for GitHub, the Nix binary cache and IBM Container Registry. Provide console recovery and a non-root administrator with key-based SSH and sudo. Record the management interface and restrict incoming traffic before starting services. Decide where a separate system will retain encrypted backups.

## Licensing and access

SwissAddress ships under the [MIT license](../../LICENSE). Obtain the **Street directory with sorting data** from Swiss Post using your authorized account. Retain its original ZIP and distribution terms. Obtain the Db2 server and matching client from IBM under the terms applicable to your installation. The standalone workflow requires the administrator to record explicit acceptance. Keep archives, IBM binaries, credentials, private keys and backups outside Git and the Nix store. [Swiss Post download service](https://www.post.ch/en/customer-center/online-services/zopa/adress-und-geodaten/info) · [IBM Community container](https://www.ibm.com/docs/en/db2/12.1.x?topic=deployments-db2-community-edition-docker)

After installation, use [day-to-day operations](operations.md) for readiness, service recovery and backups. The [troubleshooting table](troubleshooting.md) starts from an observed symptom.
