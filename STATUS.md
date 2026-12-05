# Current checkpoint

`session/overnight-source-intake` combines the focused review branches. Main is `799401e`. Forgejo returned HTTP 403 on PR merge with the existing issue credential. The project SSH identity published branches and PRs using AGit. Milestones remain open pending integration or outstanding acceptance evidence.

| Work | Review and evidence |
| --- | --- |
| M00.5–M00.6 | [Runner PR #10](http://localhost:3000/joel/swiss-address/pulls/10), [foundation #11](http://localhost:3000/joel/swiss-address/issues/11). Guest configuration, image, service unit and workflow passed local checks. [Hosted run 1](http://localhost:3000/joel/swiss-address/actions/runs/1) is waiting at `65e6c84`. Main has no required context. Fresh-clone local CI passed on main. |
| M01–M02 | [Requirements #17](http://localhost:3000/joel/swiss-address/pulls/17) and [discovery #22](http://localhost:3000/joel/swiss-address/pulls/22). Seven requirements, source provenance, 74 observed fields, nine record kinds, fixtures, key checks and edition exceptions. |
| M03–M04 | [Feasibility #19](http://localhost:3000/joel/swiss-address/pulls/19) and [architecture #18](http://localhost:3000/joel/swiss-address/pulls/18). Real unixODBC and isolated Rocky 9.9 evidence. Defined edition publication and anomaly policies. The school VM rejected SSH authentication. IBM SQL, transaction and recovery checks await an isolated database. |
| M05 | [Framing #23](http://localhost:3000/joel/swiss-address/pulls/23), [field checks #24](http://localhost:3000/joel/swiss-address/pulls/24), [typed reader #26](http://localhost:3000/joel/swiss-address/pulls/26), [ZIP intake #27](http://localhost:3000/joel/swiss-address/pulls/27). Inspector and discovery agreed on both SHA-256 digests and all 4,094,306 records. Active packaging task [#28](http://localhost:3000/joel/swiss-address/issues/28). |

Last combined verification at `adf7884` passed locked local CI, strict introduced-history audit, original archive inspection and coverage. The full-history gate records the existing exception at `439b4fb`. Later focused checks covered postcode/supplement validation and the read-only Db2 trial's unconfigured paths.

Resume by verifying the live review heads and main. If a PR has merged, compare the reviewed tree with the published change and audit the introduced history. Follow the [runner runbook](infra/runner/README.md) for hosted failure, correction and merge-gate evidence. Run the [bound-parameter trial](docs/feasibility/db2.md) on a least-privilege project test DSN before implementing Db2 migrations or publication.
