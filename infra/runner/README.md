# Single-VM pilot

[Issue #9](http://localhost:3000/joel/swiss-address/issues/9) tracks the tested revisions and merge protection. The pilot uses one dedicated x86_64 NixOS guest and one repository runner. Start the stock one-job runner once after a clean boot and credential provisioning. It polls automatically for this repository every 30 seconds. Forgejo's native PR trust policy and control over project write access govern admission. A rootless job container passes bounded event metadata to the dedicated guest's socket-activated worker; the worker runs anonymous checkout and the checks under `ci-job`. See the [security boundary and hosted acceptance tests](../../docs/proposals/runner.md).

The guest daemon and the isolated Nix client use the seeded store with substitution disabled. If a locked input is missing, realize it on the workstation and rebuild the seed. The only network path is the restricted Forgejo relay. A completed job reports its exit status and up to 32 lines of diagnostics. Control characters and workflow command delimiters are escaped for display. [Runner diagnostics #51](http://localhost:3000/joel/swiss-address/issues/51)

## Check before provisioning

Run the following from a full project checkout. The fixture uses a public issuer, an invalid DNS name, a dummy UUID and a synthetic digest.

```sh
python3 -B infra/runner/test.py
nix eval --impure --raw --file infra/runner/pilot-check.nix toplevel.drvPath
nix build --impure --no-link --print-out-paths --file infra/runner/pilot-check.nix unit image
runner=$(nix build --impure --no-link --print-out-paths --file infra/runner/pilot-check.nix runnerPackage)
"$runner/bin/forgejo-runner" validate --workflow --path .forgejo/workflows/quality.yaml
```

The tests verify exact Git refs, full-history bundle creation, event bounds and rejection of stale PR/base revisions. The fixture checks the evaluated service and guest Nix settings. The image contains links to the immutable launcher closure retained in the guest generation. Podman exposes the guest's read-only store and event socket to the job; the worker alone supplies the guest daemon socket to the payload. Applying those mounts in the engine preserves the runner's empty workflow volume allowlist. Verify both mounts through the actual Docker-compatible API before a hosted run.

Run `nix build --impure --no-link --file infra/runner/pilot-check.nix smoke` to boot the guest without a NIC, shares or credentials, load the actual job image and exercise the worker and an invalid event through the rootless API. The separate systemd preflight checks the deployed digest and boundary before processing any event. The registered guest exercised hosted networking and the main push gate. [Hosted result](http://localhost:3000/joel/swiss-address/actions/runs/5) · [Restart and enforcement procedure](../../docs/operator-setup.md)

Use the [operator commands](../../docs/operator-setup.md#forgejo-runner) to register the guest, verify isolation and demonstrate merge enforcement.


The software-emulated guest has a 30-minute job budget. During the first delivery PR build, compiling the service's frozen third-party dependencies consumed that budget. The service build now accepts a dependency-only Nix output derived from its Cargo manifest, lock and two synthetic entry points. The archive excludes both project target names, their Cargo fingerprints and their test harnesses. The guest builds, lints and tests the real checkout. Changing a real service test to fail also failed the warmed build. The resulting Rocky release binaries matched the deployed hashes. The normal seed command includes this dependency. [Service build](../../nix/service.nix)
