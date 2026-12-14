# Troubleshooting

Start in Bash on the affected host. Run systemd, Docker and private-storage checks with sudo. Record the command, exit status, service unit and timestamp. Keep original logs private and redact credentials, addresses, internal names and archive paths before sharing an excerpt.

| Symptom | Check | Recovery |
| --- | --- | --- |
| GitHub returns 403 and reports an anonymous API rate limit | Check the response message and the reset time in the `X-RateLimit-Reset` header. A shared NAT address shares the quota. | Use the standalone guide’s hash-verified public archive URL. For a rate-limited request on a later locked input, retain the lockfile and retry after the stated reset time. |
| Nix rejects flakes or cannot resolve an input | `nix --version`, `nix flake metadata --no-update-lock-file path:/etc/nixos`, system time, DNS and HTTPS | Enable flakes, retain both lockfiles and confirm the public input revision. Reference the host's actual hardware configuration. |
| Rebuild reports conflicting values or missing file | Read the first two definition locations in the evaluation error. Compare existing host settings with the selected example. | Reconcile host and example definitions explicitly, retain the console session and run `nixos-rebuild build` before switching. |
| Reader or container skipped at boot | `systemctl show swiss-address docker-postdata -p ConditionResult` | Check runtime prerequisite files with `stat`. Finish the explicit initialization sequence. Protect existing credential pairs. |
| IBM driver cannot load (IM004 or IM003) | Inspect `libdb2o.so`, its matching instance profile and `ldd` output with the service library path | Use the full matching client and enable IBM registry preparation. Keep its cache and diagnostic paths writable to the service. |
| DSN missing (IM002) or wrong server | Compare DSN, database, `ODBCSYSINI`, `ODBCINI` and IBM DSN aliases in the service environment | Match case, server alias, protocol and port. Run the configured reader's doctor. |
| Database authentication fails | Verify the expected reader identity and systemd credential path without printing the password | Correct the credential via the secret manager, restart the service and recheck readiness. |
| Migration fails or ledger checksum differs | Check the exact connected database and identity; inspect the six ledger rows | Use the owner role. Preserve immutable SQL and investigate a mismatch before resuming. |
| Container remains unhealthy | `docker inspect --format '{{.State.Health.Status}}' postdata`, private Docker logs, available RAM/disk | Verify the image digest, hostname, mounted directories and explicit license acceptance. Allow startup to finish before provisioning. |
| Live succeeds but ready fails | Check `systemctl status docker-postdata postdata-client-registry`, driver login and six migrations | Restore database connectivity. Readiness can succeed before the first edition is published. |
| Import rejects ZIP, date, references or lease | Inspect the original ZIP, header date, nine counts, receipt and private work path | Reacquire damaged input through the publisher. Reconcile interrupted attempts as the writer. Keep future editions private. |
| Disk full or memory exhausted | `df -h`, `df -i`, `docker stats --no-stream`, journal OOM and Db2 log messages | Stop new imports, preserve receipts and the active edition, provide capacity, then run documented recovery. Avoid deleting Db2 files manually. |
| Remote client cannot connect | Compare `ss -lnt`, destination, private interface, source ACL and NAT configuration | Test loopback first. Correct only the chosen access mode. Verify Db2 stays on loopback. |
| HTTPS or certificate verification fails | Check DNS, certificate SAN, dates, full chain and key file permissions | Install the correct chain and trusted CA, reload Nginx and retest by hostname. For the CLI with a private CA use verified SSH forwarding. |
