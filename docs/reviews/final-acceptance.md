# Candidate acceptance

Use [#13](https://github.com/joel-furrer/swiss-address/issues/13) for the current candidate and [#5](https://github.com/joel-furrer/swiss-address/issues/5) for the independent release decisions. The [earlier rehearsal](portable-results.md) and [DB-05 contract](database-integrity-triage.md#db-05-publication-contract) give the evidence and its limits. An executable reporting 0.3.0 alone cannot identify a release.

## Prepare one evidence record

Start with a fresh clone on x86_64 Linux with Nix flakes. Use a disposable system and an approved original ZIP for each private import. Only public synthetic input belongs in public CI. Confirm the candidate commit with the release owner, then run the following in Bash.

```bash
set -eu
umask 077
read -rp 'Candidate commit (40 lowercase hex characters): ' candidate
[[ $candidate =~ ^[0-9a-f]{40}$ ]]
git fetch origin
git switch --detach "$candidate"
test "$(git rev-parse HEAD)" = "$candidate"
test -z "$(git status --porcelain)"
git log -1 --format='%H %T %s'
git diff --exit-code v0.3.0-rc.1 HEAD -- db/migrations docs/openapi.json
```

Retain the commit, tree, reviewer name and role, date, environment, evidence location, observations, exceptions and an explicit **accept** or **reject** for each section. Keep raw diagnostics, licensed content, credentials and backup inventories private. Publish only the redacted decision. Repeat affected steps after any correction. Estimates exclude downloads, full imports and provisioning.

## Independent operator · 45–90 minutes

An operator who did not build the system must establish whether the public instructions are sufficient. Start without an existing database, cached configuration or private helper scripts.

1. Follow the [SQLite walkthrough](../guide/portable.md#start-with-sqlite), then the [NixOS examples](../guide/portable.md#deploy-on-nixos) on clean systems. Use a local PostgreSQL owner and a remote TLS reader. Confirm an unrelated login cannot connect and the reader cannot change source rows.
2. Use the [existing Db2 guide](../guide/first-address.md) and [standalone guest](../../examples/greenfield/README.md) on separately approved systems. Substitute the candidate revision for tagged software examples. Keep the application, administration tools and SQL from the same tree.
3. Record the active edition and nine counts. Repeat the identical import. Check `swiss-address health`, `swiss-address edition`, a known postcode search and [positive and negative validation](../guide/first-address.md#validate-the-first-address). Repeat after restarting the service, switching the guest configuration and rebooting **only the test guest**. Require the same selection and no automatic import.
4. Restore into independent state using the [portable](../guide/portable.md#back-up-and-restore) or [Db2](../guide/database-administration.md#offline-backup-and-isolated-restore) procedure. Compare migration history, digest, generation, provenance, verification, counts and queries. Confirm a wrong checksum fails safely. Record every undocumented manual step. Sign off installation and recovery separately.

## Independent DBA · 2–4 hours

The independent DBA must evaluate the effective grants, preserved data and transaction outcomes on the final build. Use a dedicated approved test database with the [private rehearsal controls](../guide/security-and-recovery.md#authorization-for-the-private-rehearsal). Never use school, production or unrelated databases.

1. Follow the [private database tests](../guide/database-administration.md#private-qualification). Review fresh migration and populated upgrade ledgers, seals and the actual inherited privileges of each identity. Test the same operation before and after a deliberate seal failure on a disposable copy. Require a clean positive control, refused mutation, unavailable reads and working liveness.
2. Compare source fields independently. Verify failed comparison, competing verification, a queued insert, blocked ledger access and reader recovery. Terminate an importer during a confirmed native utility and a verifier during a confirmed wait. Observe server sessions, utility, lease and lock state before recovery. Require one publication at most, no late row, no partial attestation, repeatable recovery and preservation of the prior edition on failure.
3. On synthetic data repeat both COMMIT interruptions with a controlled connection fault. Drop the request before forwarding, then on a fresh attempt forward it and discard the reply. Record client diagnostics, observed forwarding boundary, fresh-session generation and history. Do not log payloads. Require the first selection unchanged and the second advanced exactly once. Reject stale retries. Distinguish guarded activation from first publication. Reconcile by [inspecting durable state](../guide/security-and-recovery.md#cancellation-and-reconciliation).
4. Review the [reader outage](../api.md#search-during-publication), retention boundaries, independent restore, authenticated access and the remaining historical cases in the [acceptance register](rc1-results.md#release-and-site-decisions). Explicitly approve or reject DB-05 and record any untested case.

## Restored IBM instance · separate authorization and DBA acceptance

The license holder must confirm image rights and the exact upgrade scope **before acquisition**. The proposed rehearsal uses Linux amd64 `icr.io/db2_community/db2` on sequential disposable guests. Allow 1–2 hours after provisioning. Confirm this specific request only if permitted.

> I confirm entitlement and acceptance for 12.1.5.0 at sha256:e48ca934c29ab72d9e8b602929e6a52b64841cb7f8ef9426ee8cf5e1bc3e5fb3 and 12.1.6.0 at sha256:c59268135d4d120f4a39f0a577f48f0acd199d8dbe89c95c45b290ac41f0fd8b. I authorize acquiring these images and upgrading an isolated non-production copy restored under the original image, with verification and rollback. The original backup remains unchanged.

Follow the [restored-instance procedure](../guide/security-and-recovery.md#restored-instance-upgrade-prerequisite). Record both resolved manifests and builds. Require the same ledger, grants, selected and retained data, readiness and query results after upgrade and after separate recovery from the untouched original. A schema migration or an upgrade of the source alone cannot satisfy this gate.

## Accessibility · 20 minutes

A human reviewer must assess actual speech, keyboard reachability, zoom and physical touch. Use the [synthetic walkthrough and expected results](accessibility.md#human-acceptance). Retain browser, assistive technology, device and outcome per interaction. Report any inaccessible task even if automated scans pass.

## Distribution and release · 30–60 minutes

A maintainer authorized to approve distribution must review the exact package set and notices, including bundled libraries and manual assets. Run from the candidate checkout.

```bash
nix develop --no-update-lock-file -c just ci
bash .github/qualification/portable-identities.sh
nix build --no-link --no-update-lock-file .#manual .#rocky-service
for backend in sqlite postgres; do
    nix path-info -r ".#swiss-address-$backend-headless"
done
```

Compare the nine product identities and runtime closure digest with an independent builder. Inspect the actual archives, project license, dependency manifests and notices. Require no IBM media, authorized postal records or credentials in any public output. Confirm the portable runtimes contain no IBM libraries or Docker. Retain the artifact inventory and checksums. The MIT license covers the project code. Each deployment needs separate rights to postal data and any installed IBM products.

The release owner must reconcile outstanding decisions and [contribution checks](../../CONTRIBUTING.md) against the exact pin. Requalify changed artifacts, check the version, then authorize the reviewed annotated tag, release assets and matching documentation. Verify the anonymous install, asset checksums and version selector before closing either issue.
