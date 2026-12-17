# Flake outputs and supported environments

Inspect release outputs in workstation Bash with `nix flake show github:joel-furrer/swiss-address/v0.2.1`. All packaged binaries target x86_64 Linux.

| Output | Use |
| --- | --- |
| `packages.x86_64-linux.default`, `swiss-address` | CLI, API and optional embedded demo |
| `swiss-address-headless` | API and CLI with browser assets omitted |
| `rocky-service` | Native Rocky 9 loader and unixODBC ABI, MIT license and third-party notices |
| `module-test`, `remote-transport-test`, `db2-lifecycle-test`, `greenfield-test`, `greenfield-test-kvm` (candidate) | Disconnected service, transport, synthetic instance and first-boot tests |
| `repository-check`, `repository-hooks` | Contributor checks and Git hooks |
| `apps.x86_64-linux.default`, `verify-api` | CLI launcher and OpenAPI verifier |
| `nixosModules.default`, `nixosModules.swiss-address` | Read-only server and separately selectable administration units in the candidate |
| `nixosModules.db2` (candidate) | Independent, explicitly initialized non-production Db2 Community profile |
| `overlays.default` | Adds the package to the host's Nix package set |
| `devShells.x86_64-linux.default`, `formatter.x86_64-linux`, `checks.x86_64-linux` | Locked development, formatting and CI |

The standalone guest uses NixOS 26.05, amd64 Db2 Community 12.1.5.0 and the driver files from that exact IBM image. The existing-server configuration uses full 64-bit Db2 LUW client software with unixODBC. The x86_64 Rocky 9 package requires separately installed unixODBC and an entitled IBM client for database operations. There is no published RPM. Consult the [platform qualification record](../acceptance.md) for tested combinations and dates. The documentation build on main adds `packages.x86_64-linux.manual`.
