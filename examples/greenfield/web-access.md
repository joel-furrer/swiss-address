# Web access on a private NixOS VM

Start with an SSH tunnel for any backend. The API has no built-in authentication. HTTPS protects transport, so enforce authorization separately. A headless reader serves only the API. Enable the demo for the browser at `/`.

The direct HTTP and private HTTPS examples below use the standalone Db2 guest's flake, locked Nixpkgs and iptables firewall. For other deployments see the [loopback proxy module](../../docs/guide/examples.md#network-boundaries).

| Mode | Browser URL in this example | Guest listener |
| --- | --- | --- |
| Loopback with SSH forwarding (default) | `http://127.0.0.1:18786/` | Axum on `127.0.0.1:8786` |
| Direct private HTTP | `http://192.168.56.109:8786/` | Axum on `192.168.56.109:8786` |
| Private reverse proxy | `https://swiss-address.example.test/` | Nginx on the host-only address, Axum on loopback |

## Loopback with SSH forwarding

Use a reader on `127.0.0.1:8786`, including the stock `postdata` configuration. Configure key-based SSH for your guest and verify its host key first. The SSH session authenticates the workstation and encrypts HTTP traffic between it and the guest. On the workstation run:

```bash
read -rp 'Verified SSH destination (user@host or configured alias): ' guest
ssh -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ExitOnForwardFailure=yes \
  -N -L 127.0.0.1:18786:127.0.0.1:8786 "$guest"
```

Open <http://127.0.0.1:18786/api/v1/ready> while the session is open. Expect `ready` and, after import, `published` to be true. For the demo open <http://127.0.0.1:18786/>. Close the tunnel with Ctrl+C.

## Establish the private address first

Direct HTTP and Nginx bind a specific guest address. Set up and test that address while SwissAddress still uses the default loopback listener. If the guest already has a working static address or DHCP reservation, skip to the second-login check in step 3.

1. At the guest console, open root Bash. Use `ip -br link`, `ip -br -4 address` and `ip -4 route` to identify the private adapter and the outbound adapter. Obtain the private address, prefix length and allowed client address from the network administrator. A manually assigned address must be reserved for this guest and outside the dynamic pool. Keep a console session open throughout the change.
2. On a host using scripted NixOS networking, edit the existing `/etc/nixos/configuration.nix` to configure the private adapter. Merge the following settings into the module, replacing the interface, address and prefix with the assigned values. Keep the outbound adapter's existing DHCP or static configuration. For NetworkManager or systemd-networkd use the host's existing network configuration mechanism.

    ```nix
    networking.interfaces.enp0s3 = {
      useDHCP = false;
      ipv4.addresses = [
        {
          address = "192.0.2.10";
          prefixLength = 24;
        }
      ];
    };
    ```

    In guest console root Bash, switch the loopback configuration and verify the new address and route. The management SSH firewall in `modules/foundation.nix` must admit your private interface.

    ```bash
    read -rp 'Private interface: ' iface
    read -rp 'Assigned private IPv4 address and prefix (IP/prefix): ' cidr
    nixos-rebuild switch --flake path:/etc/nixos#postdata
    ip -4 -o address show dev "$iface"
    ip -4 route
    ```

    If the old DHCP address was removed and the new address is missing, inspect `systemctl status "network-addresses-$iface.service"` and `journalctl -b -u "network-addresses-$iface.service"` on the guest console. For the scripted NixOS configuration above, start or restart that interface’s static-address unit with `systemctl restart "network-addresses-$iface.service"`. Recheck the assigned address and the separate outbound route. Keep the API on loopback until access is verified.

3. From guest console Bash confirm the exact address appears and read the SSH host-key fingerprint. Set `iface` and `cidr` as above if you skipped the address change.

    ```bash
    ip -4 -o address show dev "$iface" | awk '{print $4}' | grep -Fx -- "$cidr"
    ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
    ```

    From a **second workstation Bash session**, log in to the new address using the authorized account and private key. Verify the fingerprint against the guest console when enrolling this address in known hosts. Stop on an unexpected key. A successful login should print the guest host name.

    ```bash
    read -rp 'Authorized user@private-address: ' guest
    ssh -o ForwardAgent=no -o HostKeyAlgorithms=ssh-ed25519 -o StrictHostKeyChecking=ask "$guest" hostname
    ssh -o ForwardAgent=no -o StrictHostKeyChecking=yes "$guest" hostname
    ```

Once both SSH checks succeed, select one of the web modes below in a separate generation.

## Direct private HTTP

In guest Bash run `ip -br link`, `ip -br -4 address` and `ip -4 route`. Match the interface MAC to the hypervisor's private adapter and identify the default route separately. On the workstation, use its network settings to find the client address on that private network. The table shows example addresses. Substitute your guest's stable private address and your authorized client's source address before applying either web module.

Add `./modules/web-private.nix` to the `nixosConfigurations.postdata = guest [ ... ]` list in `/etc/nixos/flake.nix`. The [direct-access module](modules/web-private.nix) binds Axum to the guest's host-only IPv4 address and permits TCP 8786 from the workstation's `/32` on that interface. HTTP is plaintext, and allowed clients can use the demo and API without an application login. Keep this mode on a trusted private network. Set the module's address, interface and workstation source for your installation. Use a stable guest address or DHCP reservation. Leave NAT port forwarding empty.

```bash
sudo nixos-rebuild switch --flake path:/etc/nixos#postdata
```

In workstation Bash, enter the private IPv4 address configured above. Open the printed browser URL. The CLI and curl should report a ready database and the current edition after import. New guest login shells receive the matching `SWISS_ADDRESS_API_URL` automatically.

```bash
read -rp 'Guest private IPv4 address: ' address
base=http://$address:8786
printf 'Browser URL: %s/\n' "$base"
swiss-address health --url "$base/api/v1"
curl --noproxy '*' -fsS "$base/api/v1/edition"
```

## Private reverse proxy with TLS

Use `./modules/web-proxy.nix` as the single optional web module in the same `postdata` list. The [Nginx example](modules/web-proxy.nix) keeps Axum on its default loopback address, redirects private HTTP port 80 to HTTPS on 443, and proxies demo assets and API requests to the native server. Both listeners bind to the host-only IPv4 address. The firewall admits the specified workstation on those two ports. The dedicated proxy disables access logging so address query strings stay out of its access log.

1. On the guest, set the module's interface, guest address and allowed client address. For a different DNS name set `serverName` inside the existing `virtualHosts."swiss-address.example.test"` block. Keep the attribute key so the [shared proxy](../nixos/proxy.nix) configuration continues to apply. Configure private DNS or the workstation's hosts file so the name resolves to that guest address. Keep console or SSH access open.
2. Obtain a server certificate for that DNS name with its complete chain and matching private key. Transfer them over an authenticated channel to root-only staging outside the Nix store. Configure the workstation's browser and curl to trust the issuing CA. For the v0.2.1 CLI with a private CA, use the authenticated SSH forwarding mode above.
3. In **guest root Bash**, after adding the proxy module to the host flake and before the first switch, stage the certificate files. A new host can lack a local `nginx` group until activation. Read its numeric GID from the evaluated host configuration. The example below uses the module's default file paths and checks those destinations are unused.

    ```bash
    set -euo pipefail
    cd /etc/nixos
    gid=$(nix eval --json path:/etc/nixos#nixosConfigurations.postdata.config.users.groups.nginx.gid)
    [[ $gid =~ ^[0-9]+$ ]]
    read -rp 'Absolute path to staged full certificate chain: ' chain
    read -rp 'Absolute path to staged private key: ' key
    [[ $chain == /* && $key == /* && -s $chain && -s $key ]]
    tls=/var/lib/swiss-address-tls
    test ! -e "$tls/fullchain.pem"
    test ! -e "$tls/key.pem"
    install -d -o root -g "$gid" -m 0750 "$tls"
    install -o root -g "$gid" -m 0644 -- "$chain" "$tls/fullchain.pem"
    install -o root -g "$gid" -m 0640 -- "$key" "$tls/key.pem"
    nixos-rebuild build --flake path:/etc/nixos#postdata
    nixos-rebuild switch --flake path:/etc/nixos#postdata
    systemctl is-active nginx swiss-address
    ```

4. In **workstation Bash** as an authorized client, enter the DNS name and check the redirect, demo and API. The redirect must point to the matching HTTPS name, the demo must return HTML, and readiness must report `ready: true`. If the private CA is installed only in a file, add `--cacert /path/to/ca.pem` to both HTTPS requests. Diagnose a failure with the [TLS troubleshooting table](../../docs/guide/troubleshooting.md).

    ```bash
    read -rp 'Private DNS name in the server certificate: ' host
    curl --head "http://$host/"
    curl --fail --silent --show-error "https://$host/" --output /dev/null --write-out '%{content_type}\n'
    curl --fail --silent --show-error "https://$host/api/v1/ready"
    ```

For renewal, use your certificate manager to replace the chain and key at the configured paths, retaining their ownership and modes. Run `systemctl reload nginx` in guest root Bash and repeat the workstation checks.

## Verify the boundary

After switching or rebooting, check `ss -lnt` and `sudo iptables -S nixos-fw` on the guest. Direct mode should show the app only on the host-only address. Proxy mode should show Nginx there and the app on loopback. In each mode Db2's published host port remains `127.0.0.1:50000`. Leave the web and database ports out of global `allowedTCPPorts`. Existing private backup scripts or clients that call the old loopback HTTP URL need the direct endpoint when using direct mode.
