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

## Install on the isolated pilot guest

1. Provision the dedicated VM with 2 virtual CPUs, 6 GiB RAM and a 40 GiB capped writable disk. Boot an installed NixOS baseline with its own store. Inspect the VM definition for shared filesystems and host sockets. On the dedicated interface enforce the [relay and egress rules](../../docs/proposals/runner.md) for IPv4 and IPv6. Supply a guest-reachable Forgejo HTTPS origin, public issuer and filtered dependency access. The workstation's loopback Forgejo URL cannot be used by this VM. Verify the relay with anonymous `git ls-remote "$origin/joel/swiss-address.git" refs/heads/main`; confirm the target SHA from Forgejo. A private repository needs a separately verified read-only checkout path.
2. Lock the reviewed SwissAddress Git revision as the `swiss-address` input of the **guest deployment flake**, and have its `nixpkgs` input follow `swiss-address/nixpkgs`. Keep the guest's hardware, boot and network declarations in that deployment. Add this module to its `nixosConfigurations.swiss-address-runner` modules list, substituting the public deployment values. The published image digest covers the launcher for this exact revision, origin and issuer. Only a public issuer goes in the Nix source.

   ```nix
   (import (swiss-address + "/infra/runner/guest.nix") {
     forgejoUrl = "https://forgejo.example.invalid";
     publicCaFile = ./forgejo-public-issuer.pem;
     runnerUuid = "00000000-0000-4000-8000-000000000001";
     launcherImage = "localhost/swiss-address-launcher@sha256:<64-hex-manifest-digest>";
     repositoryCheck = swiss-address.packages.x86_64-linux.repository-check;
   })
   ```

3. In **joel/swiss-address → Settings → Actions → Runners → Create new runner**, create a repository-scoped registration. Set its UUID in the module and retain the token for guest-console provisioning. For the initial image build only, use 64 zeros for the digest. Build the archive from the deployment checkout using `nix build --no-update-lock-file --no-link --print-out-paths .#nixosConfigurations.swiss-address-runner.config.system.build.swissRunnerImage`. The image content is independent of `launcherImage`. Provision the reviewed archive to the guest alongside its matching Nix closure.
4. From the **dedicated guest console** run `nixos-rebuild test --flake .#swiss-address-runner` in the deployment checkout. Confirm `systemctl is-active swiss-address-runner.service` reports `inactive`. Verify `systemctl --user --machine=swiss-ci@. is-active podman.socket` and the absence of a rootful Podman socket. The service reads its credential only when explicitly started. Keep it inactive.
5. Load the archive into the guest's rootless image store. In a root Bash console, set `archive` to the store output from step 3 and run the commands below. Check the manifest digest against the reviewed image build through trusted transport. Set `launcherImage` to the exact successful reference in the deployment flake, rebuild with `nixos-rebuild test --flake .#swiss-address-runner`, then use `nixos-rebuild switch --flake .#swiss-address-runner` to retain the tested guest generation. Resolve any digest lookup failure while offline.

   ```bash
   pilot_podman() {
       runuser -u swiss-ci -- env HOME=/var/lib/swiss-ci XDG_RUNTIME_DIR=/run/user/970 podman "$@"
   }
   pilot_podman load --input "$archive"
   digest=$(pilot_podman image inspect localhost/swiss-address-launcher:pilot --format '{{.Digest}}')
   image_ref=localhost/swiss-address-launcher@"$digest"
   pilot_podman image exists "$image_ref"
   ```

6. Complete stages 2 and 3 of the [pilot tests](../../docs/proposals/runner.md), including nested user/PID namespaces under the default rootless profile, UID mapping, actual mount permissions, the daemon's untrusted client identity, sandboxed builds and filtered egress. Confirm no workflow, engine or registration credentials reach the payload. A failed check keeps dispatch offline. From a clean powered-down baseline, take the recovery snapshot before provisioning any token.

## Dispatch one reviewed attempt

1. Verify the integrated [.forgejo/workflows/quality.yaml](../../.forgejo/workflows/quality.yaml) revision before dispatch. Check the workflow's immutable source and the actual event/head/base for **each attempt**, including owner pushes and reruns. The workflow uses `pull_request` for head status and `push` for main. Review all executable workflow definitions for this label and require review before allowing fork or AGit workflows. PR-provided workflow code runs in the token-bearing outer job if admitted. Only the shipped, reviewed workflow calling the pinned launcher may enter this pilot. Before accepting a passing result, review the candidate diff for changes to Nix inputs, Just recipes, the repository validator, Git attributes and Gitleaks policy or exclusions (including inline allowances). The pinned wrapper invokes Gitleaks in the candidate checkout, so these inputs can affect the result.
2. From the trusted operator session, obtain the actual job handle for `swissaddress-nix-x86_64` from the existing repository runner-administration interface. Forgejo 15 exposes pending job IDs, attempts, labels and handles via `GET /api/v1/repos/joel/swiss-address/actions/runners/jobs?labels=swissaddress-nix-x86_64`. Correlate its job ID/attempt to the reviewed run, exact workflow and event revisions. A label, job name, PR title or user identity alone cannot establish that binding. Leave the service offline if the interface cannot establish it. Use existing operator access.
3. At a **root console on the dedicated guest**, provision the token and selected handle into root-owned tmpfs. The input prompt disables echo for the token. The service receives the file through systemd credentials.

   ```bash
   install -d -m 0700 /run/secrets /run/swiss-address-pilot
   umask 077
   read -rsp 'Repository runner token: ' pilot_token
   echo
   printf '%s' "$pilot_token" > /run/secrets/swiss-address-runner
   unset pilot_token
   chmod 0400 /run/secrets/swiss-address-runner
   read -rp 'Reviewed job-attempt UUID: ' attempt
   [[ $attempt =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] &&
       printf 'SWISS_JOB_HANDLE=%s\n' "$attempt" > /run/swiss-address-pilot/attempt &&
       systemctl start swiss-address-runner.service
   ```

4. Record the hosted job URL, tested SHAs, actual result and emitted status context. A successful service exit alone cannot establish a passing job. Remove this pilot's attempt file after exit. Inspect rootless containers, volumes, workspaces and daemon builds after every run. On interruption, suspicious residue or a trust-boundary change, take the guest offline and restore its clean baseline before provisioning credentials again. Revoke the repository registration when retiring the pilot.
5. Complete the failure/correction, recovery and resource evidence in #9. Configure the main merge gate only after observing its actual context on the tested SHA and verify that the benign failure prevents merging. Keep #9 and foundation acceptance open until that evidence exists.

The local pilot implements anonymous checkout of the current public repository. Runtime activation, the actual hypervisor policy, private checkout, hosted status attribution, clean recovery and resource measurements require operator evidence.
