# Project checkpoint

[Manual redesign #20](https://github.com/joel-furrer/swiss-address/issues/20) · `docs/manual` from main `b682664` · software frozen at `6e970a5`. GitHub is the integration service. Stable v0.2.1 and prerelease v0.3.0-rc.1 remain published.

The [manual review](docs/reviews/manual-ux.md) records the design and checks. Use #20 and the linked PR for the reviewed head and CI. After merge, compare trees and package identities, then verify anonymous Pages navigation and record the deployment there.

## Integration and release gates

1. The [three-engine implementation](docs/adr/0005-portable-directory.md) passed the [earlier rehearsal](docs/reviews/portable-results.md). Db2 migrations 001–010 and HTTP v1 stay unchanged.
2. [PR #15](https://github.com/joel-furrer/swiss-address/pull/15) tightened interrupted import recovery, fixed demo accessibility issues and added storage, migration, COMMIT and coverage checks. At `8c23e33`, [94 Rust tests and instrumented acceptance](docs/reviews/coverage.md) passed. The [browser walkthrough](docs/reviews/accessibility.md) records the limits of automation.
3. Follow [qualification #13](https://github.com/joel-furrer/swiss-address/issues/13) for candidate evidence. Documentation builds do not approve software releases.
4. **Hold stable** pending the [independent checks](docs/reviews/final-acceptance.md), including [DB-05](https://github.com/joel-furrer/swiss-address/issues/5). Distinguish engineering rehearsals from DBA, external operator, human accessibility and distribution decisions. Only after acceptance finalize the version, requalify that revision, tag and verify the artifacts and matching Pages.
