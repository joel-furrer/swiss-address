# Current checkpoint

- **Active work** — [M00.5 Continuous Integration #9](http://localhost:3000/joel/swiss-address/issues/9), branch `m00/9-continuous-integration`, in [M00 Repository Foundation](http://localhost:3000/joel/swiss-address/milestone/1).
- **Verified baseline** — M00.4 was squash-merged at `799401e` with the same tree as reviewed head `3e88a7d`. The published message, integration range and locked checks passed. [Issue #7 closeout](http://localhost:3000/joel/swiss-address/issues/7#issuecomment-53)
- **Known deviation** — Full-history checks continue to report the nonconventional M00.2 merge `439b4fb`.
- **Blocked** — The owner confirmed there is no Actions runner. Hosted pass/fail evidence and the merge gate remain pending. The issue API credential retains its existing scope.
- **Resume** — Review the [proposed NixOS runner](docs/proposals/runner.md). Agree on workflow admission, a guest-reachable TLS endpoint and the resource budget before authorizing an isolated pilot. Record its isolation evidence in #9 before continuing M00.5.
