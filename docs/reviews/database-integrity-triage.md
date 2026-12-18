# Database integrity findings and Phase 8 decision

Reviewed 2026-12-18 on the independent WSL builder. **Keep Phase 8 open.** This is a decision proposal. No SQL, grant, product change, private run or Phase 9 work is authorized by this record.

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
