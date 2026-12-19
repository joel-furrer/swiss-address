# Release acceptance and maintainer handoff

**Historical planning register.** Apply the [RC1 results and remaining actions](rc1-results.md) to the following pre-qualification assessment. The 010 candidate supersedes 009.

**Hold release.** The published version remains 0.2.1 on schema 006. The last accepted public build is [cf583f3](https://github.com/joel-furrer/swiss-address/commit/cf583f377e4aaeacc0f15d5b1c6f13f06d87bd1d) on 009. It fails a required rollback scenario. The owner approved the 010 correction as the replacement candidate. Results on the 0.2.1 development binaries remain scoped to the recorded inputs. No product merge, release or production deployment is approved.

## Evidence boundary

Use the [requirements](../requirements.md), [deployment extensions and older results](../proposals/nixos-refactoring-progress.md#phase-8-acceptance-matrix-after-native-requalification), [accepted public comparison](../proposals/nixos-refactoring-progress.md#frozen-public-qualification-for-cf583f3) and [native follow-up](../proposals/nixos-refactoring-progress.md#native-follow-up-on-19-december-2026) together. Results below apply to the frozen input unless marked historical or forward. Public checks include synthetic tests. Native means real Db2 with controlled data. A partial result remains open.

| Requirement | Observed result | Acceptance still required |
| --- | --- | --- |
| REQ-0001 | Public and native archive identity, original name and digest checks passed for fixtures. | Confirm entitlement, source and inventory for each delivery. |
| REQ-0002 | Bounded parsing and native comparison passed for the tested families. | Complete width and string-unit controls and licensed delivery coverage. |
| REQ-0003 | Partial. Independent comparison ran before first publication. | Complete DB-05 negative and recovery controls. |
| REQ-0004 | Fresh 001–009 and 008 upgrade, staging, native IMPORT and replay passed. | Requalify supported transitions, interrupted work and authorizations on the final schema. |
| REQ-0005 | Prior edition remained readable through comparison. Commit selected the new edition. | Confirm adverse paths leave selection intact and reconcile ambiguous completion. |
| REQ-0006 | Search and delivery pins passed on fixtures. | Validate plans, paging and real routing edges on the licensed corpus. |
| REQ-0007 | Known match and miss passed on restored data. | Check ambiguity and external integrations on representative data. |
| REQ-0008 | Bounded suggestions passed in public tests and live fixture. | Validate representative ordering and latency. |
| REQ-0009 | Sandboxed hosted fixtures and live native browser passed. | Independent walkthrough with deployed endpoints and licensed examples. |
| REQ-0010 | Partial. Historical Rocky operation, public ABI and bundle checks. | Independent current Rocky 9 installation, full import, validation and restart. |
| REQ-0011 | Locality selection passed in Chromium. | Check real aliases and routing exceptions. |
| REQ-0012 | Street, house and validation flow passed. | Verify real nonnumeric and ambiguous addresses. |
| REQ-0013 | Keyboard and mobile viewport checks passed on the test deployment. | Independent human review of keyboard, touch and accessibility on intended devices. |
| REQ-0014 | English guides, diagrams and contributor material retained. | Review illustrations and language-specific material against final behavior. |
| REQ-0015 | Locked public CLI, full and headless applications passed. | Recheck exact final binaries and site credentials. |
| REQ-0016 | HTTP v1, scoped reader and NixOS composition passed in tested profiles. | Verify final installation, reverse proxy and trust roots. |
| REQ-0017 | **Failed on 009.** Guarded return to a verified edition rejected. Forward rehearsal passed. | Guarded retirement and normal restore passed on the draft. Review the correction, adverse paths and final pin. |
| REQ-0018 | Rust workspace, Rocky service loader and packaging passed. | Repeat final distribution review and independent service installation. |
| REQ-0019 | Manual generation and earlier operator record preserved. | New independent installation and recovery walkthrough, reviewed publication and link checks. |
| REQ-0020 | 14 consumer configurations and separate service/database modules passed. | Validate site-specific overrides and record exact service generation. |
| REQ-0021 | **Amended, passed in scope.** Full, unmodified external client, public installer and service-scoped runtime. | Per-installation rights, inventory and drift check. Modified subsets and redistribution excluded. |
| REQ-0022 | Explicit local preloaded instance, provisioning and normal restart passed. | Rehearse restored-instance upgrade separately. No default image upgrade. |
| REQ-0023 | Historical TLS, credential rotation, worker limits and diagnostics passed. | Check final role boundaries, cancellation, rotation and site-specific trust after recreation. |
| REQ-0024 | Exact ledger and reference checks passed on fresh and upgraded 009. | Complete final-version incompatible and incomplete histories, concurrency and historical upgrade controls. |
| REQ-0025 | Installed verifier and native import passed normal paths. | DB-05 remains mandatory. Keep off-host importing optional. |
| REQ-0026 | Physical POSTDATA backup and isolated POSTDR comparison passed. | Complete failure handling and restored-instance upgrade. Each site must rehearse recovery and protect custody. |
| REQ-0027 | **Amended, passed for cf583f3.** Five independent hosted reproductions and separate complete isolated job. | Renew for changed outputs and actual release input. GitHub does not identify physical hardware. WSL optional. |

## Finding dispositions

The [34 original rows](database-integrity-triage.md#candidate-dispositions) retain their detailed tests, versions and exceptions. The following review distinguishes retained evidence from final-version work.

| Findings | Release treatment |
| --- | --- |
| DB-01, DB-02, DB-03, DB-04 | Earlier atomicity, generation, serialization and admission controls passed. Retest changed verifier and management paths under contention and uncertain outcomes. |
| DB-05 | **Partial and blocking.** See the [publication contract](database-integrity-triage.md#db-05-publication-contract). Positive normal operation and one corrected race do not cover all paths. |
| DB-06, DB-07, DB-08, DB-09 | Retain historical visibility, date, high-water and bound replay evidence. Normal replay passed again. Check changed targets and retirement on the final schema. |
| DB-10, DB-11, DB-12, DB-13 | Retain earlier failure, lease, singleton and reader checks. Repeat affected negative ledger, verifier interruption and recovery cases. |
| DB-14, DB-15, DB-16, DB-17 | Owner DDL remains a trust boundary. Preserve the reader correction and paired lexical evidence. Real routing edge coverage remains open. |
| DB-18, DB-19, DB-20 | Historical unknowns stay unknown. Keep operator attribution externally. Review SQLSTATE interpretation before release. Richer diagnostics are deferred. |
| DB-21, DB-22, DB-23 | Historical grants and ordered waits passed. Check effective verifier privileges and final conflicts. Measure corpus cost before considering tuning. |
| DB-24, DB-25, DB-26, DB-27 | Immutable history retained. Forward installation, projection and restore evidence must include final effective grants, historical compatibility and migration recovery. |
| DB-28, DB-29, DB-30, DB-31 | Set capacity thresholds, preserve reconciliation receipts, check resumable retirement. Keep attempt, digest and selection distinct. Preserve unknown legacy time zones. |
| DB-32, DB-33, DB-34 | Complete multibyte width and Db2 string-unit matrix. Retain original acquisition and manifest checks. Compile every forward migration on fresh and upgraded Db2. |

The [additional review](phase8-public-review.md) is chronological. REV-81 was subsequently corrected and accepted. Preserve its complete diagnostic deadline and cleanup tests. REV-82, REV-83, REV-84 and REV-85 remain P2 follow-ups on credential files, replacement workers, Rocky capacity and legacy DSNs. REV-86 records separate API and container package selection. REV-87 proved lock retention during the dependent raw query. REV-88 proved granted-call refusals and positive identities. REV-89 observed surviving utility activity and subsequent quiescence. Keep all three original passes and require equivalent evidence on changed paths.

[DOC-81 through DOC-89](phase8-documentation-audit.md) are addressed in source. DOC-81, DOC-82 and DOC-83 cover composition, editions and delivery. DOC-84, DOC-85 and DOC-86 cover recovery, transport and diagnosis. DOC-87, DOC-88 and DOC-89 cover walkthroughs, private controls and worker operations. Operator sign-off is separate.

## Release decision

**Action checklist for the 0.3.0 candidate**

| Gate | Existing evidence | Remaining evidence and owner action |
| --- | --- | --- |
| Release · DB-05 | Installed verification, normal publication, replay, one corrected race and synthetic measurements | Supply independent approved results for failed comparisons, mismatched evidence, concurrency, interrupted verification and uncertain outcomes. Require unchanged previous selection on failure and safe recovery. Restricted cases remain open. |
| Release · schema and roles | Fresh, 008 to 009, 009 to 010, rollback, retirement and normal restore | Provide an isolated authorized DBA environment and reviewed results for the complete historical matrix, exact refusal cases, final effective grants, migration recovery, REV-87–89 and full restored fidelity. |
| Release · representative data | Two larger synthetic rehearsals | Arrange authorized private access to two eligible deliveries. Verify all families, field fidelity, widths, routing, import, reader and storage measurements against site requirements. |
| Release · restored image | Prior source overlay upgrade and separate physical restores | Confirm rights and an independent restored target for the exact image pair. Require matching contents and authenticated checks across upgrade. |
| Release · operator and accessibility | Automated native NixOS walkthrough, Rocky packaging and live browser | Nominate an independent operator with clean NixOS and Rocky 9 systems and real devices. Return a redacted walkthrough and keyboard, touch and layout results. |
| Release · final build and review | Hosted and isolated passes for cf583f3, local 010 draft checks | Review the exact new pin, desktop and hosted forced comparisons, complete isolated result, manual and licensing record. Give separate integration and release approval only after all release gates pass. |
| Production · site owner | Lab recovery and earlier TLS controls | Approve local rights, accounts, certificate persistence, endpoint policies, monitoring, capacity and off-host custody. Demonstrate local recovery and switchover against site objectives before rollout. |

**Detailed acceptance criteria**

1. Review and pin the correction. Rehearse exact upgrades from supported histories, incompatible manifests, effective roles, guarded selection, retirement, concurrency and recovery. Complete the outstanding DB-05 evidence. Previously restricted or interrupted operations remain unexecuted here. Do not substitute synthetic success for these controls.
2. Obtain authorized representative deliveries, including a newer edition, and complete the licensed end-to-end comparison, address, width, throughput, capacity and interruption requirements. Record reconciliation time, peak storage, contention and reader latency. Keep data private.
3. Obtain a separate empty restore environment with an approved image transition and compatible recovery plan. Preserve the source backup. Compare identity, ledger, selection, generation, attestations, counts and field fidelity before and after upgrade. Recheck grants, trust and validation. The earlier isolated source 12.1.5 to 12.1.6 rehearsal covers a different path.
4. Obtain an independent operator, isolated Rocky 9 and NixOS deployments, authorized client and server, approved endpoints, test devices and browser access. Follow the final manual from a clean consumer. Record versions, deviations, accessibility, backup, restore and authenticated recovery without credentials.
5. Finish independent review of the exact proposed integration tree and rights. Repeat affected public, native, full isolated and hosted checks against the final input. Review the generated manual before approving Pages or a release.

**Production for each site** also requires local license and data-use decisions, trusted media custody, site accounts and grants, persistent server TLS after recreation, protected credentials, network and proxy policies, operational limits, maintenance windows, alerting, off-host backups, measured recovery objectives and a tested switchover. Discard stale plans on restore. A digest and generation can coincide across divergent histories. No site inherits an approval from the lab.

**Deferred** work includes extra owner-tamper detection, richer audit metadata, automatic tuning and optional off-host import. Preserve the recorded containerd intermittency. A successful run does not establish its cause. Keep the 300-second Greenfield deadline.

## Proposed release notes

The approved candidate version is **0.3.0**. This is a pre-1.0 release with incompatible writer prerequisites, a new trusted verifier identity and forward-only migration requirements. A patch version would obscure the maintenance window and deployment changes. The release candidate prints 0.3.0. The earlier rehearsal build printed 0.2.1. Identify builds by commit and manifest.

The proposed release adds independent NixOS reader and Community database configurations, a public installer for operator-supplied unmodified IBM media, scoped ODBC, explicit administrative operations, generation-aware edition changes and independent field comparison before first publication. It retains native IMPORT, HTTP v1, external DSNs, generic Linux and Rocky deployment paths. Existing command names remain. Dataset listing includes generation. Specify both expected generation and active digest for guarded changes. An unguarded history comparison cannot detect every intervening change. No IBM software, postal data or new IBM rights are included.

Start with [installation](../guide/install.md) and [first local installation](../guide/examples.md#first-local-installation). Compare [client](../guide/db2-client.md) and [server](../guide/db2-server.md) requirements. Follow the [010 cutover](../guide/database-administration.md#check-the-010-cutover) only with the reviewed replacement build. Verify all hashes, the selection and the installed verifier. Read [datasets](../guide/datasets.md), [recovery](../guide/security-and-recovery.md) and [troubleshooting](../guide/troubleshooting.md) before enabling schedules. Older binaries cannot safely write an upgraded schema. Recover older data only through a compatible isolated restore and reviewed traffic switch.

## Proposed product pull request

**Title** — feat(deployment): qualify native NixOS delivery and verified Db2 publication

**Purpose** — Move installation and operations to public flake interfaces while keeping state changes explicit. Bind initial publication to independent field comparison. Retain existing readers, remote operation and guarded historical selection within the supported manifest matrix.

**Review focus** — Inspect the matching migration and Rust manifest lists, verifier ownership, transaction boundaries, historical selection, generation and physical recovery. Separate public distribution from the operator's licensed runtime. Review the [changelog](../../CHANGELOG.md) and the actual diff against current main including registered workflow controls and Pages content.

**Evidence and exclusions** — Attach the final commit, tree, input hashes, five independent comparisons, CI runs, isolated job and redacted native results. Link this matrix. Keep the PR in draft while mandatory rows are open. Request explicit approval for integration, documentation deployment and release separately.

## Artifact verification

From the clean reviewed release checkout, with approved dependencies available, run the following in Bash. Compare the printed identifiers with the independently reviewed reference **before** relying on artifacts.

```bash
set -euo pipefail
test -z "$(git status --porcelain)"
git rev-parse HEAD 'HEAD^{tree}'
sha256sum Cargo.lock flake.lock db/migrations/*.sql
nix flake check --no-update-lock-file
nix develop --no-update-lock-file -c just ci
work=$(mktemp -d)
mkdir "$work/rocky"
bash deploy/bundle.sh "$work/rocky"
(cd "$work/rocky" && sha256sum -c SHA256SUMS)
for sql in db/migrations/*.sql; do cmp "$sql" "$work/rocky/$sql"; done
test -s "$work/rocky/share/doc/swiss-address/LICENSE"
tar -tzf "$work/rocky/share/doc/swiss-address/third-party-notices.tar.gz" >/dev/null
nix profile install --profile "$work/profile" --no-update-lock-file .#default
"$work/profile/bin/swiss-address" --help
nix build --no-update-lock-file --no-link --print-out-paths .#manual
git diff --exit-code
```

The commands check assembly. Independently compare every path and file against the approved inventory and the exact reviewed commit. Verify the five rebuilt identities, NAR hashes and per-root manifests under the registered offline procedure. Compare the aggregate separately. Record SHA-256 of each finished distribution archive and verify again after transfer. A checksum shipped with an archive cannot authenticate its origin.

Before distribution, review the MIT license and bundled third-party notices, dependencies, application lockfiles, public history and generated site. Exclude vendor media, vendor installations and dependent closures, data, private receipts, credentials, guest images, backups and test logs. Confirm license and provenance for each remaining artifact. Keep previous tags and assets immutable. Follow the [maintainer release procedure](../../CONTRIBUTING.md#release-procedure) only after the gates above.

## Final technical review of the draft

This is an agent review against preserved results and fresh observations. The corrected implementation still needs independent sign-off on the final integration diff.

| Area | Finding and effect |
| --- | --- |
| Rust reader and administration | The reader still verifies the manifest inside its dependent transaction. The 010 change extends the status check to the new prefix. Edition listing accepts that generation. The publication status retry, worker ownership, HTTP behavior and bounded REV-81 cleanup are unchanged. No HTTP or command rename. |
| SQL and recovery | The 008 target predicate was a release blocker. See the [forward rehearsal](../proposals/nixos-refactoring-progress.md#separate-010-rehearsal). New writes require ten hashes. Reviewed the target correlation, edition event, attestation, lease, lock order, generation and active/previous protection. No support for mixing writer generations or treating cloned history as unique. |
| Operations and resources | The installed helper used the existing CHADDRV boundary. A missing runtime credential can exhaust systemd startup retries. Supply it before startup, then explicitly recover a failed unit. Live observations include a reader wait around commit. Keep worker, timeout and storage limits and measure real site load. |
| Packaging and interfaces | NixOS reader, server and administrative definitions remain separate. Public VM tests use synthetic infrastructure. The Rocky bundle contains the public executable, SQL, deployment files, license and notices. It requires independently authorized IBM runtime components. Actual Rocky execution remains open. |
| Release engineering | Documentation alone retained all five product identities. Four outputs change with the correction. Hosted evidence, registration and isolated runner results remain pinned to the earlier candidate. No third-party distribution rights follow from this review. |
