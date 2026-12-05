# Current checkpoint

- **Active work** — [M00 Repository Foundation](http://localhost:3000/joel/swiss-address/milestone/1) remains open. Review the M00.2 reconciliation on `chore/m00-2-integration-reconciliation`.
- **Integrated** — [PR #3](http://localhost:3000/joel/swiss-address/pulls/3) integrated M00.2 at `439b4fb612973ead2fa6964401ee1f3f4668b2e3`. Its tree matches the tested `4e8012d`. Issue #1 is complete and duplicate PR #2 is closed. [Verification evidence](http://localhost:3000/joel/swiss-address/issues/1#issuecomment-14)
- **Bootstrap deviation** — Forgejo generated a nonconventional subject for `439b4fb`. A full Convco audit with `--merges` found this single failure. Preserve the commit and keep the deviation visible in history reports.
- **Next** — Obtain user review and approval for this reconciliation and the transition to M00.3. Proposed enforcement covers task commits, PR titles, the exact squash message before integration, and every commit introduced on main. Hosted gates and repository settings require their own approved work.
