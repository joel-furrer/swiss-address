# Project checkpoint

[Work package #13](https://github.com/joel-furrer/swiss-address/issues/13) · Portable storage and stable qualification · [PR #14](https://github.com/joel-furrer/swiss-address/pull/14) from `feat/portable-directory` · implementation `6fa41cd`, baseline `0ad18bf`. GitHub is the active integration service. Stable v0.2.1 and prerelease v0.3.0-rc.1 remain published.

## Plan and gates

1. **Baseline and contract.** Completed. Reviewed [requirements](docs/requirements.md), GitHub state and [open release criteria](docs/reviews/rc1-results.md#release-and-site-decisions). Db2 migrations 001–010 and the v1 wire contract remain unchanged.
2. **Storage.** Implemented [native SQLite and PostgreSQL](docs/adr/0005-portable-directory.md). Locked Rust tests, contract, interruption, migration and restore checks passed. See [qualification and scope](docs/reviews/portable-results.md).
3. **Distribution.** [Installation guide](docs/guide/portable.md), Flake packages, NixOS modules, synthetic CI and manual are in PR #14. Verify independent review, hosted checks and tree identity before integration. If already merged, use the recorded integrated commit and repeat checks on main.
4. **Qualification.** Private full-volume tests passed on both new engines. Next obtain a dedicated authorized Db2 target, qualified Rocky host and independent DBA for [DB-05](https://github.com/joel-furrer/swiss-address/issues/5). Rehearse refusal, interruption, unknown commit, lease and restore. Compare all three engines on the same original archive. IBM client media alone cannot provide a server. Do not touch school databases.
5. **Release on hold.** Require all remaining installation, human accessibility, distribution and reproducibility sign-offs, private qualification on the release tree and reviewed integration. Only then select the version, tag, publish and verify anonymous installation, artifacts and matching Pages.
