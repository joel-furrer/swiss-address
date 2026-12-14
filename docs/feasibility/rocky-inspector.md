# Rocky Linux 9 inspector

Historical M03 experiment. The current Rocky build targets glibc 2.34 and exports `.#rocky-service`. The following commands describe the earlier standalone inspector.

To reproduce the standalone x86_64 inspector experiment, use the historical revision. The first build fetches the pinned 49,068,592-byte Rocky Linux 9.9 Minimal OCI image to verify the runtime.

```sh
nix build --no-update-lock-file github:joel-furrer/swiss-address/3f13c3c014366592d532dc6d5caf230dbc46bf49#rocky-inspector
sha256sum result/bin/swiss-address
```

Copy the executable at `result/bin/swiss-address` to a project-owned directory on Rocky and compare its SHA-256 after transfer. Run `./swiss-address inspect-archive path/to/delivery.zip` for a ZIP or `./swiss-address inspect path/to/member.csv` for an uncompressed sorting member. The runtime requires x86_64 glibc and libgcc. Inspecting a file requires read access to that file.

## Verification

The package copies the tested Rust inspector, sets its ELF interpreter to `/lib64/ld-linux-x86-64.so.2` and clears its Nix library search path. The build checks the imported library names and requires zero output store references. It runs a synthetic two-record inspection under the pinned Rocky loader with eager symbol binding and Rocky libraries. [Package definition](https://github.com/joel-furrer/swiss-address/blob/3f13c3c014366592d532dc6d5caf230dbc46bf49/nix/rocky-inspector.nix) · [Image provenance and signing key](db2.md)

With application source `9ba4baf`, the packaged executable's SHA-256 was `d1e143833c1547e74c5f557722fdfecb79e5f60114f52b4468baeda5b53db8ab`. GNU readelf listed the required objects `libc.so.6`, `libgcc_s.so.1` and `ld-linux-x86-64.so.2`. The dynamic section contained no RPATH or RUNPATH, a byte scan found zero Nix store paths, and `nix-store -q --references` returned no entries.

A separate direct-launch test used a rootless Bubblewrap namespace on the NixOS kernel. It exposed the Rocky 9.9 build `20261112.0` loader (glibc 2.34), libc and libgcc_s read-only, with a cleared environment, isolated network and no host store. The kernel launched the packaged executable through its recorded interpreter.

| Direct command | Result |
| --- | --- |
| `/inspector inspect-archive /valid.zip` | Exit 0. A synthetic deflated ZIP produced two records, effective date 20440229 and member SHA-256 `f3f05398b4baefa96858e59071b80373cf7ae416883512c367ff066bbed36682`. |
| `/inspector inspect-archive /corrupt.zip` | Exit 1, zero stdout bytes and a checksum diagnostic. One edition-code digit in a stored member had changed after the CRC was written. |

The resulting inspector also ran against the complete archive on Rocky 9.8. The deployed application and Db2 import measurements are in [delivery acceptance](../acceptance.md).
