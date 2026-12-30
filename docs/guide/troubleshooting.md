# Troubleshooting

Start on the reader host in Bash. Keep logs private. Before sharing a failure, record the timestamp, unit, command and status. Remove credentials, query strings, addresses, internal names and private paths.

## Is the service reachable?

For the default listener, check the process first, then the database.

```bash
for check in live ready; do
    curl -sS --max-time 35 -w '\nHTTP %{http_code}\n' "http://127.0.0.1:8786/api/v1/$check"
done
```

| Result | Next step |
| --- | --- |
| Connection refused or timeout | Check `ss -lnt`, the bind address and [service startup](#service-will-not-start). If loopback works, check [remote access](#remote-access-fails). |
| Live responds, ready returns 503 | [Check database access](#http-503-or-a-database-timeout). |
| Ready returns 500 | For Db2 check the [database and reader identity](#db2-driver-or-connection-errors). |
| Ready returns 200 with `published: false` | The schema can be ready before the [first delivery](datasets.md). If an edition was expected, confirm the target database and reconcile the import. |
| Ready and published | Compare [the edition and a known query](../cli.md#query-an-api) with the expected result. |

## Service will not start

On a systemd reader, inspect the current boot with sudo.

```bash
systemctl status swiss-address --no-pager
systemctl show swiss-address -p ConditionResult -p Result
sudo journalctl -b -u swiss-address -n 50 --no-pager
```

- **Unit skipped.** Check prerequisite paths with `sudo stat`. Finish explicit initialization. Preserve any existing credential pair.
- **`243/CREDENTIALS` or authentication failed.** Check the expected login, runtime file path, mode and owner without printing the secret. Restore delivery through the secret manager, including at boot.
- **`start-limit-hit`.** Fix the underlying failure first. Run `sudo systemctl reset-failed swiss-address` and `sudo systemctl start swiss-address`. Repeat both probes and a known lookup.

For a standalone reader, run `swiss-address config check --config reader.toml` then `swiss-address doctor --config reader.toml` as the reader in its configuration directory. Use its actual protected profile and environment. The development CLI bounds the doctor worker by `request_seconds`.

## HTTP 503 or a database timeout

| Backend | Likely cause and action |
| --- | --- |
| SQLite | Confirm the absolute path and service access to the file and WAL directory. Check for another writer. [Recover without deleting journal files](portable-operations.md#recover-an-interrupted-import). |
| PostgreSQL | Check the socket and peer identity locally. For TCP check `hostssl` rules, password, CA and hostname. Confirm [locale and grants](postgres-remote.md#prepare-the-database) after migration. |
| Db2 | Check the [driver, DSN and TLS session](#db2-driver-or-connection-errors), complete migration ledger and status projection. Contact the DBA for a remote instance. |

**During Db2 publication**, a shared read can wait for the publication row and time out. Two searches failed in a measured cutover. Keep the same edition pin for bounded read retries. Never treat a timeout as an absent address. Schedule large imports off peak and [check query, HTTP and proxy deadlines together](../api.md#search-during-publication). Confirm readiness and a pinned query after recovery.

## Db2 driver or connection errors

| Symptom | Check and correct |
| --- | --- |
| IM003 or IM004 | Inspect `libdb2o.so` with `ldd` under the service library path. Match the full client to the instance profile. Enable registry preparation and writable diagnostic and cache paths. |
| IM002 or wrong server | Check case, alias, database, protocol, port, absolute `ODBCSYSINI` and `ODBCINI` paths and IBM catalog precedence. |
| HTTP 500 and `Unexpected directory result.` | Compare `database` with CURRENT SERVER and `reader` with the authenticated user. Correct the DSN or expected identity and rebuild. |
| TLS fails after container recreation | Check server settings and listener before admitting traffic. [Restore TLS and prove the protocol](db2-server.md#check-remote-tls-after-recreation). Never retry over plaintext. |
| Container skipped or unhealthy | On a local Community host check `systemctl show docker-postdata -p ConditionResult`, `sudo docker inspect --format '{{.State.Health.Status}}' postdata` and private logs. Check license acceptance, digest, hostname, mounts and resources. Wait for health before provisioning. Check `postdata-client-registry` only with the image-derived client. |

Run the configured reader's doctor again and [verify the actual session on the intended server](db2-client.md#verify-tls-on-the-server). Readiness alone cannot prove the transport.

## Recovery by symptom

**Stop before retrying a write.** Preserve the original ZIP, receipts, private work directory, stage manifest, verification log and active digest. Stop competing writers. An exit status or comparison timing cannot prove COMMIT.

- **Rejected ZIP, date or reference.** Compare the original digest, header date and all nine counts. Reacquire damaged input from the publisher. Keep future editions private.
- **Import interrupted or outcome unknown.** On a fresh connection read the current selection, generation and attempt. Follow [SQLite or PostgreSQL recovery](portable-operations.md#recover-an-interrupted-import). For Db2 check the seal, lease, fixed launcher, CHADDRV, driver and verification record. [Reconcile on a fresh session](database-administration.md#import-and-publish). Never publish directly or reuse another attempt's verification.
- **`run is locked or locking is unavailable`.** Keep the lock and receipt. Check processes on every host, including surviving Db2 utilities and verifiers. Confirm quiescence and filesystem locking before recovery.
- **Migration failed or checksum differs.** Verify the target, owner role and every expected ledger pair. Preserve immutable SQL. Investigate the mismatch before proceeding.
- **SQLSTATE 75022 on schema 009.** Guarded reactivation can reject an earlier verified edition. Preserve the current selection and verification record. Back up and follow the [010 cutover](database-administration.md#check-the-010-cutover). Replaying an existing digest leaves the selection unchanged.
- **SQL1326N / SQLSTATE 58038 after restore.** A TCP query can work while the local migrator lacks traversal to the restored catalogue. Use the [restore parent permissions](../../examples/greenfield/README.md#rehearse-a-software-upgrade-on-a-separate-guest). Preserve permissions Db2 creates below it.
- **Out of disk or memory.** Check `df -h`, `df -i`, the OOM journal and, where applicable, `sudo docker stats --no-stream` and Db2 logs. Stop new imports and provide capacity. Never delete database files manually.

After recovery, verify the ledger, active digest, generation and a known query before releasing writers.

## Nix build or boot fails

| Symptom | Resolution and verification |
| --- | --- |
| GitHub 403 with an anonymous API rate limit | Check `X-RateLimit-Reset`. Shared NAT addresses share quota. Use the [standalone guide's verified archive](../../examples/greenfield/README.md) where applicable. Retain locked inputs and retry after the reset. |
| Flake input fails | Check `nix --version`, flake support, time, DNS, HTTPS and `nix flake metadata --no-update-lock-file path:/etc/nixos`. Retain both lockfiles and verify the public revision. |
| Conflicting definitions or missing file | Compare the first two definition locations, tracked modules and actual hardware configuration. Keep console access and run `nixos-rebuild build` before switching. |
| No SSH after reboot | Check the guest console. A stall in initrd before mounting root precedes application startup. Preserve console evidence and check hypervisor and guest health. After recovery check the instance, digest and API. [Observed stall](../qualification.md) |

## Remote access fails

1. Confirm local access. Compare `ss -lnt` with the destination address, private adapter, source ACL and NAT rules. Keep the standalone Db2 port on loopback.
2. For `Cannot assign requested address` or lost SSH after an IP change, use the guest console and `ip -br address`. A DHCP lease can disappear before the static address takes effect. [Establish the address and verify a second SSH login](../../examples/greenfield/web-access.md#establish-the-private-address-first) before changing the listener.
3. For HTTPS errors, verify DNS, certificate SAN, validity dates, full chain, CA and key permissions. Correct the chain, reload Nginx and retest by hostname. For a private CA use [verified SSH forwarding](../../examples/greenfield/web-access.md#loopback-with-ssh-forwarding) with the CLI.
