# Project checkpoint

[Work package #13](https://github.com/joel-furrer/swiss-address/issues/13) · Portable storage and stable qualification · [PR #14](https://github.com/joel-furrer/swiss-address/pull/14) from `feat/portable-directory` · implementation `784274e`, baseline `0ad18bf`. GitHub is the active integration service. Stable v0.2.1 and prerelease v0.3.0-rc.1 remain published.

## Plan and gates

1. **Baseline and contract.** Reviewed [requirements](docs/requirements.md), GitHub state and [open criteria](docs/reviews/rc1-results.md#release-and-site-decisions). Db2 migrations 001–010 and the HTTP v1 wire contract remain unchanged.
2. **Storage.** Implemented [native SQLite and PostgreSQL](docs/adr/0005-portable-directory.md). The 85 locked Rust tests, strict Clippy and both lifecycle suites passed. The [qualification report](docs/reviews/portable-results.md) separates private full-volume results from synthetic probes.
3. **Distribution.** [Installation guide](docs/guide/portable.md), Flake packages, NixOS modules and synthetic CI are in PR #14. Verify independent review, hosted checks and tree identity before integration. If already merged, verify the integrated commit and repeat the essential checks on main.
4. **Qualification.** The isolated Db2 and Rocky installations passed a 31-response comparison with SQLite and PostgreSQL. Complete the full-volume comparison, adverse cases, backup and separate recovery. Preserve the [DB-05](https://github.com/joel-furrer/swiss-address/issues/5) requirement for independent DBA evidence, including uncertain commits, historical upgrades and effective grants.
5. **Release on hold.** Require remaining external operator, human accessibility, distribution and reproducibility sign-offs and private qualification on the final release tree. Only then finalize the version, tag, publish and verify anonymous installation, artifacts and matching Pages.
