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


The software-emulated guest has a 30-minute job budget. During the first delivery PR build, compiling the service's frozen third-party dependencies consumed that budget. The workspace build seeds third-party compiler outputs from its locked manifests and synthetic entry points. The archive excludes both project target names, their Cargo fingerprints and their test harnesses. The guest builds, lints and tests the real checkout. Changing a real service test to fail also failed the warmed build. The resulting Rocky release binaries matched the deployed hashes. The normal seed command includes this dependency. [Workspace package](../../nix/product.nix)

## Offline closure and accelerator checks

The pilot smoke boots a complete guest, including rootless Podman, container runtimes, storage and network helpers. Its host-side build inputs differ from the public Rust/flake job seed. Inspect the missing paths on the authorized builder using the locked checkout.

```bash
nix build --offline --impure --no-link --dry-run --option substitute false \
    --file infra/runner/pilot-check.nix smoke
nix build --impure --no-link --dry-run --option substituters https://cache.nixos.org \
    --file infra/runner/pilot-check.nix smoke
```

Pre-stage the identified signed public paths on the **builder**, then run the first command without --dry-run. The guest boots disconnected with its own disk and no runner registration. The cold plan of 1,478 derivations in the Phase 5 snapshot shared the same smoke and launcher derivations as Phase 4. The count includes recursive build dependencies. It does not measure a job's runtime or establish that a deployed seed has become stale. After a reviewed commit, the seed generator enumerates the current public checks and shell automatically. Rebuild the seed from both reviewed revisions on the provisioning workstation before offline jobs that need them. Phase 7 adds public Nginx, its two generated configurations, OpenSSL and the example ODBC settings to the check inputs. The TLS syntax test generates its throwaway key inside the sandbox. Regenerate the seed from the reviewed commits and compare its recursive paths using `nix-store -qR` before transfer. Keep private IBM packages, datasets and real credentials outside the seed. [Seed procedure](../../docs/operator-setup.md#forgejo-runner)

For routine NixOS integration on a KVM-capable Linux builder use .#module-test-kvm, .#remote-transport-test-kvm, .#db2-lifecycle-test-kvm and .#greenfield-test-kvm. These targets use one vCPU per guest. Their corresponding unsuffixed packages use two vCPUs per TCG guest and the same assertions. Keep the [one-vCPU Greenfield diagnostic](../../docs/guide/development.md#reproduce-the-greenfield-startup-check) separate. The Greenfield deadline remains 300 seconds. The runner smoke explicitly exercises the TCG environment. These VM builds are separate from ordinary flake check. Keep the runner's 30-minute job budget until a seeded workload has been measured. Compare accelerators on the same disk inputs, one guest at a time, and retain engine startup timestamps and pressure samples on failure.
