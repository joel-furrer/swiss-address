# Public multi-backend qualification

This is a separate qualification control branch. Install the application from the pinned public commit on main. The historical RC1 control remains unchanged on main.

The [manual workflow](../workflows/public-qualification.yml) tests Git commit `fc7006163e24eed68a1e750930539ed2c52dc101`, tree `80e8360785f87291f1a5baf264448eae4a425a1c`. Its separate control checkout contains the workflow helpers at the dispatched SHA. No branch selector, path or arbitrary command can replace the application input. The job checks both lockfiles, the complete clean checkout and the immutable source before invoking candidate code. Only run reviewed control revisions.

## Choose a profile

| Dispatch | What runs on fresh standard x64 Ubuntu runners |
| --- | --- |
| `probe` (default) | Report resources, attempt an empty KVM VM, check Nix sandbox isolation and inspect QEMU from locked nixpkgs. A missing KVM device is informational here. |
| `standard` | Ten independent jobs. Includes `ci`, `consumers`, `browser`, `reproduce`, five `tcg` tests and `smoke`. |
| `ci` | `nix develop --no-update-lock-file -c just check`, confirm all 21 check outputs offline, run `just rocky-bundle`, then `repository-check history` via the same dev shell. |
| `consumers` | `nix develop --no-update-lock-file -c just consumer` evaluates the independent flake, including the 17 host configurations. Together with `ci` this covers `just ci`. |
| `browser` | Pinned Node, Playwright and sandboxed Chromium. No arguments to `acceptance/browser.cjs` selects the synthetic site. A blocked Chromium sandbox fails the job. |
| `reproduce` | Nine forced local builds after dependency preparation, byte-level NAR and runtime comparisons below. |
| `tcg` | Separate `module-test`, `remote-transport-test`, `greenfield-test`, `db2-lifecycle-test` and `portable-test` jobs under software emulation. |
| `kvm` | The same five `-kvm` outputs on accelerated runners. Requires KVM API 12, successful VM creation and Nix feature `kvm` on each runner. No permission changes or fallback. |
| `smoke` | `nix build --no-link --no-update-lock-file --impure --file infra/runner/pilot-check.nix smoke` exercises the two-boot disconnected fixture. |

The flake already groups formatting, strict Clippy, Rust workspace tests, full and headless builds, repository gates, CLI, synthetic HTTP contracts, Rocky package and loader, documentation, generated manual, administration, ODBC and module checks. Building these again in dedicated Rust, manual and Rocky jobs would duplicate cold dependency installation. Check the individual stages in [check.sh](check.sh). The flake uses public synthetic stand-ins for Db2. No live contract, schema or database test belongs here.

Only `browser` uses the standard `ubuntu-22.04` image. The planner and all other jobs stay on `ubuntu-24.04`. In the [24.04 diagnostic](https://github.com/joel-furrer/swiss-address/actions/runs/50316186906/job/155206832312), AppArmor restricted unprivileged user namespaces, the child probe received EPERM and the pinned browser aborted at the SUID helper before any fixture. No host setting or helper permissions may be changed. [GitHub plans to retire 22.04 on 17 April 2027](https://github.com/actions/runner-images/issues/14254). Requalify on a supported standard image with working sandbox isolation before the scheduled brownouts. A blocked launch remains a failure.

The browser profile uses a short, private temporary directory for Chromium singleton sockets. It reports kernel namespace controls and probes an unprivileged user and network namespace in a child process. A separate sandboxed launch must verify Chromium PID and network isolation, seccomp and the browser’s sandbox assessment. Only then does the unmodified fixture run with no arguments. Success requires the scenario completion message, a zero exit after shutdown and scratch cleanup. Namespace probe failures alone are diagnostic. Never change host policy to make the test pass. No raw Playwright traces, screenshots or process arguments are published.

## Capacity and interpretation

[Standard public Ubuntu runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) advertise 4 vCPUs, 16 GB memory and 14 GB SSD. [Execution limits](https://docs.github.com/en/actions/reference/limits) include six hours per job and 20 concurrent standard jobs on GitHub Free, shared with other work. The workflow allows three matrix jobs at a time and 120 minutes per job, one Nix build at a time and two build cores. Original guest timeouts still apply, including the 300 s Greenfield deadline. Wait for the active run to finish before dispatching the next profile. New pending runs can replace older pending runs in the same concurrency group.

Run `probe` first. [The image inventory](https://github.com/actions/runner-images/blob/main/images/ubuntu/Ubuntu2404-Readme.md) is mutable. [Nested virtualization](https://docs.github.com/en/actions/concepts/runners/github-hosted-runners) is experimental. QEMU support in the executable alone proves nothing about device access. A future job can land on a different host. Each task records image, kernel, CPU, memory, swap, cgroup limits, disk, KVM access and safe Nix settings. The exit report includes the lowest free disk and available memory and the largest decreases from startup sampled every five seconds on the runner. Short peaks may be missed. A hard kill can lose the exit sample. No hosted observations exist until dispatch.

For historical sizing on RC1, the local recursive NAR totals for the selected direct build inputs were about 4.54 GiB for the 20 checks together, 4.47 GiB for the five reference outputs, 1.83–2.42 GiB per regular TCG test and 2.26 GiB for smoke. These overlap and exclude intermediates, extracted sources, build trees, guest writes and filesystem overhead. They do not establish that the advertised disk will suffice. No deleting runner tools or disabling security controls to make a check fit. Keep resource failures visible.

Budget roughly 2–10 minutes for the probe, 45–120 minutes elapsed for `standard` and 15–60 minutes for optional KVM if supported. These are planning estimates based on existing local builds and VM times, not hosted measurements or deadlines. Cold caches, access throttling, queue time and emulation can extend them. [Standard public compute is free](https://docs.github.com/en/billing/concepts/product-billing/github-actions). Expected incremental Actions charge is $0. No larger runner, cache service or artifact retention is configured.

### The isolated job stays on the native desktop

The full restricted launcher uses a 6144 MiB guest with a 16384 MiB virtual disk, two CPUs, dedicated transport and relay, no host mounts, a seeded private guest store and a 4 GiB worker limit, zero worker swap, 200% CPU and 30 minutes. The public seed alone spans 648 store paths and 5,087,735,664 NAR bytes. A sparse disk might fit initially. Its capacity exceeds the nominal hosted disk before accounting for the runner store, and the protected launcher and transport prerequisites cannot be transferred. Preserve the exact isolated job on the desktop. The 2048 MiB TCG smoke uses no job seed or NIC. An ordinary GitHub workflow cannot attest that full job.

## Trust and evidence

Only manual dispatch in a public repository is allowed. The plan has no repository permissions. Matrix jobs have read-only contents access. Both checkouts pin the same immutable checkout action used by Pages and disable persistent credentials. The workflow requests no secrets, environments, OIDC, access to other repositories or deployments. No cache export, artifacts or raw build, test, installer or browser logs are uploaded. Standard Actions metadata, approved progress lines, resource measurements, fixed diagnostic classifications and verified public comparison data remain public. Do not enable debug logging or print arbitrary logs or environments on failures.

[hosted.sh](hosted.sh) refuses an existing Nix store or a non-hosted environment. It verifies the official x86_64-linux release archive against the [Nix 2.35.6 installer digest](https://releases.nixos.org/nix/nix-2.35.6/install) before installing a multi-user daemon on the disposable runner only. This avoids putting the GitHub token in Nix configuration or changing KVM access. The daemon requires signed substitutes from the standard Nix cache, strict sandboxing and no remote builders. The probe checks that the builder cannot see a unique host canary and sees only loopback. Never run the bootstrap on an operator host.

[reproduce.sh](reproduce.sh) compares the nine Git-derived path pairs with [the public desktop table](identities.tsv) before builds. The roots are the full and headless variants for combined, SQLite and PostgreSQL deployments, Rocky service, Rocky loader check and public installer tooling. It removes all nine derivations from substitutable dependencies, checks the dependency graph for indirect inclusion, then builds those dependencies. Both the initial candidate build and forced `--rebuild` use `--offline --no-substitute --builders ''`. Each exact recipe must appear in a Nix checking event. [measure.sh](measure.sh) rehashes the store contents and sorts path/NAR pairs under the C locale. The table, all nine individual manifests and the combined manifest must match [the pinned checksums](manifests.sha256). The successful job summary contains the nine validated events, paths, derivations, NAR hashes and combined 106-path manifest. Its expected SHA-256 is `82c65da4a158afd024d5f4d3071f4291194e2aa74985b40331698586f8e82175`. Stop on differences and compare privately before changing a reference.

Matching forced desktop and standard hosted builds satisfy the amended public reproduction criterion. GitHub does not attest physical machine identity. WSL is optional. Keep handoff bundles, proprietary media, installations, customer data, credentials, backups and protected evidence outside GitHub. Native schema 010 publication, recovery and isolated restore controls remain separate.

## Dispatch after registration

The [manual dispatch](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow) event requires this workflow on the default branch. Review the control revision and confirm that the pinned candidate is reachable in the public repository. Landing a change on main also triggers the separate Pages workflow. A manual qualification dispatch does not publish documentation.

```bash
set -euo pipefail
repo=joel-furrer/swiss-address
pin=fc7006163e24eed68a1e750930539ed2c52dc101
test "$(gh repo view "$repo" --json visibility,defaultBranchRef --jq '.visibility + "/" + .defaultBranchRef.name')" = PUBLIC/main
test "$(gh api "repos/$repo/commits/$pin" --jq .sha)" = "$pin"
workflow=public-qualification.yml
gh workflow run "$workflow" -R "$repo" --ref ci/qualify-fc70061 -f profile=probe
gh run list -R "$repo" --workflow "$workflow" --branch ci/qualify-fc70061 --event workflow_dispatch \
    --limit 5 --json databaseId,displayTitle,headSha,status,conclusion,url
read -r -p 'Reviewed run ID from the dispatch or list: ' run
gh run watch "$run" -R "$repo" --exit-status
gh run view "$run" -R "$repo" --log
gh run view "$run" -R "$repo" --web
```

After inspecting probe capacity and sandbox results, dispatch `gh workflow run "$workflow" -R "$repo" --ref ci/qualify-fc70061 -f profile=standard`. Repeat the listing and monitoring commands for the new ID. Only after inspecting KVM support dispatch `gh workflow run "$workflow" -R "$repo" --ref ci/qualify-fc70061 -f profile=kvm`. Use `gh run rerun "$run" -R "$repo" --failed` for an approved targeted retry. Record the control SHA, application pin, runner image, profile, per-job measurements and summary comparisons. Distinguish blocked or failed jobs from successes.
