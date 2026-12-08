# SwissAddress release checkpoint

## Native Rust candidate

[PR #49](http://localhost:3000/joel/swiss-address/pulls/49) implements REQ-0018 for [M09 issue #48](http://localhost:3000/joel/swiss-address/issues/48). The eight production crates share one Cargo workspace and lockfile. The Rocky artifact contains one application executable. The independent Db2 field verifier and test harnesses remain available to operators. [Runtime architecture](docs/adr/0003-native-workspace.md) · [Native verification](docs/acceptance.md#m09-native-rust-qualification)

The reviewed Rust executable has SHA-256 `434f3056f4226c9e9559c0f749e16247dca1515ef9385c34446d0f3de2609817`. The final installer and cancellation checks are in `d42dfb4`. The Rocky release manifest is `749eb687b1b9a7bff28225d1b1dfdda1bdb9bcc11f796fec8185bbb413f1b7fb`. Rollout requires a successful protected merge. Forgejo returned HTTP 405, `won't sign: nokey`, on the earlier green candidate. The repository owner is resolving the signed-commit requirement. The previous deployed manifest is `1c42c8df7061d6d80f37342e9bf9e0997d74c454b1455a79a84542e74e9c0044`. [Operations and rollback](docs/operations.md)

CHADDR serves the October edition with 4,094,306 records. CHADDRT retains both publisher archives. Their authoritative header dates are October 17 and December 19, 2026. October was restored on CHADDRT after the update drills. [Publisher edition evidence](docs/acceptance.md#m08-product-and-dataset-lifecycle)

## Foundation and release gates

M00 and [issues #9](http://localhost:3000/joel/swiss-address/issues/9) and [#11](http://localhost:3000/joel/swiss-address/issues/11) are closed. The signed-in repository owner observed the failed required check blocking immediate merge on [run 43](http://localhost:3000/joel/swiss-address/actions/runs/43). [Run 45](http://localhost:3000/joel/swiss-address/actions/runs/45) passed on the same base, Forgejo reported automatic merge eligibility, and the authenticated account had merge permission. [PR #35](http://localhost:3000/joel/swiss-address/pulls/35) was closed unmerged. Forgejo checks server signing separately when processing a merge.

The [CI diagnostics change](http://localhost:3000/joel/swiss-address/pulls/52) uses the seeded store in the isolated guest and renders bounded job output. [Live Db2 on NixOS #46](http://localhost:3000/joel/swiss-address/issues/46) needs an entitled full IBM client and an authorized DSN. [Fresh schema installation #50](http://localhost:3000/joel/swiss-address/issues/50) needs an empty isolated Db2 project schema. Public release remains pending. The project code uses MIT. Operators supply the Swiss Post archives and IBM software separately. [Release procedure](CONTRIBUTING.md#release-procedure)
