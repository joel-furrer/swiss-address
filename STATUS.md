# SwissAddress release checkpoint

The application is deployed and M01–M06 are closed. [Delivery PR #34](http://localhost:3000/joel/swiss-address/pulls/34) merged as `605daa255aae51ce14d1ed5771a42f46965b7db3`. Its tree matches reviewed `b00701d3de0cb3eba23c9b8a73ff20707d562bd5`. Both parents, the published commit message, full-history checks and a clean checkout were verified. [Hosted main run 15](http://localhost:3000/joel/swiss-address/actions/runs/15) passed at the published SHA. [PR #30](http://localhost:3000/joel/swiss-address/pulls/30) is incorporated at `b697415` with the tree of reviewed `046b275`.

## Running release

Rocky 9.8 serves CHADDR through the read-only systemd identity `chaddrr` and IBM Db2 12.1.5.0. CHADDR attempt 1 and CHADDRT attempt 362 each contain the 4,094,306-record edition effective 2026-10-17. The release manifest SHA-256 is `7dbcbb8b7b1be8b061463dd2e4cb37d633170ca1d5e4c2ed69b64b696e88877c`. The nine record counts, all field aggregates, eight anomaly counts and seven relationship checks matched independent verification. Identical imports reused the published edition. An interrupted import and a rejected orphan left the previous edition readable. The browser and API passed against the deployed edition after restart. [Open the directory](README.md#use-the-deployed-directory) · [Acceptance and reproduction](docs/acceptance.md)

## Remaining milestone

M00.5 [#9](http://localhost:3000/joel/swiss-address/issues/9) and M00.6 [#11](http://localhost:3000/joel/swiss-address/issues/11) remain open for enforcement of the PR quality check. The delivery passed [run 13](http://localhost:3000/joel/swiss-address/actions/runs/13). The disposable [PR #35](http://localhost:3000/joel/swiss-address/pulls/35) failed its deliberate assertion in [run 10](http://localhost:3000/joel/swiss-address/actions/runs/10) and passed after correction in [run 14](http://localhost:3000/joel/swiss-address/actions/runs/14).

Forgejo returned HTTP 403 for branch-protection changes with the supplied credential. A signed-in repository owner must configure the exact `main` rule in [Settings → Branches](http://localhost:3000/joel/swiss-address/settings/branches), require `SwissAddress / verify (pull_request)`, disable direct pushes and apply the rule to administrators. Repeat the documented red/green merge-eligibility check on #35, retain its evidence and close the drill unmerged. The dedicated NixOS runner polls automatically. Its isolated disk and TLS configuration persist under the ignored project runtime directory. After workstation reboot, an ordinary desktop session can start the user services and restore the runner registration. [Operator procedure](docs/operator-setup.md)

Resume on `main` in the existing writable checkout at `.direnv/overnight-review`. The outer checkout's Git metadata is mounted read-only by the managed session. Its ignored data directory retains the unchanged source ZIP and PDF. The school grading rubric was not supplied.
