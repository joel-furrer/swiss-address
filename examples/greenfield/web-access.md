# Web access on a private NixOS VM

SwissAddress serves the demo at `/` and the API at `/api/v1/` from the same Axum listener. Choose the access mode for your deployment. These examples use the greenfield flake, its locked Nixpkgs and its iptables firewall.

| Mode | Browser URL in this example | Guest listener |
| --- | --- | --- |
| Loopback with SSH forwarding (default) | `http://127.0.0.1:18786/` | Axum on `127.0.0.1:8786` |
| Direct private HTTP | `http://192.168.56.109:8786/` | Axum on `192.168.56.109:8786` |
| Private reverse proxy | `https://swiss-address.example.test/` | Nginx on the host-only address, Axum on loopback |

## Loopback with SSH forwarding

Use the stock `postdata` configuration. Configure key-based SSH for your guest and verify its host key first. The SSH session authenticates the workstation and encrypts HTTP traffic between it and the guest. On the workstation run:

```bash
read -rp 'Verified SSH destination (user@host or configured alias): ' guest
ssh -o StrictHostKeyChecking=yes -o ForwardAgent=no -o ExitOnForwardFailure=yes \
  -N -L 127.0.0.1:18786:127.0.0.1:8786 "$guest"
```

Open <http://127.0.0.1:18786/> while the session is open.

## Direct private HTTP

In the guest use `ip -br -4 address` and `ip -4 route`. Match the interface MAC to the hypervisor's host-only adapter. On the qualified guest, `enp0s3` has `192.168.56.109/24` and `enp0s8` carries the NAT default route. The workstation's `vboxnet0` address is `192.168.56.1`.

Add `./modules/web-private.nix` to the `nixosConfigurations.postdata = guest [ ... ]` list in `/etc/nixos/flake.nix`. The [direct-access module](modules/web-private.nix) binds Axum to the guest's host-only IPv4 address and permits TCP 8786 from the workstation's `/32` on that interface. HTTP is plaintext, and allowed clients can use the demo and API without an application login. Keep this mode on a trusted private network. Set the module's address, interface and workstation source for your installation. Use a stable guest address or DHCP reservation. Leave NAT port forwarding empty.

```bash
sudo nixos-rebuild switch --flake path:/etc/nixos#postdata
```

Open <http://192.168.56.109:8786/> directly on the workstation. New guest login shells receive the matching `SWISS_ADDRESS_API_URL` for the CLI. For existing shells and unattended clients, supply the URL explicitly:

```bash
swiss-address health --url http://192.168.56.109:8786/api/v1
curl --noproxy '*' -fsS http://192.168.56.109:8786/api/v1/edition
```

## Private reverse proxy with TLS

Use `./modules/web-proxy.nix` as the single optional web module in the same `postdata` list. The [Nginx example](modules/web-proxy.nix) keeps Axum on its default loopback address, redirects private HTTP port 80 to HTTPS on 443, and proxies demo assets and API requests to the native server. Both listeners bind to the host-only IPv4 address. The firewall admits the specified workstation on those two ports. The dedicated proxy disables access logging so address query strings stay out of its access log.

1. Set the module's interface, guest address, allowed workstation and virtual host name. Configure private DNS or the workstation's hosts file to resolve that name to the guest's host-only IP.
2. Supply a certificate whose subject alternative name matches the host. Install its full chain at `/var/lib/swiss-address-tls/fullchain.pem` and private key at `/var/lib/swiss-address-tls/key.pem`, or set the module to your certificate manager's paths. Use runtime files outside the Nix store. The NixOS service runs as `nginx:nginx`. Give it read access through a dedicated group, for example a root-owned key with group `nginx` and mode 0640 inside a `root:nginx` directory with mode 0750. Configure the browser and curl to trust the issuing CA. The v0.2.1 CLI and Rust client use bundled public trust roots. For a privately issued certificate, use the SSH forwarding mode above for those clients.
3. Rebuild with the same command above. Visit the HTTPS URL. Verify the HTTP redirect with `curl -I http://swiss-address.example.test/` and readiness with `curl -fsS https://swiss-address.example.test/api/v1/ready`. Reload Nginx after certificate renewal.

## Verify the boundary

After switching or rebooting, check `ss -lnt` and `sudo iptables -S nixos-fw` on the guest. Direct mode should show the app only on the host-only address. Proxy mode should show Nginx there and the app on loopback. In each mode Db2's published host port remains `127.0.0.1:50000`. Leave the web and database ports out of global `allowedTCPPorts`. Existing private backup scripts or clients that call the old loopback HTTP URL need the direct endpoint when using direct mode.
