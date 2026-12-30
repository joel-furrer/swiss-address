# Deployment examples

Combine one reader with the [host flake](install.md#configure-a-declarative-host). Choose [SQLite](sqlite.md), [local PostgreSQL](postgres.md), [remote PostgreSQL](postgres-remote.md) or an [existing Db2 server](first-address.md). Each guide includes its complete module. See the [application settings](../product.md) for runtime configuration.

## Network boundaries

The [optional proxy](../../examples/nixos/proxy.nix) composes with a reader. It serves `swiss-address.example.test` over HTTPS on loopback with the certificate chain and key under `/var/lib/swiss-address-tls`. Set the vhost's `serverName` for your certificate, provision the private key outside the store and keep it readable only by the authorized proxy. No ACME or firewall rule is added. The proxy accepts local GET and HEAD, strips client headers and bodies, fixes upstream host and scheme, limits bodies to 1 KiB and bounds connect, send and read waits. Access logging is disabled and error logging restricted. Keep URLs out of upstream logs, traces and monitoring too.

Use an authenticated tunnel or enforce site authentication and ACLs before granting wider access. The [private HTTP](../../examples/greenfield/modules/web-private.nix) and [private HTTPS](../../examples/greenfield/modules/web-proxy.nix) examples demonstrate interface and CIDR policy. [Network configuration and verification](../../examples/greenfield/web-access.md)

For a loopback HTTPS proxy, save [proxy.nix](../../examples/nixos/proxy.nix) next to the reader and include `./proxy.nix` in the host's `modules` list. Review other virtual hosts for port conflicts. After switching, check the configured hostname locally with its trusted CA.

<!-- include: examples/nixos/proxy.nix -->

```bash
curl -fsS --resolve swiss-address.example.test:443:127.0.0.1 \
    https://swiss-address.example.test/api/v1/ready
```

Expect `ready` and `published` to be true after import. A certificate error must stop the request. HTTPS protects transport. It grants no user permissions.

## Db2 modules and CLI-only hosts

The example files travel with the input revision. Use them directly with `specialArgs = { inherit inputs; };` or import the public modules and supply equivalent site settings. For the remote reader the interface is `inputs.swiss-address.nixosModules.default` and `services.swiss-address.enable = true`. Administrative capabilities share that namespace and work with the API disabled. The independent server uses `nixosModules.db2` and `services.swiss-address-db2`.

| Deployment | Module within the input | Site decision |
| --- | --- | --- |
| CLI only | [examples/host/cli.nix](../../examples/host/cli.nix) | Installs the full package without any service. |
| SSH forward | [rocky-ssh-reader.nix](../../examples/nixos/rocky-ssh-reader.nix) and its [IBM runtime](../../examples/nixos/ibm-client-runtime.nix) | Copy these examples from the manual revision. Configure the two loopback ports and restricted identities. [Procedure](ssh-reader.md) |
| Managed TCP | [remote.nix](../../examples/nixos/remote.nix) | POSTDATA on db2.internal.example.ch:50000, CHADDRR and `/opt/ibm/db2/V12.1/lib64/libdb2o.so`. Use plaintext only on an approved protected transport. |
| Managed TLS | [remote-tls.nix](../../examples/nixos/remote-tls.nix) | TLS listener 50001, name on server certificate and `/etc/ssl/swiss-address/db2-ca.pem`. Requires the same entitled adapter and reader file. |
| Existing external DSN | [examples/nixos.nix](../../examples/nixos.nix) | Operator-managed IBM instance, profile, library paths and SwissPost DSN. Legacy options remain supported. |
| Community database only | [db2.nix](../../examples/nixos/db2.nix) | Dedicated non-production Docker host, loopback, no API. |
| Combined | [combined.nix](../../examples/nixos/combined.nix) | Same managed reader on loopback, instance and separate manual provisioning, migration and import units. |
| Full demo with existing image-derived client | [Greenfield guest](../../examples/greenfield/README.md#prepare-the-independent-guest) | Host-specific policy, pinned server and matching external profile. |

Managed TLS generates exactly one endpoint with SSL and Basic hostname verification. A trust or hostname error must fail readiness without a plaintext retry. Check profile/catalog precedence, incorrect CA, incorrect name and plaintext-port rejection before use. The examples and generated settings have public configuration tests. The [full unmodified client](db2-client.md#full-unmodified-installation) passed earlier local and remote TLS controls on isolated 12.1.5 guests. Repeat them for the target server and trust configuration. The TLS example supplies no client installation.

## Credentials

For manual Db2 reader deployments install a root-owned 0400 or 0600 file at `/run/secrets/swiss-address-db` before startup, including after every reboot. systemd copies it through `LoadCredential`. Replace it atomically when rotating, coordinate the changed Db2 password and restart `swiss-address.service`. Confirm readiness. Never supply a Nix path literal or read the file in Nix.

For [sops-nix](https://github.com/Mic92/sops-nix) import the host's provider module, set `sops.defaultSopsFile` to the encrypted file containing `swiss-address-db` and select [sops.nix](../../examples/nixos/sops.nix). For [agenix](https://github.com/ryantm/agenix) import its module, set `age.secrets.swiss-address-db.file` to the encrypted file and select [agenix.nix](../../examples/nixos/agenix.nix). Each example includes the TLS reader. Supply the host decryption identity independently and ensure decryption completes before service start. Public tests check the path and mode contract with synthetic options. They do not install a provider or decrypt a secret.

## First local installation

1. Use only the documented non-production [Community profile](db2-server.md). After accepting the applicable terms yourself, set `services.swiss-address-db2.acceptLicense = true;` on the host. Declare the actual mounted filesystems and `storage.mountPoints`. Supply the protected instance environment at `/run/secrets/db2-bootstrap` and a distinct reader file at `/run/secrets/db2-reader`. The combined API receives only the latter. The migration owner CHADDRM, writer CHADDRW and separate verifier CHADDRV authenticate locally. Restrict Docker access to trusted administrators.
2. Build and activate the host configuration. For a combined host install the entitled full client and configure its [service-scoped environment](db2-client.md#full-unmodified-installation) first. Install the public CLI separately for operator commands. `services.swiss-address.package` selects the API and native administration executable. Container administration mounts the server flake’s own full package. Pin both to the same reviewed implementation and verify both identities before cutover. Prepare the digest-pinned image with `postdata-instance preload` while connected, or verify its complete digest reference on a preseeded engine. Check mounts and run `postdata-instance prepare-storage`. On **new, empty storage only**, run `postdata-instance initialize`. Check `systemctl status docker-postdata` and instance health. Stop here for an instance-only installation. For existing data follow [adoption](db2-server.md#initialize-start-and-adopt).
3. On a fresh combined host explicitly run `systemctl start swiss-address-provision`, check success, then `systemctl start swiss-address-migrate`. For development and 0.3.0-rc.1 check [all ten ledger and seal pairs](database-administration.md#check-the-010-cutover) for migrations 001–010, directory status and roles. Verify `/api/v1/ready` on the local reader with an empty database before publishing. Never replay provisioning after a failure without reconciliation.
4. Stage the approved archive as described below and start `swiss-address-import`. Verify `swiss-address edition` against its SHA-256 and run known queries. Reboots reuse the pinned local image, persistent receipt and storage. Check runtime secret delivery and health on each boot. Initialization, provisioning and migrations are separate operator actions. Software upgrades require an approved [upgrade and recovery window](database-administration.md).

## Administrative selections

Each file below imports [administration.nix](../../examples/nixos/administration.nix) for the admitted local POSTDATA container. They compose on one host and share the instance prerequisites above. Import only the desired capabilities. No API is required. The timers are absent unless configured.

| Module | Invocation or explicit policy |
| --- | --- |
| [provision.nix](../../examples/nixos/provision.nix) | `systemctl start swiss-address-provision` on an empty instance with `/database/data` |
| [migrate.nix](../../examples/nixos/migrate.nix) | `systemctl start swiss-address-migrate` as an approved owner operation after backup and draining |
| [import.nix](../../examples/nixos/import.nix) | `systemctl start swiss-address-import` for the staged file |
| [scheduled-import.nix](../../examples/nixos/scheduled-import.nix) | Sunday 02:00 host time. Supply `services.swiss-address.importer.expectedSha256` for each reviewed edition. |
| [statistics.nix](../../examples/nixos/statistics.nix) | `systemctl start swiss-address-statistics` for owner maintenance |
| [backup.nix](../../examples/nixos/backup.nix) | `systemctl start swiss-address-backup` during an idle window. Set `services.swiss-address.backup.calendar` only for an approved schedule, for example `Sat *-*-* 01:00:00`. |
| [restore.nix](../../examples/nixos/restore.nix) | Separate, empty initialized guest only. Supply `services.swiss-address.recovery.backupSet` and `.timestamp` from the verified backup. After separate authorization start `swiss-address-restore-database` for POSTDR. |

To add backup to the combined host, include `backup.nix` and explicitly authorize `services.swiss-address.backup.stopUnits = [ "swiss-address.service" ];` if it may interrupt that reader. Exclude other clients and writers, reserve capacity and monitor completion. Check service recovery, preserve the previous verified set and transfer the new set off-host under encryption. [Backup verification and isolated restore](database-administration.md#offline-backup-and-isolated-restore)

## Dedicated importer

For a native database host use [examples/nixos-importer.nix](../../examples/nixos-importer.nix). Supply local identities, the full CLP, IBM instance, alias and ODBC configuration. Review the fixed-target writer-to-owner statistics delegation. For a container database host select `import.nix` alone. Neither path qualifies off-host importing.

Stage the intact authorized ZIP outside the store and verify its provenance, digest and effective date. The native example uses `/srv/swiss-address/incoming/sorting.zip`. The container example maps `/srv/postdata/incoming/sorting.zip` to `/incoming/sorting.zip`. Keep it readable only to authorized users and publish the completed file by atomic rename. A successful native Db2 IMPORT validates and publishes the edition immediately. Check `systemctl show swiss-address-import -p Result` and verify the edition independently. On interruption retain work and reconcile the receipt before retry. [Staging and recovery](datasets.md)
