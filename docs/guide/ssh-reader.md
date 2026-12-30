# Run a NixOS reader over a restricted SSH tunnel

Use this profile when the DBA approves SSH as the encrypted transport to an existing Rocky instance. The NixOS service connects to a local TCP port. Only SSH crosses the private network. The last hop from sshd to Db2 is TCP on Rocky loopback. Record direct Db2 TLS qualification separately.

```mermaid
flowchart TD
    accTitle: The SSH transport boundary
    accDescr: The API and IBM client run on NixOS. Only the SSH connection crosses to Rocky. The Db2 connection on each side uses loopback.
    API[NixOS API and IBM client] -->|127.0.0.1 · 25110| Client[SSH forwarding identity]
    Client -->|pinned host key| Host[Rocky sshd]
    Host -->|127.0.0.1 · 25010| DB[(Dedicated Db2 database)]
```

## Prepare the Rocky endpoint

1. Identify the actual Db2 service name with `db2 get dbm cfg` in the instance owner's profiled Bash shell. Resolve its port with `getent services SERVICE_NAME`. Verify with `ss -lnt`. Preserve the VM firewall and existing instance configuration.
2. Provision a separate non-interactive database reader on the dedicated database. Grant CONNECT, default workload usage, required CLI packages and the published reader views. Confirm effective group and PUBLIC permissions. The SSH forwarding account needs no Db2 grants. Keep writer, verifier and instance-owner credentials on the database host. [Identity and database setup](rocky-vm.md#prepare-or-upgrade-the-schema)
3. Register a dedicated public key for a forwarding-only SSH account. Keep its home and authorized-keys file under administrator control. Restrict the key to the approved client address and the Db2 destination. The example uses documentation addresses. Replace the IP, key and listener port with approved values.

```text
from="192.0.2.20",restrict,port-forwarding,permitopen="127.0.0.1:25010" ssh-ed25519 PUBLIC_KEY
```

### Restrict SSH forwarding

Restrict the SSH account itself to local forwarding. OpenSSH's permission to forward a port also allows remote forwarding unless the server restricts the direction. Put this scoped block **after** the existing global settings and applicable Match blocks. Keep an authenticated administrator session open. Compare `sshd -T -C user=NAME,host=localhost,addr=192.0.2.20` for this account and existing administrators before reloading.

```text
Match User sarcfwd
    AuthenticationMethods publickey
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    AllowTcpForwarding local
    AllowStreamLocalForwarding no
    PermitOpen 127.0.0.1:25010
    PermitListen none
    GatewayPorts no
    MaxSessions 0
    PermitTTY no
    PermitTunnel no
    X11Forwarding no
    AllowAgentForwarding no
```

```bash
sudo sshd -t &&
    sudo systemctl reload sshd
```

## Configure the NixOS host

1. Complete the [full client installation](db2-client.md#explicit-offline-installer). Obtain the Rocky host public key through a verified administrator channel. Compare its fingerprint with `ssh-keygen -lf` on both hosts.
2. Place three files in the root-owned mode-0700 directory `/var/lib/swiss-address-credentials/`. Use mode 0400 and root ownership for each file. Keep these files outside the flake and every Nix build input.

| File | Contents | Unit that receives it |
| --- | --- | --- |
| `known_hosts` | One verified host binding for the exact Rocky name or IP used by SSH | Tunnel |
| `forward_key` | Private key matching the restricted authorized key | Tunnel |
| `reader-password` | One line containing the dedicated Db2 reader password | API |

### Activate and test the tunnel

Use this profile in place of the direct TLS reader. Do not expose a plaintext Db2 port across the network.

Copy the complete [SSH reader module](../../examples/nixos/rocky-ssh-reader.nix) and [external IBM runtime module](../../examples/nixos/ibm-client-runtime.nix) beside the host configuration. Pass the flake inputs through `specialArgs` and add `./rocky-ssh-reader.nix` to the host's module list. Replace the sample host, ports, database and reader. The managed DSN is longer than a Db2 catalog alias. The API and forward bind to loopback. No firewall rule is added.

Build, review, then activate the [existing host flake](first-address.md#build-and-activate). Apply the SSH checks below in place of the direct TLS checks. Both units start at boot. The reader wants the tunnel and starts after the SSH process. Readiness exercises the complete connection. The tunnel reconnects after SSH exits, with keepalives to detect a lost peer.

```bash
systemctl is-active \
    swiss-address-tunnel swiss-address
ss -lnt '( sport = :25110 or sport = :8786 )'
curl -fsS http://127.0.0.1:8786/api/v1/ready
swiss-address edition
```

Expect two loopback listeners and the intended database. [Validate a known entrance](first-address.md#validate-the-first-address). For a planned restart use `sudo systemctl restart swiss-address-tunnel swiss-address` and repeat the checks. Inspect `journalctl -u swiss-address-tunnel -b` for the tunnel lifecycle. If a host key changes, verify the new fingerprint with the operator before replacing the binding and restarting the tunnel. Coordinate credential rotation and restart only the unit consuming the changed file.

## Verify reconnection

During a reader maintenance window, record the restart counter and disconnect the dedicated tunnel process. systemd should reconnect after the configured ten-second delay. Inspect the unit and repeat readiness before validating a known address.

```bash
systemctl show swiss-address-tunnel -p NRestarts
sudo systemctl kill --kill-whom=main \
    --signal=TERM swiss-address-tunnel
sleep 12
systemctl show swiss-address-tunnel \
    -p NRestarts -p ActiveState
curl --fail --retry 6 --retry-all-errors \
    --retry-delay 2 --max-time 10 \
    http://127.0.0.1:8786/api/v1/ready
```

Expect a higher restart count, an active tunnel and the original database name. Confirm a TCP connection under the dedicated Db2 reader authorization on Rocky. The SSH host authenticates the remote endpoint. Direct Db2 TLS requires a separate approved TLS listener, CA and server-side session check.
