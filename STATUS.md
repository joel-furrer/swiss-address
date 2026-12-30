# Project checkpoint

[Work package #13](https://github.com/joel-furrer/swiss-address/issues/13) · Portable storage and stable qualification · branch `feat/portable-directory` from GitHub main `0ad18bfe4fb993aa5c98b314ca5931361fbfdc90`. [PR #6](https://github.com/joel-furrer/swiss-address/pull/6) merged. Stable v0.2.1 and prerelease v0.3.0-rc.1 remain published.

## Engineering plan and release gates

1. **Baseline and contract.** Compare main, release history and [issue #5](https://github.com/joel-furrer/swiss-address/issues/5). Baseline locked workspace tests passed (73). Preserve Db2 001–010 and the v1 API. [Requirements](docs/requirements.md)
2. **Storage.** After contract review implement typed selection, versioned migrations, streaming ingestion, independent comparison, publication, retained editions and all v1 reads. Require real PostgreSQL and SQLite contract, adverse and restore tests.
3. **Distribution.** Against those interfaces build the locked packages, deployment examples, private reader and explicit importer, public synthetic CI and searchable operator manual. Verify clean systems including restarts and recovery.
4. **Qualification.** Compare full authorized deliveries on all three engines, collect reproducible resource and performance evidence, test interruption, restore and upgrade, and obtain independent DBA, operator, accessibility and distribution acceptance. Carry forward [all open gates](docs/reviews/rc1-results.md#release-and-site-decisions).
5. **Release.** Independently review the actual candidate and hosted checks. Require protected integration, matching tree and reproducible outputs before tagging. Verify anonymous installation, artifacts, GitHub and versioned Pages after publication.

Next implement and test step 2. The local Forgejo endpoint is unavailable and this checkout has only GitHub configured. The authorized source ZIP, Rocky alias and isolated Db2 target are unavailable here. IBM client media matches the recorded checksum. Keep stable publication on hold.
