# Database integrity findings and Phase 8 decision

Reviewed 2026-12-18 on the independent WSL builder. **Keep Phase 8 open.** The original assessment and proposals below describe `c01ff4a`. The owner approved WSL corrections after triage. Use the [current dispositions](#candidate-dispositions) and [desktop campaign](#desktop-campaign) for the reviewed 008 candidate. No private run or Phase 9 work has been authorized.

The supplied `docs/reviews/database-integrity-review.md` has SHA-256 `fe142d3451e005e42f436f7d3a34c709a3f577c0c65cca1d391689c75de4124d`. Its first 26 headings match the stated 5/17/4 split. Sections through DB-34 bring the total to **34** (5 P0, 23 P1, 6 P2). Count finding headings only, excluding the sample DB-01 row. Preserve the original unchanged. Its proposed invariants, SQL, new tables and acceptance checklist require separate review.

## Revision and evidence

The review identifies branch `refactor/idiomatic-nixos` and the last commit displayed for [db/migrations](../../db/migrations), `f8de04fa222c26a79ae35a2f48f04e89e9b155da`. It provides no immutable application revision. `git log -1 --format=%H -- db/migrations` confirms that commit. `git rev-parse f8de04f:db/migrations c01ff4a:db/migrations` returns `b35c96161d750b3fc5aae502ea94c4f2e03f6ad5` twice. `git diff --exit-code f8de04f c01ff4a -- db/migrations` is empty. Compare the findings with the complete candidate `c01ff4a18582f1e9761aed2ca659b7ec26109a66`. The subsequent [physical reproduction](../proposals/nixos-refactoring-progress.md#independent-physical-builder-2026-12-18) checkpoint `030b143` changed only tracking documents.

Compared with f8de04f, the candidate adds durable admission receipts, CLP cancellation and process group handling, bounded reader workers, and deployment and target checks. See `crates/db2/src/lib.rs`, `crates/import/src/{lib,clp}.rs`, `service/src/worker.rs`, `db/{authorize,provision}.sh`. Those changes alter several failure paths. The SQL remains the same. The external report reviewed the migrations and database README, with limited caller coverage.

Source references below use M001–M007 for the numbered SQL files, D for `crates/db2/src`, I for `crates/import/src` and A for `acceptance`. The [requirements](../requirements.md), [edition contract](../product.md), [ADR 0004](../adr/0004-nixos-deployment.md), [source semantics](../data/discovery.md) and [operator controls](../guide/database-administration.md) govern the decisions. CHADDRR reads, CHADDRW stages and publishes, CHADDRM owns the schema and manages editions. Even a trusted writer can call its granted SQL routines out of order. [ADR 0003](../adr/0003-native-workspace.md) explicitly assigns atomic publication and writer exclusion to Db2 procedures. An arbitrary DBA can change the objects themselves.

**Evidence key.** Each entry names existing coverage, its limit, the required next test, related IDs and the evidence to revisit if changed. W means public WSL work. DDL, CALL, authorization, lock, utility, transfer and latency outcomes marked IBM require separately authorized disposable native desktop Db2 LUW 12.1.5.0 guests. Test source alone establishes coverage intent. Only recorded runs count as historical passes.

- **SQL** — `db/test-live.py` default, `--bulk-lease` and `--provenance` passed on CHADDRT. `transaction_visibility` separately exercises uncommitted inserts, rollback, kill and a publisher lock timeout. See [failure drills](../proposals/nixos-refactoring-progress.md#rechecks-and-failure-drills).
- **Editions** — `A/edition_update.py:113–154` covers A/B reads, routing, failed imports, older and conflicting updates, reactivation, protected previous selection, repeated pruning and retired replay. See [edition evidence](../proposals/nixos-refactoring-progress.md#performance-and-edition-evidence).
- **Writer** — `ingest/test_interruption.py` exercised TERM and KILL after a committed header. [Final controls](../proposals/nixos-refactoring-progress.md#final-fault-controls-on-the-standalone-candidate) include C/w1 remote contention, disk exhaustion, corrected receipt persistence and C/published attempt 66. C/tx interrupted **reader** commit and rollback.
- **Reader** — `A/schema_compatibility.py`, R/ddltest, [T/drift](../proposals/nixos-refactoring-progress.md#standalone-failure-and-recovery-controls) and C/tx cover the 007 ledger, selected blocking schedules, a removed row on a warm worker and failed completion. [006 transition evidence](../proposals/nixos-refactoring-progress.md#phase-8-acceptance-decision) is narrower.
- **Roles** — `A/admin-privileges.sh:13–26` checks selected real 42501 denials and the reader projection. `nix/tests/admin-workflows.py` checks synthetic orchestration. Neither inventories all effective grants.
- **Source** — `tests/{inspect,stage,observations}.rs`, `src/{domain,schema,record,archive}.rs` tests and the public probes below. They stop before database writes.

### Public verification on WSL

`cargo test --workspace --locked --offline -j 2` passed all 64 tests in 16.56 s. A read-only check of M001–M007 found 48, 37, 1, 4, 17, 8 and 5 `@` terminators respectively, all at line ends with nonempty statements and a final terminator. This is a delimiter check, not compilation.

For the public probes, use the independently built `default` executable's `swiss-address stage ZIP NEW_DIRECTORY` in a fresh temporary directory per case. Convert `research/discovery/fixtures/sorting.utf8` to CRLF Windows-1252, write one stored ZIP member `Post_Adressdaten20440229.csv`, and change one field per case. The control passed. Header alone, VDAT 20440230, GILT_AB_DAT 20410229, ONRP `+11`, three-digit POSTLEITZAHL and 19 copies of `é` in ORTBEZ18 failed. Eighteen copies, three spaces, short numeric ONRP `1`, APLZ `000000` with zero BBZ and unknown BBZ `999999` passed staging. References are checked later. Replacing only the first `Essaidorf` with `Essaidorx` in a second control changed R01 DEL SHA-256 while preserving row count and every field's byte total and empty count. This demonstrates the limitation of those aggregates alone. No stored row was altered or compared on WSL.

## Findings register

Headings give original → assessed priority, status and earliest required boundary. P0 requires a fix or decisive disproof before closure. P1 denotes material risk or qualification work. P2 denotes bounded hardening, clarification or design choice. A Phase 8 decision or test gate need not imply an implementation defect. “Release” means before releasing the affected path. “Debt” denotes nonblocking work. References to other IDs identify dependencies.

### DB-01 · P0 → P0 · Confirmed · Phase 8

M006 `publish:20–164` inserts nine audit rows before 75016, then updates state (including M003/M005 triggers and lease release) before the pointer and selection event. M007 `record_import_build:6–22` inserts the lease before confirming a matching open attempt. A closed attempt still satisfies the foreign key. [Db2 SQL PL, pp. 68–69](https://public.dhe.ibm.com/ps/products/db2/info/vr121/pdf/en_US/db2_sql_apps_121.pdf#page=69) makes an ordinary procedure block non-atomic by default. A caller can commit earlier successful statements after a later signal. Trigger atomicity covers its own statement. SQL tests assert stale rejection and pointer stability without checking all side effects. Persistence after a failed driver-autocommit CALL remains unmeasured.

`D/lib.rs:159–179,215–274` turns autocommit back on before build, registration and publication. `I/lib.rs:281–309` accepts PUBLISHED after reconnect. Move cheap checks first. Prove server-side atomic blocks for multi-write routines or equivalent scoped rollback with re-signal, preserving unrelated caller work. Use explicit Rust transactions and discard uncertain sessions. Verify durable transition evidence under DB-04/10/11, including a successful publish already superseded by another. Keep committed native IMPORT batches separate.

**IBM regression.** Fault after audit, at stale/chronology/position checks, between state and pointer, and after lease insertion on a closed ID. Exercise rollback, deliberate commit after error, real CLI autocommit and lost success response. From a fresh session compare audit, lease, state, digest, pointer and history, then retry only a proven abort. Repeat SQL, Writer and Editions atomicity evidence.

### DB-02 · P0 → P1 · Design trade-off · Phase 8 decision

M005 `begin_import:125` captures A. M006 `publish:157` and M007 `manage_edition:35–58` compare current identity. A→B→A passes equality even though the protected previous selection changed. Editions checks stale A versus B. `docs/product.md:107–119` promises expected active digest and current previous protection, without a change counter. A stale destructive plan matters, but no violation of the advertised equality check is shown.

Retain equality unless the owner requires detection of every intervening selection. With DB-03/08, test ABA between admission and claim and between inspection and prune, including no-op activation and prior-selection changes (IBM). If required, increment a control generation transactionally on real changes and add an opt-in expected generation with an explicit old-client policy. Never synthesize historical generations. Repeat Editions and CLI compatibility if changed.

### DB-03 · P0 → P0 · Unverified race · Phase 8

M007 `manage_edition` takes the pointer X lock and tests lease existence. `record_import_build` inserts without that lock. The M005 predecessor share lock normally ends at receipt commit. Unique slot 1 serializes claimants, without proving exclusion of management. C/w1 kept begin and claim uncommitted together. SQL tests two claimants. Neither pauses management after an empty check. [Db2 isolation levels](https://www.ibm.com/docs/en/db2/12.1.x?topic=issues-isolation-levels) distinguish qualifying-row stability from phantom prevention. Access paths and implicit locks matter.

**IBM regression.** Use deterministic two-session barriers both ways, observing waits, commits and rollbacks for ACTIVATE, RETIRE, claim, fail and publish. Include a previously committed STAGING row. Require a valid serial outcome and bounded waits. Prefer a shared short control-row protocol with a consistent order (DB-01/04/22), never a transaction across IMPORT. Repeat Writer contention and Editions management evidence.

### DB-04 · P0 → P0 · Confirmed · Phase 8

M002:181–214 grants CHADDRW procedure execution and raw INSERT. M005:119–136 accepts one expected row. M001:31–37 accepts R00 at position 1. A new digest, later date and matching header alone satisfy M006:39–129 and M003's position check. Empty child sets have no broken references. M006 never requires input_source, importer/schema, ownership of the lease or even the five mandatory families. M005 only deletes the closing attempt's lease. A second writer can therefore meet the written publication conditions while another owns the slot. SQL already intentionally publishes without receipt metadata (`db/README.md:39`). The header-only and foreign-lease variants are static counterexamples pending IBM execution. Normal staging rejects header-only input and `I/lib.rs:85–137` additionally requires R01/03/04/06/08.

For all new publications under the same locks require own lease, recorded compatible build, matching M004 receipt, mandatory families and validated frozen rows. Preserve genuine historical unknowns. Bring positive fixtures through admission, with no fixture bypass. IBM must reject missing or foreign lease, each absent fact/family, closed and wrong-version calls, and confirm no pointer/audit change. Recheck SQL, Writer, Roles and Editions. DB-01/03/05/13/21 apply. Metadata alone cannot authenticate an archive.

### DB-05 · P0 → P1 · Partially confirmed · Phase 8 decision

`src/archive.rs` hashes the processed snapshot. `src/stage.rs` and `I/bulk.rs:14–45,103–155` verify DEL bytes on prefixing, utility counts and warnings. M003/M006 validate structure. `ingest/verify_edition.py:59–101` compares receipt and aggregates **after** publication. The public equal-length example defeats the totals alone, while the DEL hash distinguishes those inputs. No normal-path substitution was observed. REQ-0001–0005 require fidelity. Independently proving every stored value on every run adds a cost and trust decision.

Require a W independent fixture oracle and IBM ordered field comparison with deliberate same-width substitution, row swap, NULL/empty, Unicode and leading-zero controls before accepting the corrected path. If runtime proof is required, derive expectations independently from the verified member, compare a framed stream by tag and position inside the publication freeze, and test a late INSERT. A writer-supplied second hash cannot attest against that same writer. Decide who vouches for the source before adding tables. Repeat source, Writer and timing evidence for any runtime change (DB-04/16/23).

### DB-06 · P1 → P1 · Confirmed · Phase 8

M001:264–299 `h00–h08` expose PUBLISHED attempts through grants in M002 even after M007 sets `retired_at`. M005 `editions` filters retirement. `D/editions.rs:100–119` commits deletion batches, so a direct CHADDRR query can see a retired or partly reclaimed edition. The API first pins an eligible ID (DB-15). Editions verifies refusal of reactivation and replay, without probing all granted views.

Filter the historical views on retention and require current views to target a retained publication. Preserve column order and grants (DB-12/25). IBM should inspect all 18 views as the real reader before retirement, after the marker and between batches, including an already pinned reader. Repeat Editions, Roles and Reader with DB-29.

### DB-07 · P1 → P1 · Partially confirmed · Phase 8

`src/domain.rs:107–126`, `src/schema.rs:45–70` and Source reject invalid calendar dates. M001 stores CHAR(8) and VARCHAR(8). M005 checks digests and orders text, M006 checks header equality. With direct SQL an invalid late VDAT can poison future ordering. GILT_AB_DAT validation is also application-side.

Keep lexical fields. Require exact ASCII length and real calendar validity for new publication inputs under DB-04/08. Avoid a destructive DATE conversion. Profile legacy values read-only. W and IBM should compare leap centuries, zero year, padding, invalid months, malformed R01 dates and a valid successor after rejection. Repeat direct SQL, Source and chronology checks.

### DB-08 · P1 → P1 · Partially confirmed · Phase 8 decision

M005 `check_chronology:34–42` rejects a date at or below the predecessor and conflicting dates anywhere in published history. January→March→reactivate January→new February passes the predicates. Editions tests older and conflicting input **before** rollback. REQ-0017 says reject older automatic updates. The comparison baseline after reactivation is ambiguous.

Recommend a highest-ever published date including retired rows for automatic advances, retaining explicit activation and digest replay. That changes currently possible behavior. Approve the baseline first. Under DB-02/07 locking test the sequence, retirement of March, a same-day correction, replay and April in IBM. Repeat Editions and scheduled import evidence.

### DB-09 · P1 → P1 · Confirmed · Phase 8

M005 `begin_import:125–132` matches `published_digest` and rejects retired replay. `I/lib.rs:278–284` skips build and registration on replay. A contradictory member digest, name, date, code or count can return PUBLISHED. This misreports identity even though replay does not rewrite rows. SQL provenance tests conflicts in M004 registration on a different path.

Under the selection lock compare all immutable content facts, including byte-sensitive names and NULL cases, on replay. Keep local acquisition names separate (DB-33). IBM should vary one field at a time, change only basename, race retirement and verify unchanged original receipt, pointer and lease. Repeat Writer replay and Editions with DB-04/05.

### DB-10 · P1 → P1 · Confirmed · Phase 8

M002 `fail_import:28–36` ignores zero updated rows. `D/lib.rs:252–267` treats CALL success as success. `I/lib.rs:324–362` reads state again in recovery, but automatic cleanup after a fresh STAGING read can race closure. Writer covers ordinary failure, without distinguishing a lost race from success.

Check the transition count under the common guard. Preserve the first diagnostic. Define identical FAILED replay as harmless, reject unknown/NULL, PUBLISHED and conflicting reasons with stable outcomes, then re-read on ambiguity. Keep the CALL shape. IBM should race fail/fail and fail/publish, checking lease and event exactly once. Repeat Writer recovery and SQL with DB-01/11/20.

### DB-11 · P1 → P1 · Partially confirmed · Phase 8

M005:6–15 durably reserves one writer and releases on closing state. `I/lib.rs` persists the receipt before admission commit, refuses cleanup on UnconfirmedUtility and locks a private recovery directory. `I/clp.rs:200–252` tests descendant cleanup. Writer tests crash recovery. An orphaned lease deliberately blocks reuse. A local file lock cannot prove remote utility quiescence or ownership by the presented run. CHADDRW can currently fail any STAGING ID it knows.

Keep explicit reconciliation, no time-based takeover. Check server, attempt, digest, utility/session absence, lease and outcome before closing. Bind new receipts to the actual claim and keep old receipts on an explicitly reviewed recovery path. If hostile same-role processes are in scope, require a separate recovery authority or enforced claim capability, not a caller-supplied label. W test mismatched receipts. IBM pause/resume a surviving utility, kill after claim and during completion, race recovery and retry. Repeat Writer and C/w1 with DB-01/03/10/21.

### DB-12 · P1 → P1 · Confirmed · Phase 8

M001:19–23 seeds one row. PK and FK enforce at most one slot and referential existence. A privileged deletion, NULL after publication or reference to an ineligible attempt makes M005 `editions` lack a current row. `D/reader.rs:94–105` treats Unavailable as compatible empty. M006:157–162 does not assert that exactly one pointer changed. Roles denies reader UPDATE. No ordinary reader deletion path is shown.

Expose minimal invariant status in the same pinned transaction. Distinguish initial NULL from lost state, validate each transition and its affected count, and guard deletion where supported. Preserve ready/unpublished on a genuine empty database. IBM inject missing row, NULL, FAILED, STAGING and retired targets in an isolated clone. Require 503, failed publication and unchanged audit. Repeat Reader and Editions with DB-01/06/14.

### DB-13 · P1 → P0 · Partially confirmed · Phase 8

Elevated because a writer can advance the directory while the qualified reader rejects the ledger. M007:9–11,32 compares MAX to 7. Missing interior rows or bad hashes can pass and NULL makes the comparison unknown. M006 publication has no ledger gate. `D/lib.rs:93–129,215–274` verifies identity and supplies a version. `D/editions.rs` can also reclaim across independent commits. Reader and `D/migrations.rs:35–89` already check exact ordered hashes. `nix/admin/manifest.sh` verifies selected administrative operations only. T/drift exercised the reader, not mutations.

Reuse the embedded manifest in every mutating Rust transaction, including each reclaim batch, via a reviewed narrow projection for CHADDRW and owner checks. Also protect direct SQL entry points. Evaluate a separately owner-sealed expected manifest populated by the migrator in the same DDL transaction from compiled digests, inaccessible to writers. Compare both directions under retained locks. Avoid embedding a migration's own hash inside itself or trusting writer-provided hashes. A simpler client-only check leaves the direct grants exposed. Reject old writers before mutation. See DB-04/21/26/27.

W test exact length, hashes and extra rows. IBM test empty, gap with MAX intact, changed checksum, future row, concurrent ledger change, direct CALL and older binaries. Confirm no mutation and recovery after exact restoration. Repeat Reader, Writer, Roles, migration and restore manifest checks.

### DB-14 · P1 → P2 · Design trade-off · Phase 10 review

ADR 0004 and T/drift scope the hash check to the ledger. A privileged replacement of a trigger, grant or view with an unchanged ledger is outside that proof. No catalog corruption was found. Keep owner access controlled. Prefer a DBA preflight for critical triggers, routine validity, columns, indexes and effective grants over a new universal fingerprint or reader catalog authority. IBM test altered trigger/view and revoked grant on disposable copies under DB-21/26. Revisit deployment evidence only if adding a drift claim.

### DB-15 · P1 → P2 · Already mitigated · Phase 8 regression

`D/reader.rs:71–131` holds one non-autocommit connection through verification, selection, operation and completion. `D/reader/db.rs:59–114,166,241` pins a retained ID with RS kept share locks after an RR manifest check. `D/reader/cascade.rs` binds that ID. The asserted unpinned multi-query path is absent. Reader and Editions cover DDL blocking, warm corruption, failed completion and A/B visibility. They do not force retirement during an in-flight historical cascade.

Keep the transaction and discard policy. With DB-06/22/29 in IBM, pause between selection and the final dependent query, attempt activation and prune, then commit, rollback or drop the connection. Require a complete pinned answer or a bounded failure. Recheck Reader and retained reads when changing the views.

### DB-16 · P1 → P1 · Partially confirmed · Phase 8

`research/discovery/dictionary.tsv`, `src/schema.rs:45–70` and `src/record.rs:61–84` already enforce ASCII decimals, maximum widths, required nonempty values and exact postcode components. M001 numeric projections and M003 code checks cannot establish all lexical rules. Source accepted a spaces-only required name. Whether to reject it requires publisher evidence. The dated format PDF in `docs/data/discovery.md:9` was absent on WSL and the public link could not be independently retrieved. Do not invent minimum ID widths or trim source strings.

Align publication eligibility for proven constraints with the existing dictionary and projections (DB-04/07/32). W and IBM differential cases should cover signs, spaces, empty values, leading zeroes, classification codes and duplicate numeric identities. Recheck Source, direct SQL and a native import. Escalate whitespace policy separately if the guide requires a stricter rule.

### DB-17 · P1 → P2 · Incorrect as a blanket claim · Release

[ADR 0001](../adr/0001-import-and-publication.md), `src/record.rs:476–538`, `src/domain.rs`, M006:80–148 and `docs/data/discovery.md:65–80` already distinguish missing delivery office, zero PO box, missing/zero/unresolved AGGLONR, paired-zero routing observation, nonzero BBZ and required APLZ resolution. A resolved routing mismatch remains observable. Address lookup uses the street locality. The universal missing-policy claim overstates residual test gaps.

Keep these rules. Extend Source and Editions under DB-16 with NULL/zero/nonzero combinations, mixed zero/valid, unresolved and distinct resolved postcodes in W and IBM. Verify exact audit counts and search locality. No evidence displaced unless rule semantics change.

### DB-18 · P1 → P2 · Enhancement · Future

M001 `audit` keys counts by attempt and rule. M006:12–18 calculates the new rule on retained history. `D/editions.rs:18–24` already distinguishes absent from zero via a left join. Editions checks 0 and 1. No persisted per-rule evaluation time or implementation revision exists. That limits attribution without establishing a false count.

Keep rule names immutable in meaning. Specify a new key for a changed definition before considering a separate evidence table. With DB-26, verify unmeasured retired, measured zero, positive and recomputed retained results across an IBM upgrade. Revisit catalogue and audit interpretation only if changing the contract. Never backdate evidence.

### DB-19 · P1 → P2 · Enhancement · Future

M005:17–32 captures selection changes and seeds the then-current selection. It does not reconstruct earlier events, unchanged-pointer operations, individual humans or reasons. `D/editions.rs` uses the technical owner. Editions exercises operations without establishing human attribution. There is no approved individual-audit contract.

Keep selection history transactional. Correlate protected operator records with technical actions before adding an event schema. If required, define trusted identity and redaction first. W check redaction, IBM verify exactly one committed event, rollback, recovery, no-op and prune behavior with DB-01/02/11. Requalify lifecycle evidence only for an adopted change.

### DB-20 · P1 → P2 · Partially confirmed · Release

M006 uses 75015 for several relationships. `D/lib.rs:17–44` retains SQLSTATE and native number without branching on English SIGNAL text. `I/bulk.rs:47–103` separately checks utility summaries and diagnostic codes, failing closed. SQL and Editions assert states, and bulk unit tests reject incomplete counts and unknown warnings. No demonstrated unsafe retry based on message wording.

Preserve existing states. Document conflict, input rejection, transaction abort and uncertain completion separately for DB-01/10/13. W and IBM test 23505, lock rollback, multiple invalid fields, locale changes and disconnect without a promised first trigger or blind retry. Recheck CLI diagnostics and recovery when adding outcomes.

### DB-21 · P1 → P1 · Partially confirmed · Phase 8

`db/authorize.sh:5–43` checks target and owner and grants utility packages and selected catalogs for a restrictive database. M002/004/006/007 grant application capabilities. `I/lib.rs:142–213` separates the statistics helper. Roles proves specific denials. It cannot exclude ambient groups, roles, PUBLIC, schema authority or routine-definer effects. No extra effective grant is established here. DB-04 is an allowed path needing stronger invariants.

Preserve native IMPORT and fixed-target statistics. Inventory effective rights after fresh setup, upgrade and restore. IBM test R denied staging, management, ledger details and writes, W denied base updates/deletes, management, grants and bypass publication, and M allowed only intended operations within the dedicated target. Test actual service OS identities, utility packages, wrong target and new projection access. W retain wrapper tests. Repeat Roles, Writer and restore authorization with DB-06/13/26.

### DB-22 · P2 → P1 · Design trade-off · Phase 8

[ADR 0002](../adr/0002-db2-delivery.md) intentionally freezes all nine input tables. M006:30–43,157 takes data locks then attempt then pointer. M007 management takes pointer then accesses attempts and lease. Migration takes ledger then attempt. Reordering only one path can introduce a wait cycle or a writable interval. Severity rises for the proposed DB-01/03/11 changes. No actual deadlock cycle was established.

Keep the freeze until a narrower design proves equivalent. SQL transaction_visibility tests blocked INSERT versus publish, not the full graph. IBM collect wait edges, escalation, deadlock victim and timeout outcomes with manager, utility, failure, reader, GC and migrator barriers. Recheck C/w1, Writer and Reader. See the ordering constraints below.

### DB-23 · P2 → P2 · Unverified performance risk · Phase 10 review

M003 scans the union for positions and M006:50–154 computes counts, relationships and audits. Logical references do not establish physical scan counts. [Historical full import](../acceptance.md) and `A/manifest_timing.py` measure different workloads from the corrected publication critical section.

Keep checks intact. IBM capture representative plans, rows read, elapsed validation, log and temporary space, lock duration and concurrent API latency with DB-05/22. Set a budget from measurements before combining scans. Repeat the affected performance comparison if SQL changes. No candidate full-corpus throughput claim.

### DB-24 · P2 → P2 · Design trade-off · Debt

M005, M006 and M007 replace build and management routines for different ledger versions. Historical copies are needed to reproduce intermediate schemas. `nix/tests/admin-workflows.py:251–258` checks selected 006/007 text and grants. It does not execute an upgrade.

Leave every existing byte intact. Share a forward compatibility assertion only where DB-13 benefits. Prefer W manifest and IBM behavior tests across supported upgrades under DB-26 to a second generated source. No existing result changes from retaining history.

### DB-25 · P2 → P2 · Design trade-off · Phase 8 with DB-06

M001:264–299 projects `r.*`. Current API SQL selects specific columns, and no unexpected column exposure was demonstrated. Recreating a view against evolved tables could change its shape. Follow [Db2 CREATE VIEW](https://www.ibm.com/docs/en/db2/12.1.x?topic=statements-create-view) and check the actual catalog.

List existing columns explicitly when replacing views. Preserve names, order, types and approved grants. Reader and Roles do not compare all columns. In IBM compare before/after catalog and client metadata, invalidate/revalidate on a disposable copy and test an additional private column. Repeat DB-06/21 view tests. No standalone migration for style.

### DB-26 · P1 → P1 · Partially confirmed · Phase 8

`D/migrations.rs:107–159`, `A/schema_compatibility.py` and [desktop rehearsal](../proposals/nixos-refactoring-progress.md#restore-compatibility-and-security-findings) cover fresh setup, stock 006 denial, 006→007, faulted 007 and verified replay in selected states. The 007 profile rollback and a six-row damaged 007 are different from a successful candidate reader and rollback on untouched 006. Prior binaries returning correct 007 fixture answers do not attest the schema.

Test the supported paths in the cutover plan below, including the unresolved 006 case, prior binaries, active/previous/retired/failed attempts, empty, unfinished and interrupted upgrades, authorizations and repeated migration. W exercise the version matrix. IBM repeat Reader, Roles, Editions, migrator and restore on the target. Do not silently support or remove 001–005 as deployment starting points (DB-13/27/34).

### DB-27 · P1 → P1 · Partially confirmed · Phase 8

`D/migrations.rs:118–158` holds ledger X, checks exact prefix, takes attempt X and rejects STAGING for later migrations. Each version commits separately. `nix/modules/admin.nix` adds host/container exclusion. `nix/admin/physical.sh` checks staging and lease for backup. These do not fence another host, every GC batch, a closed attempt's stray lease or work between migration commits. R/ddltest and the maintenance-lock drill test specific conflicts.

Retain operator quiescence. Add orphan and incompatible-state preflight and per-operation checks under DB-13/22. IBM race two migrators, a prior writer, reader and paused reclaim, interrupt between versions and inspect the committed prefix before resuming. Repeat cutover and restore evidence under DB-26. No online migration claim.

### DB-28 · P1 → P2 · Design trade-off · Release

[ADR 0002](../adr/0002-db2-delivery.md) and `docs/product.md:119` explicitly retain failed rows for diagnosis. `D/editions.rs:100–119` only reclaims retired publications. Writer verifies retained committed rows, and the disk drill exhausted import work space. Neither establishes database capacity under repeated failures.

Publish a restricted operator size inventory, capacity threshold and pause policy. IBM measure repeated failed batches and prove no attempted cleanup of open, leased, selected or retained attempts with DB-11/29. A new purge needs separate retention and destructive authorization. No prior recovery result displaced by monitoring alone.

### DB-29 · P1 → P2 · Already mitigated · Phase 8 regression

M007:41–58 protects active and previous and allows repeated RETIRE. `D/editions.rs:100–119,154–166` deletes only retired rows by digest in reverse table order, up to 5,000 per statement. Remaining rows encode progress. The proposed extra lifecycle states are unnecessary for resumability. Editions repeats a completed prune. It does not crash mid-batch.

Keep the current algorithm subject to DB-06/13/22/27. IBM kill after one committed batch of a larger fixture, inspect partial cleanup through both identities, change active selection, reject stale expectations and resume with a fresh one. Verify metadata, counts, active and previous. Repeat pruning and historical reader tests.

### DB-30 · P2 → P2 · Design trade-off · Phase 9 documentation

M001:2–22 reuses attempt ID as the internal selected key. `D/reader/db.rs:75–115` skips that field in serialized results and exposes the archive digest. `D/editions.rs:18–70` distinguishes attempt and SHA. Editions follows both. No identity confusion reproduced. Clarify receipt ID, digest, active selection and repeated attempts with DB-09/33. W check public JSON and failed/retried catalogue examples. Keep IDs and API stable. No requalification for prose.

### DB-31 · P1 → P2 · Partially confirmed · Phase 9 documentation

M001 and M005 distinguish VDAT from database timestamps, but `D/editions.rs:19–20` renders timestamps without explicit zone. Lifecycle guards use date, digest and selection ID. No chronology decision was shown to depend on interpreting local times. Source covers leap dates, without DST round trips.

Document the actual database clock and precision per deployment, retaining original zone-unknown history. With DB-07/19 test W serialization and IBM cross-zone/DST display before promising UTC. New timestamp fields or wire changes need a separate decision and catalogue compatibility test. No existing date evidence lost.

### DB-32 · P1 → P2 · Partially confirmed · Release

`src/schema.rs:45–70` counts decoded characters for text and ASCII bytes for decimal fields. The dictionary marks ORTBEZ18 as V18. M001:48 reserves VARCHAR(72). Source proved the parser's 18/19 boundary. Wider storage is deliberate headroom. [Db2 string units](https://www.ibm.com/docs/en/db2/12.1.x?topic=list-character-strings) and direct INSERT behavior still require target inspection.

Use DB-16's dictionary tests, without shrinking historical columns. W and IBM test maximum ASCII, Windows-1252 multibyte equivalents after UTF-8 encoding, overlength, padding, NULL and zero length. Record database units, driver lengths, warnings and exact retrieved bytes. Repeat Source and native round trips for affected fields.

### DB-33 · P2 → P2 · Design trade-off · Phase 9 documentation

M004:3–35 enforces one original receipt. M005 replay and `I/lib.rs:278–287` skip re-registration. `ingest/verify_edition.py:61–72` expects the original basename, so comparing a renamed replay's stage can fail despite identical bytes. SQL tests conflicting re-registration, without renaming an actual replay.

Keep the original acquisition and state which manifest the verifier expects. W compare exact bytes and changed local name. IBM replay the renamed ZIP under DB-09 and verify unchanged provenance, no new attempt and correct original receipt. A history of every acquisition would be a separate feature. No repeated load or backfill.

### DB-34 · P1 → P2 · Confirmed · Phase 8 before 008

`D/migrations.rs:5–35,137–154` hashes embedded file bytes in a fixed order, then splits on every `@`, trims and skips empty fragments. It cannot handle `@` in literals or comments and accepts missing final and empty delimiters. Current files passed the delimiter check above. The manifest unit test covers hashes, without testing statement boundaries. Risk is latent in reviewed future scripts.

Prefer a constrained format and fail-fast lint before DDL over a general parser. W enforce contiguous filenames, exact list agreement, a terminal delimiter per statement, no empty fragments or embedded delimiter in strings/comments, and preserve multi-line SQL PL, escaped quotes and semicolons. IBM test a failed later statement, ledger rollback, uncertain commit and clean reapply under DB-24/26. Repeat migrator evidence if execution changes.

## Decisions and implementation order

**Gate summary.** Three critical weaknesses are visible in the code (DB-01, DB-04 and the mutation side of DB-13). One critical schedule needs real engine evidence (DB-03). No production corruption, committed split publication, lock race or unauthorized grant was observed. DB-02 and DB-05 remain decisions. DB-15 and DB-29 have concrete mitigations. DB-17's blanket claim is rejected. DB-32 overlaps DB-16 but requires a distinct storage round trip. DB-09 concerns content replay and DB-33 concerns acquisition naming. No ID was dropped as a duplicate.

| Assessed priority | Count | Finding numbers |
| --- | ---: | --- |
| P0 | 4 | 01, 03, 04, 13 |
| P1 | 14 | 02, 05, 06, 07, 08, 09, 10, 11, 12, 16, 21, 22, 26, 27 |
| P2 | 16 | 14, 15, 17, 18, 19, 20, 23, 24, 25, 28, 29, 30, 31, 32, 33, 34 |

### Owner decisions before corrections

1. Approve one forward schema change for the verified weaknesses and a narrow authority model. Treat direct CHADDRW calls as fallible. Decide whether protection against a malicious process sharing CHADDRW also requires a separately trusted source or recovery identity. A malicious schema owner remains outside the application boundary.
2. Confirm equality versus generation semantics (DB-02), highest-ever versus current date (DB-08), and whether equal-date corrections ever get a separate workflow. Default recommendation keeps digest comparison, rejects conflicting automatic updates and protects the historical high-water mark. Keep original acquisition facts.
3. Choose independent value comparison in qualification or on every publication (DB-05). Require representative timing and a freeze before approving an inline claim. Obtain the approved publisher guide for unresolved blank and width semantics. Do not silently add a minimum width, overwrite old facts or delete failed rows.
4. Confirm supported upgrade starts and legacy reader duration. Review the existing private-build and 006 decisions separately. New permissions, contract changes, real fixtures and state-changing tests need explicit approval.

### Work packages after approval

1. **Capture failures first.** W extend `db/test-live.py`, `A/edition_update.py`, `A/admin-privileges.sh`, `A/schema_compatibility.py`, `ingest/test_interruption.py` and public Rust fixture tests. Add delimiter checks before introducing new SQL. Verify the harness refuses wrong targets and identities. On disposable IBM 007 reproduce DB-01/03/04/06/12/13 with baseline snapshots. Use bounded barriers and a fresh observer, not sleeps. Save states and wait edges privately. Reassess any disproved schedule before coding.
2. **Make admission, close and selection consistent.** In D and I and one proposed forward `008` address DB-01/03/04/09/10/11/13/21/22 together. Preserve [ADR 0003](../adr/0003-native-workspace.md) ownership. Combine begin, claim, build and registration for NEW in a short transaction with the durable receipt before commit. Preserve safe replay. Record how to resolve a receipt preceding a failed commit. Keep utility batches outside. Make publish a separate atomic transition. Require a single valid control row, open owner, proven facts, frozen validated rows and exactly one resulting history event and pointer change. Compare a new event for the identified attempt with its predecessor even if another selection has since won. Preserve lease and evidence on an ambiguous result. Never blindly fail, delete or replay.
3. **Validate the lock order before finalizing 008.** Start with the exact ledger gate. Freeze raw tables in fixed order before taking lifecycle locks where a freeze is required. Serialize short transitions on the existing singleton before attempt and lease mutations. Check for ordering inversions with INSERT triggers that already touch raw tables, reader share locks, failure cleanup, migration and batch deletion. Include in-flight inserts during failure and late attempts by a resumed utility. If lock conversion or a wait cycle appears, revise the ordering or quiesce the conflicting path. Never assume a work-directory flock coordinates hosts. Treat admission and management as linearized at their protected operations. Keep migration, restore and external DBA changes in a drained window.
4. **Complete the same forward change before first application.** Implement pointer validation, retention-filtered explicit views, approved chronology, source gates and compatibility under DB-02/05–08/12/15–17/25/29/32. Adapt every positive fixture to the new protocol and preserve each original negative case's intended cause. Maintain public CLI, HTTP, SQL argument shapes and local native IMPORT wherever possible. If authority or input changes require a versioned entry point, deny the unsafe old route only under an approved cutover. No hidden bypass for synthetic data.
5. **Cut over and requalify.** Follow DB-26/27/34 and the matrix below. Keep approved 008 bytes immutable after application. A further database correction requires a new version. No broad generator, alternate database, automatic migration, new audit system or destructive retention job is proposed.

### Upgrade and rollback controls

- Keep 001–007 byte-identical. Append 008 to `D/migrations.rs::FILES`, update both fixed `FETCH FIRST 8` bounds to supported count plus one and test a ninth row. Revisit hard-coded versions in routines, `nix/admin/manifest.sh`, `nix/modules/admin.nix`, `nix/tests/admin-workflows.py`, `A/schema_compatibility.py` and the privilege and lease probes. Verify fresh and upgraded routine grants, dependent views, schema ownership, and the separately generated expected hashes. No new base-ledger access for ordinary readers or writers.
- Check a verified protected backup and isolated restore first. Inventory hashes, all selections, retained and retired attempts, legacy unknowns, audit facts, staging, leases, partially reclaimed data, expected grants and available log space. Invalid pointers, contradictory history, live utilities or unexplained rows stop the migration for supervised reconciliation. Never manufacture receipts or silently mark a damaged attempt valid.
- Drain all readers and writers, suspend timers, exclude owner maintenance, utility sessions and other hosts. Start the reviewed owner migrator explicitly. Verify the exact committed prefix after any interruption. Reapply only after reconciliation. Recheck hashes, permissions, active and previous selections, historical eligibility, counts and authenticated read/write behavior before reopening.
- Qualify fresh→008, a populated 007→008 and the supported 006 transition through 007. Cover the conditional 006 grant and actual rollback on unchanged 006 separately. Exercise intermediate prefixes for resumability. Preserve explicit compatibility branches for supported reads or obtain approval to withdraw them. The current 007 reader rejects an eighth row. Block older writers, including direct CALLs, at cutover. Roll back software only onto a proven compatible schema. For an incompatible downgrade restore separately, reconcile intervening writes and switch deliberately. No down migration or assumed NixOS data rollback.

### Requalification scope and closure

| Scope | Required evidence before closing affected gates |
| --- | --- |
| REQ-0001–0005, 0017, 0025 | W run locked workspace, source, receipt, cancellation, migration and administration checks. IBM run one coordinated synthetic import campaign with faulted SQL, native IMPORT, exact field oracle, replay, race barriers, recovery, chronology, selection, prune and writer privilege denials. Reuse the same known baseline through isolated copies. |
| REQ-0006–0008, 0011–0012, 0016, 0023–0024 | IBM run pinned search, validation and cascade under concurrent selection and reclamation, readiness for empty versus broken, exact ledger faults on reused sessions, denial controls and transaction completion. Rerun focused latency and lock measurements after changing SQL. |
| REQ-0022, 0024, 0026 | One fresh target plus supported upgrade copies, migration interruption and replay, older binary cutover and one protected backup of the corrected schema with isolated restore and reader/writer checks. Keep prior storage, negative TLS, daemon and image drills if their paths remain unchanged. |
| REQ-0010, 0015, 0018, 0027 | Re-evaluate all five public derivations on a pinned corrected candidate. `nix/product.nix` includes migrations, crates and tests. Expect fresh native and independent builds of `default`, `swiss-address-headless`, `rocky-service` and `checks.x86_64-linux.rocky-loader`, even if a check output has the same bytes. Carry `db2-client-installer` only on exact identity, path and hash match. Recompute the combined runtime closure and compare every entry. Rerun public CI, release loader, changed module/VM and restricted seed checks. |

The old five-output and 102-entry result stands for `c01ff4a`. Documentation alone does not displace it. Unaffected requirements retain their [previous evidence and limitations](../proposals/nixos-refactoring-progress.md#phase-8-requirement-cross-check). Keep the full unmodified client external, modified subset excluded and vendor cryptographic authentication unverified. The outstanding private-comparison decision and conditional 006 drill remain open.

Require reviewed disposition of every Phase 8 entry, implementation and regression evidence for confirmed defects, real two-session disproof or correction of DB-03, successful target migration and recovery drills, updated reproducibility evidence and explicit resolution of the [prior acceptance gates](../proposals/nixos-refactoring-progress.md#phase-8-acceptance-decision). Reopen any material integrity or privilege failure discovered in a later test immediately. Release, documentation, review and future entries retain their separate boundaries. Stop for approval before implementation.

## Candidate dispositions

Update after local triage checkpoint `f825cf3`. The earlier sections retain original priorities, causes, evidence, dependencies and coverage gaps. This table supersedes the proposals for implementation. **Candidate** means implemented with public checks only. **Drill** means test preparation for a specific unresolved question. All native evidence below is required on new builds unless explicitly deferred. See [transaction and fidelity decisions](../adr/0002-db2-delivery.md#directory-integrity-amendment-for-008) and the [acceptance delta](../proposals/nixos-refactoring-progress.md#integrity-candidate-evidence).

| ID | Priority | Disposition and remaining boundary |
| --- | --- | --- |
| DB-01 | P0 | Candidate. Atomic mutation bodies, affected-row checks, common directory lock and explicit caller rollback. Require native error/commit, trigger and disconnect matrix before closure. |
| DB-02 | P1 | Candidate. Selection generation on automatic admissions and opt-in operator comparisons. Test stale A → B → A, no-op, prune and legacy digest-only behavior before closure. |
| DB-03 | P0 | Drill. The 007 race is unverified. Reproduce the actual split, observe the incompatible lock on 008 and race the combined admission in reverse before closure. |
| DB-04 | P0 | Candidate. Require matching lease, STAGING, build/schema, receipt, header and mandatory families under freeze. Test direct writer misuse and native IMPORT before closure. |
| DB-05 | P1 | Partial. Independent archive/field oracle catches equal-length fixture substitution. Real comparison, corruption control and cost decision remain required. No inline equivalence claim. |
| DB-06 | P1 | Candidate. Filter retirement from all 18 projections. Check eligibility during interrupted reclamation as reader and owner. |
| DB-07 | P1 | Candidate. Enforce eight digits and actual dates for admission and staged date fields. Verify leap years, impossible dates and Db2 conversion failures. |
| DB-08 | P1 | Candidate. Highest-ever published effective date includes retired editions. Test conflicting date, intermediate date after rollback and subsequent advance. |
| DB-09 | P1 | Candidate. Check member name bytes, digest, date, code, count and completion evidence on replay. Test each contradiction and preserve original provenance. |
| DB-10 | P1 | Candidate. Require one STAGING transition or byte-identical failure replay. Reject unknown and completed IDs. Race fail against publish and confirm the durable winner. |
| DB-11 | P1 | Candidate with operational exclusion. Match private receipt, digest, admitted claim and committed evidence. No timeout takeover. Verify utility quiescence on all hosts. Shared CHADDRW remains one trust domain. |
| DB-12 | P1 | Candidate. Guard deletion and validate initial empty or latest retained selection, event and maximum generation. Test reset, gap, missing and invalid targets under isolation. |
| DB-13 | P0 | Candidate. Seal all eight digests, verify the projection and owner ledger in transactions, gate direct mutations and each cleanup batch. Administrative preflight rejects newer objects behind a legacy prefix and includes 008 generation in backup comparisons. Require faulted ledger, seal and grant probes. |
| DB-14 | P2 | Phase 10. Ledger evidence cannot detect deliberate owner DDL. Restrict DBA access and inventory critical objects during the 008 rehearsal. No new catalog signing feature. |
| DB-15 | P2 | Existing pinned transaction retained. Verify cross-host search, validation and cascade while changing selection and reclaiming. No stale-read defect established. |
| DB-16 | P1 | Candidate. Recheck dictionary widths, exact numeric syntax, codes and flags at publication. Compare source acceptance with direct SQL, including nullability, signs and padding. |
| DB-17 | P2 | Blanket defect rejected. Preserve sentinel and street-locality rules. Repeat routing fixture in 008 and retain the full edge matrix for release. |
| DB-18 | P2 | Future. Per-rule timestamps and implementation versions require new evidence. Keep measured zero distinct from unknown historical validation. |
| DB-19 | P2 | Future. Generation identifies a selection event, not individual humans or motives. Retain external approval records. No invented history. |
| DB-20 | P2 | Release. Keep bounded SQLSTATE/native diagnostics and test new refusals. Finer error categories need a compatibility decision. No message-based retries. |
| DB-21 | P1 | Drill. Expanded reader/writer denial checks. Inventory group, PUBLIC, role, package, schema and definer powers on fresh, upgraded and restored copies before closure. |
| DB-22 | P1 | Candidate lock order. Capture waits, timeouts, escalation and victim rollback under contention. No claim of deadlock freedom. |
| DB-23 | P2 | Phase 10. Physical scan costs unproven. Collect native timing now and keep all validation until representative plans justify a change. |
| DB-24 | P2 | Debt. Preserve applied procedure bodies. Share the new schema guard and test historical checksums and upgrade behavior. Avoid regenerating applied SQL. |
| DB-25 | P2 | Candidate with DB-06. Explicit columns match original raw projections in the structural check. Verify actual catalog shape and grants after replacement. |
| DB-26 | P1 | Drill. Exact 006 evidence, old binaries, 007 → 008, replay and isolated restore remain mandatory. Software rollback cannot revert a ledger. |
| DB-27 | P1 | Candidate. Check exact prefix, unfinished attempts and lease under the migration locks. Test two migrators, inter-version interruption and old clients under a maintenance drain. |
| DB-28 | P2 | Release. Retain failed data for investigation. Measure growth and document stop thresholds before rollout. Purge requires separate destructive approval. |
| DB-29 | P2 | Candidate regression. Keep bounded resumable deletes. Recheck manifest and lease each batch. Interrupt a multi-batch prune and inspect both identities before closure. |
| DB-30 | P2 | Phase 9 clarification. Keep attempt ID, source digest and selection generation separate. No replacement ID system. |
| DB-31 | P2 | Phase 9 clarification. Keep zone-unknown timestamps, document server clock and avoid inferring UTC. Chronology uses publisher dates. |
| DB-32 | P2 | Candidate plus release check. Keep wide storage, check character width independently and qualify multibyte boundaries and actual string units. |
| DB-33 | P2 | Phase 9 clarification. Renaming a replay must preserve the first acquisition name. Use the original basename for the independent receipt comparison. |
| DB-34 | P2 | Public regression passed. Reject invalid terminators, quotes and comments before DDL, validate ordered embedding and pin 001–007. Actual DDL compilation remains part of DB-26. |

## Desktop campaign

**Authorization requested only after implementation review and a pinned candidate.** First inspect protected evidence read-only on the native desktop. Confirm guest machine IDs, snapshots, disk paths, nonproduction network, server build/digest, installed-client inventory, free database/log/temp space, private evidence location and recovery owner. Request disposable overlays of p8-source and p8-reader, an independently empty restore guest, and local CHADDRT clones for SQL fixtures. Use the existing Community test profile and authorized full client in place. No production, registry pull, new license, vendor transfer, postal data or external service. Keep the reader CHADDRR-only. Use a separate writer overlay with API disabled for cross-host probes. Retain db2inst1 for the instance, CHADDRM for owner DDL and CHADDRW for utilities and fixed statistics delegation. Confirm authorization for each target. Missing rights or storage block that leg.

Specifically authorize temporary triggers and reversible ledger/slot corruption on disposable clones, commit after error, grant denials, contention, kill/disconnect of named test processes, service and guest restart, synthetic retirement and batch reclamation, software rollback, physical backup, protected transfer and restore to empty POSTDR. Use new overlays for destructive cases. Never overwrite a verified source or backup. Run from the pinned checkout with the indicated local identity and reviewed profile. Clear DB2OPTIONS and DB2DBDFT. Retain commands, expected and actual SQLSTATE/native code, role, commit mode, timestamps, hashes, wait edges, pre/post rows and resource peaks privately. Other errors are inconclusive. Isolate failed clones and reconcile on a fresh connection before retrying.

### Target preflight and cutover

* Use the offline bundle at the full SHA in `candidate`. Record `git rev-parse HEAD`, `sha256sum Cargo.lock flake.lock db/migrations/*.sql`, installed candidate binary and libdb2o.so hashes, `db2level`, the independently verified guest machine IDs, snapshots, profiles and fixture digests. Keep the earlier `c01ff4a` binaries available separately. Check the actual database and session identity in every CLP shell with `db2 -x 'VALUES (CURRENT SERVER,SESSION_USER)'` after connecting. Stop on any discrepancy. Never redirect a fixed-target harness to another alias.
* On an explicitly initialized, empty, dedicated POSTDATA overlay use `bash acceptance/admin-units.sh fresh-provision "$source_machine_id"` under its authorized unit operator. This includes rejection of a second creation and a second migration pass. Check empty readiness before import. Use a separately provisioned empty restrictive UTF-8 CHADDRT clone for SQL tests. Follow [database preparation](../product.md#independent-database-preparation) if needed. The Rocky provisioning script is hostname-specific. Never spoof its guard. The CLI test profile needs the local identities, English CLP diagnostics, /opt/ibm/db2/V12.1, /etc/swiss-address/runtime.env, the matching [transaction writer](../../db/README.md#test-on-chaddrt) and restricted statistics gateway. If absent, prepare the authorized profile on a new overlay or stop that leg.
* Record the logs and SQLSTATE from actual DDL and the following owner queries after both fresh migration and upgrade. Match both ordered result sets to the eight SHA-256 values from Git. Require one valid slot, the eight 008 procedures (six guarded mutations, lock helper and compatibility wrapper), valid triggers and views, and no invalid dependent objects. Exercise the routines even if the catalog reports success. Preserve all prior audit facts and NULLs. Treat an error as a failed rehearsal and reconcile the exact prefix on a fresh connection.

```bash
db2 -x 'SELECT version,sha256 FROM chaddr.schema_migration ORDER BY version'
db2 -x 'SELECT version,sha256 FROM chaddr.expected_migration ORDER BY version'
db2 -x 'SELECT generation FROM chaddr.publication_status'
db2 -x "SELECT routinename,specificname,valid FROM syscat.routines WHERE routineschema='CHADDR' ORDER BY 1,2"
db2 -x "SELECT trigname,valid FROM syscat.triggers WHERE trigschema='CHADDR' ORDER BY 1"
db2 -x "SELECT tabname,status FROM syscat.tables WHERE tabschema='CHADDR' ORDER BY 1"
```

### Upgrade and reader admission

1. Inspect desktop evidence for genuine six-row 006, reader privilege state, successful candidate reads and compatible system-profile rollback **before migration**. A damaged 007, released doctor or POSTDATA 007 rollback cannot replace it. Reuse matching evidence. For missing evidence only, seek approval for an unchanged disposable 006, restricted denial then time-limited reader ledger SELECT, positive endpoints, capture and verify using [the operator procedure](../guide/database-administration.md#private-qualification), remove the temporary grant and check denial. Preserve the database across the software change. On the same isolated CHADDRT reader execute `python3 acceptance/reader_generation.py capture "$evidence" --expected-system "$new_system" --port 8786 --postcode "$known_postcode"`. After the separately approved switch on this guest to the inspected compatible previous system run `python3 acceptance/reader_generation.py verify "$evidence" --expected-system "$previous_system" --port 8786 --postcode "$known_postcode"`. Verify identical data, distinct generations and unchanged schema before removing the grant. Repeat the compatible software-only control on 007 with the previous 007 reader. Never point a downgraded writer at 008.
2. On separate copies prove fresh setup, exact 007 reads, refusal of candidate mutations on 007 and replay of 008. Drain all actors and capture pre-upgrade backup, ledger, selection, historical NULLs, audit, row and authorization snapshots. As CHADDRM run `swiss-address migrate CHADDRT` twice. Test interrupted DDL, conflicting migrators, STAGING row, orphan lease, paused GC and legacy writer separately. Inspect any committed prefix before resuming. Compare the eight file digests, expected_migration, grants, trigger validity, status and retained evidence. Run the previous binary against a disposable upgraded copy, record refusals and any unguarded legacy paths. Never roll an old writer into 008 service. Keep old executable and data on disposable copies. As CHADDRM check `"$old_cli" dataset list CHADDRT` and `"$old_cli" migrate CHADDRT` separately against upgraded 008. Record any older paths that can still operate, even when the old reader rejects readiness. As CHADDRW try `"$old_cli" import CHADDRT --archive "$synthetic" --work-parent "$work"` with a previously unseen valid fixture. Require no changed selection, compare the lease and attempts, and isolate any partial admission. The previous migrator must refuse the newer ledger. A legacy manager using the digest-only wrapper can still succeed. Fencing older clients remains mandatory.
3. Verify /live and /ready on a fresh empty 008 and pinned query results on a populated copy. Use the candidate loopback API on CHADDRT with a 20-second statement deadline. As CHADDRM run `python3 acceptance/schema_compatibility.py --disposable-database CHADDRT --schema 8 --port 8786 --concurrent --singleton`. Test missing middle and last records, incorrect hash, future version, deletion and generation damage. The 008 harness also changes just one seal hash and compares both manifests after each repair. Require 503, /live 200, direct mutation refusal, no new audit or lease, warm-pool recovery and exact reconciliation. On sacrificial copies with the relevant guard temporarily removed by the DBA, omit the slot or point at NULL, FAILED, STAGING or retired state. Require refusal and discard those copies. Collect lock evidence through transaction end. Measure `python3 acceptance/manifest_timing.py --disposable-database CHADDRT --samples 100` as CHADDRR and deployed ODBC latency separately.
4. Inspect effective grants including PUBLIC, groups, roles, routine owners and utility packages after creation, upgrade and restore. Run `bash acceptance/admin-privileges.sh CHADDRT` per restricted identity. Repeat equivalent probes with verified restore mappings on POSTDR. Confirm reader and writer denials, guarded INSERT, successful fixed statistics delegation and denial of arbitrary commands.

### Caller failures and contention

1. On isolated 008 CHADDRT, as CHADDRW run `python3 db/test-live.py`, then separately with `--bulk-lease`, `--provenance` and `--transactions "$transaction_writer"` using the matching locked binary. Probe impossible dates, trailing line terminators, blank/mismatched build, renamed acquisition, alternate member and count, each missing mandatory family, incomplete header, wrong schema and foreign lease. Check identical and conflicting failure replay. Compare digest, generation, audits and lease from a fresh connection.
2. As CHADDRW run `python3 db/test-live.py --fault-fixture`. Keep the printed ID. As CHADDRM run `python3 acceptance/directory_faults.py --disposable-database CHADDRT --schema 8 faults --attempt "$id"`. Six temporary trigger locations cover first and last audit, state, lease release, pointer and event. Require the injected 75997 in autocommit, rollback and explicit commit after a failed CALL. Compare reconnected snapshots including absence of partial audit. After checking test objects were removed, retry the intact attempt as CHADDRW and verify one publication, nine counters, one new event and no lease. Also interrupt after claim, registration and on both sides of publish commit, including a lost successful response. Reconcile before retry. Repeat with the Rust ODBC caller using the injected trigger and normal failure handling.
3. **DB-03 remains a hypothesis.** On 007 then 008 choose distinct retained digests. For retirement select a target outside active and previous. Use two actors and one passive blocker. In each terminal set schema to 7 or 8 and define `directory_probe() { python3 acceptance/directory_faults.py --disposable-database CHADDRT --schema "$schema" "$@"; }`. A separate DBA monitor records MON_GET_APPL_LOCKWAIT, objects and handles.
    1. W runs `directory_probe writer` first. This commits BEGIN_IMPORT before a separate autocommit RECORD_IMPORT_BUILD at the c01ff4a importer boundary. Retain the ID.
    2. M runs `directory_probe gate` in another terminal. Once held, the manager runs `directory_probe manager --active "$active" --target "$target"` as M. Repeat the whole trial with `--retire` on both owner commands. Confirm the manager is past its lease check and blocked by P8_PAUSE on P8_BARRIER.
    3. Send `continue` to W while management waits. Record success or conflict with reason, holder and elapsed time. On 008 require exclusion by the control lock. An unrelated timeout or unobserved overlap proves nothing. Send `continue` to the gate, verify manager rollback, then `continue` once to W for explicit failure reconciliation and once to the gate for fixture removal. Timeouts are 90 seconds for management, three for claim and 120 per operator barrier. Verify table, trigger, lease and event state on a fresh connection.
    4. Reverse direction. Hold W's 008 BEGIN_IMPORT, build and registration uncommitted in one +c session. Attempt management from M, then separately commit or roll back W. Require bounded blocking followed by 75026 on commitment or successful management after rollback. Race fail/fail, fail/publish, competing generation-bound management and two publishers. Verify a serial outcome after disconnect or deadlock. Repeat with the real importer and established second-host transaction overlay. Record escalation and waits with raw inserts, reader, maintenance and migrator.

4. On a separate populated 008 clone, as CHADDRW run `python3 db/test-live.py --aba`. Preselect a valid retained alternative and prepare an owner terminal. While the direct caller waits before claiming, CHADDRM checks `swiss-address dataset list CHADDRT` and the printed generation `g`. Run the following with the inspected digests. Then enter `continue` in the writer terminal within 120 seconds.

    ```bash
    swiss-address dataset activate CHADDRT "$other" --expect-active "$active" --expect-generation "$g"
    swiss-address dataset activate CHADDRT "$active" --expect-active "$other" --expect-generation "$((g+1))"
    ```

    Require 75016 for both stale publication calls, unchanged pointer and generation, no audit effects and explicit failure reconciliation. This deliberately split writer checks the database boundary. Separately hold a **normal** candidate admission with its committed lease across native IMPORT and require 75026 for both management actions. No production importer uses the optional generation argument. The mandatory automatic check compares the recorded generation and predecessor. The legacy administrative digest-only CALL cannot detect a round trip.
5. On disposable copies repeat combined admission, publication and recovery with the cross-host writer probe. From a second CHADDRW session race the same slot before and after commit. Use the existing second-host transactional probe against the same inspected database, with its dedicated test authorization. While the database-host importer holds the lease, verify `VALUES (CURRENT SERVER,SESSION_USER)`, then call `CALL chaddr.record_import_build(ID,'fixture',8)` for a **different** synthetic STAGING ID created on that clone. Require 23505 for the occupied slot, or a bounded conflicting wait if uncommitted. Verify the owning attempt remains unchanged from a third connection. Roll back the probe and close only its own synthetic attempt after reconciliation. No off-host IMPORT is implied. Require no second lease, then release only after confirming utility quiescence. As CHADDRM in another session run `swiss-address migrate CHADDRT` while an earlier migration holds the ledger lock and while an unfinished 007 import exists, separately. Require bounded failure or serialization with an exact prefix, never duplicate DDL. Do not grant the remote writer login to the API or assume a local flock excludes a remote session.

### Import, recovery and compatibility

* Use separate future-dated synthetic fixtures, one clone per sequence. Under the reviewed local deployment profile with the existing identity switch and runtime.env run `python3 acceptance/edition_update.py --cli "$cli" --base http://127.0.0.1:8786/api/v1 --work-parent "$work" --statistics-helper "$gateway"`. Verify concurrent readers only see whole editions, A → B → A rejects the stale generation, digest-only calls retain compatibility and intermediate dates remain ineligible after retirement. Add a strictly later positive control. Compare current and retained search, cascade, validation and routing counters. Run `python3 ingest/test_interruption.py --work-parent "$work" --signal term` and repeat with `kill` as CHADDRW. Stop the dedicated worker after receipt sync and during IMPORT. Test a surviving utility, wrong receipt, stale claim and restart on another host. Verify preservation and explicit reconciliation before retry.
* On a quiesced, newly selected synthetic 008 native import, as CHADDRW use the exact original ZIP and basename. Set `original_run` to `private_import_directory` from the successful NEW import. Have CHADDRM independently record `generation`, active digest and attempt with `swiss-address dataset list CHADDRT`. Match the intended digest to the original ZIP and the attempt to the private receipt. Set umask 077 and TMPDIR to protected local storage with space for a complete hex-encoded table. Stage separately with `swiss-address stage "$archive" "$fresh_stage"`. Run `python3 ingest/verify_edition.py CHADDRT "$fresh_stage" --dictionary research/discovery/dictionary.tsv --archive "$archive" --import-run "$original_run" --expect-generation "$generation"`. Require both the matching selection line and independent success line. Reject a foreign receipt, changed original manifest and stale generation. Run without concurrent writers, DDL or restore throughout. The two selection observations cannot detect a database replacement restoring identical tokens. The historical aggregate mode remains available separately. Verify rejection after a same-byte-length field substitution on an isolated disposable storage copy. Repeat with reordered positions, NULL/empty, accents, padding and leading zeros. Compare fresh input, first acquisition and renamed replay separately. Capture source, spool, transfer and comparison costs, CPU, locks, log/temp peaks and concurrent reader latency versus existing publication on matched fixtures. Decide inline versus separately gated reconciliation from native results. No licensed corpus is authorized by this plan.
* For a retained edition with more than 5,000 rows of one type, first verify nonzero counts in reader history. Stop the owner after one committed reclamation batch. Confirm retirement, residual raw rows, metadata, protected previous and active selections independently. As CHADDRR run `python3 acceptance/directory_faults.py --disposable-database CHADDRT --schema 8 retired --attempt "$retired_id"`. Change selection, reject stale expectations, resume with a fresh pair and verify every remaining row count and audit.
* On separate approved POSTDATA and restore guests run `bash acceptance/admin-units.sh DRILL MACHINE_ID` using independently recorded IDs. Run import-replay, authenticated-restart, backup-refusal with a held session, then offline-backup after a verified drain. Compare actual pre/post service states and verify the new image and checksums before protected transfer. Use isolated-restore only on the empty target. Compare all eight hashes, seal, grants, generation and events, digests, counts, lookup, validation, readiness and privilege denials. Capture one verified set at generation G. After a separately authorized reactivation on the disposable source require G+1 there and G on the isolated restore. Reactivate on the restore and demonstrate possible token reuse across branches. Discard every pending plan and receipt-based retry until independently reconciled against the restored branch. No NixOS switch reverses an applied migration. Keep earlier verified sets. On any ambiguity stop the drill, isolate the overlay, preserve evidence and recover to another empty target. Stop guests and retire temporary credentials when authorized. Never rerun unrelated client installation, TLS or image upgrades solely for SQL changes.

### Public reproduction and isolated job

Use the WSL transfer reference and one independent rebuild on the native gaming desktop. The kit contains a full-history Git bundle, exact commit, both lockfile hashes, sorted `identities.tsv` (output, derivation, NAR), per-root manifests and `closure.tsv` (output, NAR), plus the reproduction script. Verify the archive hash supplied separately before unpacking. In the extracted kit verify `sha256sum -c SHA256SUMS`. Use an empty checkout so no protected desktop worktree, fixture or historical evidence is modified.

```bash
set -euo pipefail
kit=$PWD
candidate=$(cat "$kit/candidate")
work=$(mktemp -d "$HOME/phase8-public.XXXXXXXX")
git clone --single-branch --branch refactor/idiomatic-nixos "$kit/swiss-address.bundle" "$work/source"
cd "$work/source"
test "$(git rev-parse HEAD)" = "$candidate"
sha256sum -c "$kit/locks.sha256"
bash "$kit/reproduce.sh" "$work/proof"
```

Use a local sandboxed Nix daemon, Bash, Git, coreutils and jq. The script checks the pin before building and compares all five roots after forced local, offline builds. Only public dependency preparation can use ordinary substitution. Follow the [earlier proof procedure](../proposals/nixos-refactoring-progress.md#final-public-reproduction) for log review. Compare the complete per-root and combined manifests, including all paths. A matching content hash alone cannot excuse a new derivation. Preserve the prior installer result only while the derivation, path and NAR all match. No third builder or repeated WSL build is required for identical inputs.

On the native desktop set `candidate` to the full reviewed commit and `work` to an empty private evidence directory outside Git. Use a clean tracked checkout and locally prepared, permitted public dependencies only.

```bash
set -euo pipefail
test "$(git rev-parse HEAD)" = "$candidate"
test -z "$(git status --porcelain)"
src="git+file://$PWD?rev=$candidate"
nix build --offline --no-update-lock-file --no-link --no-substitute --builders '' \
    --impure --expr "builtins.attrValues (builtins.getFlake \"$src\").checks.x86_64-linux"
nix develop --offline --no-update-lock-file -c just ci
for pass in 1 2; do
    python3 -IB infra/runner/seed.py "$candidate" > "$work/seed$pass.json"
done
cmp "$work/seed1.json" "$work/seed2.json"
nix-store -qR $(jq -r '.[]' "$work/seed1.json") | LC_ALL=C sort -u > "$work/paths"
sha256sum "$work/seed1.json" "$work/paths"
nix build --offline --impure --no-link --option substitute false --file infra/runner/pilot-check.nix smoke
```

Review roots and transitive contents for credentials, restricted payloads, postal data and backups. Permit public wrappers only. Independently inspect the protected desktop `runner/launch` fixture used for the earlier full job. Recreate the local-only Git relay with full-history review and target refs for this head and verified base. Rebuild the guest from the matching `infra/runner/local-vm.nix`, new seed, pinned launcher image digest and local test CA. Replace all old fixture revision and seed references in a disposable copy. Confirm the submitted event and guest checkout resolve exactly to the candidate. Use the reviewed launcher with a fresh run ID, without live Forgejo, registration, host shares, credentials or public egress. If the fixture is unavailable or fixed to an earlier candidate, stop and obtain the reviewed fixture on that host. The prior launcher is outside Git.

Keep restricted TCG, two vCPUs, 6,144 MiB guest, 4 GiB worker, zero worker swap, CPUQuota 200%, GC_FREE_SPACE_DIVISOR=40 and 1,800-second job deadline. Require the isolation probe, untrusted daemon, no default route, empty substituters, no secret mounts, exact history check and full `just ci` payload from `infra/runner/launcher.nix`. Record head, base, seed, guest/image identities, probe, job result **and** process exit zero, elapsed time, peak memory and shutdown. Neither host CI nor the two-boot smoke replaces this measurement.

## Native dispositions

These results supersede the preflight status above for the [native campaign](../proposals/nixos-refactoring-progress.md#native-integrity-requalification). N, S and L refer to the protected branch indexes there. Unless marked W, tests used 77b369e, Db2 Community 12.1.5.0 and the unchanged 008 schema. W changes the reader status check only. Historical trials used the exact older versions identified in D1. Pass means the stated control passed on disposable synthetic inputs. A deferred criterion remains outside that pass.

| Finding | Result and observed criterion | Limit or follow-up |
| --- | --- | --- |
| DB-01 | Pass. S/fullmatrix and N/matrix, 36 injected errors across three caller modes, fresh snapshots, positive retries. Rust caller and S/cut1–4 commit boundaries. | Reconcile missing acknowledgements from durable state. |
| DB-02 | Pass. N/aba, S/edition and N/fork proved monotonic changes, stale 75016 and token reuse after restore. | Digest-only compatibility cannot detect ABA. Discard old plans on branch changes. |
| DB-03 | Pass. N/split7c and retire7 reproduced the historical split race. Both 008 waits were on publication. N/reverse and L/gate proved the other direction. | Keep combined admission and enforced serialization. |
| DB-04 | Pass for database admission. S/direct3, bulk and provenance exercised granted writer calls, absent families, incomplete metadata, wrong builds, input and lease checks. | Metadata cannot authenticate supplied bytes. Require DB-05 independently. |
| DB-05 | Partial. S/fields, mutations, scale and L/counts verified 74 fields, adverse data and cost. | 008 lacked enforcement. [009 evidence](#db-05-publication-contract) remains partial. Representative performance remains unqualified. |
| DB-06 | Pass. S/available, hidden and hide7 proved prior visibility, durable retirement and all 18 projections. N/httpret supplied the HTTP control. | Reinspect before resuming cleanup. |
| DB-07 | Pass. S/paired2 rejected invalid Gregorian and malformed values, accepted leap day. | Retain paired source and database validation. |
| DB-08 | Pass. S/edition and positive9 refused date regression after reactivation and retirement, allowed later input. | Preserve all published metadata. |
| DB-09 | Pass for bound replay. S/provenance, N/receiptpair and L/binding checked changed identities and independent event counts. | Preserve first acquisition metadata. |
| DB-10 | Pass. S/bulk and dual checked identical failure, invalid transitions and competing final states with no lease left. | No automatic retry on uncertain commit. |
| DB-11 | Pass for participating hosts. N/util8, writer/claim221, quiet and recon, S/admit and foreigncheck. | Require all actors quiescent. No clock-based takeover. |
| DB-12 | Pass. N/schema8 and S/schemafix on W rejected singleton and event corruption, then recovered. | Owner repair still requires independent inspection. |
| DB-13 | Pass. N/d4w denied mutations and readers after separate ledger and seal damage, freshraw1/2 and rawfixed proved lock retention. | Exact checks per transaction. No cached compatibility. |
| DB-14 | Deferred. Fresh and upgraded inventories and positive calls passed. | Owner DDL tamper detection remains Phase 10. |
| DB-15 | Failed on pin, passed on W. N/mix, fixedseries, concurrent and httpret cover dependent reads across switches and cleanup. | Require independent W reproduction. |
| DB-16 | Pass for paired native boundaries. S/direct3 and paired2 checked classification, width, date, LF and numeric derivation. | Retain lexical controls at both layers. |
| DB-17 | Pass for sorting fixture, orphan and locality distinction in S/edition. | Wider routing corpus remains separate. |
| DB-18 | Deferred. N/seven-snap and data preserved unknown historical counters. | No reconstructed timestamps or versions. |
| DB-19 | Deferred. N/fork/fork3 lineage comparison shows generation scope. | Operator identity and motivation need external records. |
| DB-20 | Release follow-up. SQLSTATE and native diagnostics observed for all tested refusals. | Error taxonomy requires compatibility review. |
| DB-21 | Pass within profiles. S/deny-*, N/upgraded-*, permissions, drpermissions and drgrants3 covered denials, positive calls, statistics and ACLs. | Reaudit site groups, packages, PUBLIC and definer grants. |
| DB-22 | Pass for exercised conflicts. N/reverse, remoteobs, concurrent, S/paused and L/utility measured ordered waits, conflicts and recovery. | No proof of deadlock freedom under arbitrary load. |
| DB-23 | Deferred. S/scaletime and measured8 quantify synthetic cost. | Representative scan plans required before tuning. |
| DB-24 | Historical debt retained. All eight checksums match. DDL and old binary controls passed. | Preserve immutable history. |
| DB-25 | Pass for structural projections and native grants. S/hidden, hide7 and reader controls. | Recheck catalog after any replacement. |
| DB-26 | Pass for D1, D2 and D10. Exact historical ledger grants, 007 upgrade, old writer refusal and physical POSTDR verified. | Use pre-cutover recovery for data rollback. |
| DB-27 | Pass. S/a2, b2, pre8 and cutmig, N/migrate8 and migrateagain covered races, invalid preconditions, interruption and exact rerun. | Serialize upgrades operationally and drain old writers. |
| DB-28 | Release follow-up. S/errRust retained failed metadata and rows. | Set storage thresholds before rollout. No purge authorized. |
| DB-29 | Pass. S/batch, between2 and resume8 exercised first committed batch, table boundary and migration conflict. | Reconcile before resuming. |
| DB-30 | Deferred clarification. N/receiptpair distinguishes attempt, digest and selection. | Preserve distinct identifiers. |
| DB-31 | Deferred clarification. No conversion of historical zone-unknown timestamps. | Document time semantics. |
| DB-32 | Partial. S/paired2 passed multibyte round trip. | Full string-unit and width boundary matrix remains a release check. |
| DB-33 | Pass for original-name verification and rejection of renamed stage in N/drfields. | Document replay versus original acquisition. |
| DB-34 | Pass. Public parsing and immutable embedding checks, D2 actual clean and upgrade compilation. | Repeat on any future migration. |

### DB-05 publication contract

**Partial, still blocking Phase 8.** The accepted independent comparison method is now mandatory in the [009 implementation](../adr/0002-db2-delivery.md#mandatory-comparison-before-first-publication-in-009). The 008 path checked invariants and published before the external Python comparison. Its 200,009-row synthetic run measured 74 fields, 23 seconds for native IMPORT, 4.639 seconds for reconciliation and 59.5 MB peak private spool. Those measurements do not characterize 009 or a licensed corpus.

Protected desktop evidence is under `db05-009` within the existing Phase 8 evidence directory. On the first disposable draft, a writer passed a BEFORE trigger, waited for the verifier and inserted after commit. `raceproof` found two R03 rows on published attempt 401 with an attested count of one. This draft failed. Its stopped overlay, SQL and checksums are separate from the corrected trial. Only the unreleased disposable 009 changed. The correction rechecks admission after each physical insert.

| Saved observation | Scope |
| --- | --- |
| `upgradefixed`, `upgradeagain`, `fixedledger` | Isolated CHADDRT upgraded from 008, reapplied and compared all nine ledger rows. Corrected SQL SHA-256 `78c7c51296b551e9ff9fc1a13ee2522fbb6f75acfa687f4206a5aa5528e47b44`. |
| `deny-fixedfirst`, `pre-341`, `post-341` | Before verification the admitted attempt 341 stayed STAGING with zero audit rows, active 41 at generation 21. Direct writer publication returned 75030 in both transaction modes, including caller commit. Six unauthorized operations returned 42501. |
| `fixedfirst`, `race-fixedfirst`, `proof-fixedfirst` | Nine synthetic rows. The verifier session 165 waited on 164 and the R03 insert on 166 waited on 165. The queued insert failed with 75003. Independent inspection found one R03 row, PUBLISHED 341, one evidence row with nine counts of one, generation 22 and no lease. The recorded procedure duration includes deliberate waiting. |
| `neg`, `race2`, `blocked` | Altered inputs and interruption observations on an earlier draft do not qualify the corrected build. A separate statistics gate expired before comparison. No success credit for that run. |

The revised SQL has targeted positive and negative evidence. The tested launcher was a guest fixture. No results here certify the final installed helper, other interleavings or an exact released binary. Keep fresh 001–009, supported historical transitions, negative ledger controls, every effective identity, forged or substituted evidence, altered data and field comparisons, utility and verifier interruption, unknown commits, retry and replay, concurrent maintenance, guarded historical rollback, retirement, generation-aware backup and isolated restored fidelity open for the final candidate. Repeat the larger synthetic run with reader and storage measurements. The representative licensed corpus remains a separate requirement.

### Verified edition management after 009

The [native follow-up](../proposals/nixos-refactoring-progress.md#native-follow-up-on-19-december-2026) supersedes the open **normal-path** installation, installed verifier, replay, measurement and physical restore items above for the frozen pin. DB-05 remains partial. Separate failures, recovery and adverse interleavings still need their own evidence.

**Blocking regression in DB-06 and REQ-0017.** On 009, after a successful switch to a historical selection, CHADDRM could not switch back to verified attempt 41. Digest and generation matched. SQLSTATE 75022 left generation 5 unchanged. Migration 008's MANAGE_EDITION_AT filters targets to legacy imports through version 8. Retirement uses the same lookup. There was no failure of the original verification.

Use a forward migration. Never alter the recorded 008 or 009 bytes. The proposed 010 procedure preserves the legacy branch, exclusive publication lock, caller identity, expected selection, lease and previous-edition guards. For versions 9 and 10 it requires a matching completed import, including its publication event, attestation and audit controls. New work must identify schema 010. Readers check the transaction manifest and status. Physical snapshots include verification records for both versions. No backfill, original edition rewrite or change to the external comparison trust boundary.

Keep the historical positive tests. On the final pin independently check effective grants, wrong seals and incomplete manifests, direct admission, altered or conflicting evidence, waiting writes, verifier and utility termination, unknown commits, persistence, safe reconciliation and retirement boundaries. Previously restricted or interrupted operations are blocked in this run. Check all supported historical upgrades. Measure licensed deliveries separately.
