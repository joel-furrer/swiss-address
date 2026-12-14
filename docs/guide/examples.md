# Deployment examples

Use the [declarative host procedure](install.md#configure-a-declarative-host) for CLI, reader and writer hosts. Use the [independent guest](../../examples/greenfield/README.md#prepare-the-independent-guest) for a local Db2 instance. Its host flake retains the machine's existing hardware and boot configuration.

| Configuration | Starting files and operator settings | Verify after activation |
| --- | --- | --- |
| CLI only | [Host flake](../../examples/host/flake.nix), [lock](../../examples/host/flake.lock), [CLI module](../../examples/host/cli.nix) and your existing configuration | `swiss-address --version` |
| Existing database, headless API | Add the [reader module](../../examples/nixos.nix). Set database, DSN, IBM installation and instance paths. Supply the reader credential at runtime. The service selects the asset-free package by default. | `swiss-address health` succeeds. The API responds at `/api/v1/ready`. |
| Standalone server with demo | [Locked guest](../../examples/greenfield/README.md), including local Db2, full package, IBM client and private reader credential | After import, `swiss-address edition` returns the delivery digest. Open the forwarded root URL in a browser. |
| Private HTTP | Add [web-private.nix](../../examples/greenfield/modules/web-private.nix) to the guest's modules. Replace the illustrative address, interface and allowed client CIDR. Use a trusted network. | From the allowed client, fetch readiness. From other interfaces the application port should be unreachable. |
| Nginx and HTTPS | Add [web-proxy.nix](../../examples/greenfield/modules/web-proxy.nix). Configure the DNS name, address, interface, client CIDR, full certificate chain and private key. | HTTP redirects to HTTPS. With a trusted CA, HTTPS serves the demo and API. |
| Dedicated importer | Add the [writer module](../../examples/nixos-importer.nix) on a host with a local Db2 instance and OS identities. Supply the intact ZIP, protected working space and CLP. | The import unit is idle after rebuild. Only an explicit start runs an import. |

The locked example check evaluates the CLI, existing-server reader, standalone, private-access, proxy/TLS and importer configurations. The [independent qualification](../qualification.md) records the modes exercised on the fresh guest. The [earlier qualification](../acceptance.md#declarative-nixos-writer) records the live dedicated writer test. For the headless reader with a remote Db2 server, supply your own server and IBM client configuration.

## Dedicated importer

1. In root Bash on the writer, save the linked writer module as `/etc/nixos/writer.nix` and add `./writer.nix` to the host module list. Configure the existing database alias, CLP directory, instance, and absolute path of the ZIP. Confirm the instance profile and ODBC entry with the DBA. The restricted helper invokes statistics as the table owner.
2. Build and switch the named host generation. Run `systemctl cat swiss-address-import` and verify its user, database, archive and state directory. Keep the archive readable only to authorized identities.
3. When the archive is eligible, use `systemctl start swiss-address-import` in a maintenance window. Check `systemctl show swiss-address-import -p Result` for `success` and inspect the edition through the reader. On failure preserve its private work directory. [Import recovery](datasets.md)

## Network boundaries

Default access uses an authenticated SSH tunnel. Direct mode authorizes clients through the network ACL. TLS authenticates the server and encrypts traffic. Add a separate access control layer if users must authenticate individually. Docker administration and the privileged Db2 container confer guest-level authority. Restrict both to administrators and keep the published Db2 port on loopback. [Network configuration and verification](../../examples/greenfield/web-access.md)
