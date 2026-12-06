# Single-VM pilot

[Issue #9](http://localhost:3000/joel/swiss-address/issues/9) needs hosted evidence. The pilot uses one dedicated x86_64 NixOS guest and one repository runner. Each manual start requests one reviewed Forgejo job-attempt handle and exits. The pinned Runner 12.13.2 implements this using Forgejo 15's `FetchSingleTask`. The service has no boot target or restart policy. The operator controls admission and cleanup between runs. See the [security boundary and hosted acceptance tests](../../docs/proposals/runner.md).

## Check before provisioning

Run the following from a full project checkout. The fixture uses a public issuer, an invalid DNS name, a dummy UUID and a synthetic digest.

```sh
python3 -B infra/runner/test.py
nix eval --impure --raw --file infra/runner/pilot-check.nix toplevel.drvPath
nix build --impure --no-link --print-out-paths --file infra/runner/pilot-check.nix unit image
runner=$(nix build --impure --no-link --print-out-paths --file infra/runner/pilot-check.nix runnerPackage)
"$runner/bin/forgejo-runner" validate --workflow --path .forgejo/workflows/quality.yaml
```

The tests verify exact Git refs, full-history bundle creation, event bounds and rejection of stale PR/base revisions. The fixture checks the evaluated service and guest Nix settings. The image contains links to the immutable launcher closure retained in the guest generation. Podman supplies the guest store and its daemon socket as two fixed read-only mounts. Applying those mounts in the engine preserves the runner's empty workflow volume allowlist. Verify both mounts through the actual Docker-compatible API before a hosted run.

Run the optional offline VM check with `nix build --impure --no-link --file infra/runner/pilot-check.nix smoke`. QEMU software emulation booted the pinned guest with its own Nix store and no NIC. The test verified absence of shared filesystems, no registration token, an inactive runner, the rootless Podman socket and successful sandboxed Nix work as the job identity. The builder rejected the hardware-assisted boot at KVM entry. Hosted network admission, job-container isolation and interrupted-run recovery remain separate acceptance tests.

Use the [operator commands](../../docs/operator-setup.md#forgejo-runner) to register the guest, verify isolation and demonstrate merge enforcement.
