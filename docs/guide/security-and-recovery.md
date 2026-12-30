# Isolate Db2 services and recover from failures

<span id="service-isolation-and-failure-recovery"></span>

For an active incident start with [cancellation and reconciliation](#cancellation-and-reconciliation). For an installation review, check [API restrictions](#api-host), [administrative authority](#administrative-trust-boundaries) and [private test authorization](#authorization-for-the-private-rehearsal).

## Credential and privilege boundaries

```mermaid
flowchart TD
    accTitle: Writer to independent verifier
    accDescr: CHADDRW stages rows. Its fixed launcher passes verification inputs to CHADDRV. Only the verifier can request first publication.
    Writer[CHADDRW] -->|IMPORT| Rows[(Rows)]
    Writer -->|launcher| Verify[CHADDRV]
    Verify -->|compare fields| Publish[Publish]
```

| Identity | Separate authority |
| --- | --- |
| CHADDRR | Select published views, manifest and directory status. |
| CHADDRW | Stage data and request independent verification. |
| CHADDRV | Compare source fields and request verified first publication. |
| CHADDRM | Apply migrations and perform guarded edition activation. |
| Db2 instance owner | Administer authorizations and physical backups. |

Readers have no writer credential. The writer passes bytes to the verifier through a fixed launcher. Statistics run under the table owner. Keep these accounts, sudo rules and configuration files under separate administrative control. A successful query establishes access for that operation; the DBA must also inspect effective group and PUBLIC grants. [Grants](../../db/authorize.sh) · [Verifier installation](../../db/README.md#verifier-installation)

## API host

The reader runs as the stable swiss-address system account. It needs the immutable Rust and IBM libraries, service-private DSN, a readable trust anchor for TLS, systemd's credential snapshot and bounded writable space. Remote readers require no Docker socket, CLP, writer identity or instance credentials. In managed mode the unit disables unixODBC tracing. Review externally supplied INI files for trace settings. Keep private IBM diagnostic files and journals on the host under the site's retention and access policy. Use SQLSTATE, invocation ID, target alias and time for support. Avoid exporting connection strings, packet traces, core images, address queries or raw driver diagnostics.

| Reader control and setting | Purpose and verification |
| --- | --- |
| `DynamicUser`. Stable account retained. | Existing IBM profiles and operator-managed paths have assigned owners. Test real profile access before changing identities. |
| `NoNewPrivileges`, `CapabilityBoundingSet`, `AmbientCapabilities`. NoNewPrivileges and empty capability bounding set retained. No ambient capabilities requested. | Reader needs ordinary sockets and files. The public VM inspects the live process's privilege flag and effective capabilities. |
| `ProtectSystem`, `ProtectHome`, `PrivateTmp`, `UMask`. strict, hidden homes, private tmp and 0077 retained. | Store and host configuration stay read-only. Avoid sharing the reader's temporary files. Validate driver discovery with the effective mount namespace. |
| `RuntimeDirectory`, `StateDirectory`, `ReadWritePaths`. Same dedicated directories, explicitly 0700. Greenfield retains its two declared IBM write exceptions. | Reader owns its working state. Other service identities must not traverse it. VM checks both modes and a writer's access. Greenfield makes cfgcache and db2dump private to the reader. Measure actual writes during login, TLS, failure and reconnect. |
| `PrivateDevices`, `ProtectClock`, `ProtectKernelLogs`. Enabled. | Reader needs standard pseudo-devices. Hide physical devices and restrict clock changes and kernel-log access. Public VM exercises an unconfigured reader. Verify entropy, TLS, PAM and IBM plugins using the actual media. |
| `ProtectKernelTunables`, `ProtectKernelModules`, `ProtectControlGroups`. Enabled and retained. | No reader operation administers kernel parameters, modules or cgroups. Exercise the signed runtime and authentication stack under these settings. |
| `RestrictRealtime`, `RestrictSUIDSGID`, `LockPersonality`. Enabled. | Reader requires no real-time scheduler changes, new set-ID files or alternate execution personality. Confirm with private clean-environment queries. |
| `RestrictAddressFamilies`. AF_UNIX, AF_INET and AF_INET6 retained. | Local resolver, unixODBC and TCP/TLS connectivity. Verify DNS and both permitted network families at the site. |
| `InaccessiblePaths`. Hide engine sockets and instance bootstrap/state directories when present. | Prevent accidental access on a combined host. Unix permissions and separate identities still apply. |
| `LimitCORE`. Zero for the service and the generic Linux unit. | Limits ordinary core files. Check the host's piped core handler separately. IBM can write its own diagnostic dumps. Keep those directories private. |
| `ProtectHostname`, `SystemCallArchitectures`, `SystemCallFilter`, `MemoryDenyWriteExecute`. Deferred. | UTS namespaces, architecture transitions, syscall whitelisting and executable mappings need tests with IBM's actual authentication and crypto plugins. No profile for these controls has passed IBM qualification. |

The generic Linux unit retains its existing deployment identity, local instance access and shutdown contract. It sets LimitCORE=0 and RestrictRealtime=yes. A 130-second stop deadline accommodates the maximum 120-second request plus bounded teardown. Its operator controls service-local IBM configuration and profile permissions. The candidate NixOS profiles use native systemd facilities. An effective service inspection and an authenticated run on each supported platform remain necessary. [systemd execution controls](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html)

**Standalone profile evidence.** On the isolated 12.1.5 pair the [external client profile](db2-client.md#full-unmodified-installation) ran both listener and workers as swiss-address with zero effective capabilities, NoNewPrivileges, zero core limits and mixed shutdown. With strict protection, only the existing conlic.bin file required a profile write exception. IBM diagnostic files can be created with permissive modes. Keep them behind the service's private 0700 mount. The runtime directory disappears at stop. The service could read its credential snapshot and could neither read the original secret nor connect to engine sockets. The remote guest had no local engine. See the [measured limits, failure tests and evidence boundaries](../proposals/nixos-refactoring-progress.md#standalone-client-on-both-nixos-guests).

## Administrative trust boundaries

| Operation | Identity, files and cancellation boundary |
| --- | --- |
| Provisioning | Native root needs the reference host's established OS account and storage guards. The Docker host client invokes the instance owner only on the admitted container. A pending receipt blocks replay. Reconcile catalog, filesystem and grants before continuing. |
| Migration and statistics | The schema owner uses local authentication. The writer can invoke the existing fixed-target statistics helper through sudo. Native writer services therefore retain set-ID execution and the host's IBM IPC namespace. Native owner jobs use NoNewPrivileges. An interrupted standalone statistics run stops issuing RUNSTATS and attempts a bounded CLP terminate. Check which of the fixed tables were already refreshed before choosing another run. Migration verifies ordered hashes and commits each migration with its ledger entry. On loss of a connection, inspect the ledger using a fresh owner session before retry. |
| Field comparison | The protected CHADDRV launcher accepts bounded input on stdin. Only the verifier may attest the source match on behalf of a writer. Its local child has a one-hour deadline and a ten-second termination grace. Before recovery confirm quiescence independently of the writer lock. A lost reply can follow a successful commit. |
| Import and publication | The writer receives its own work directory and approved archive. It has no API credential. File staging observes interruption before the manifest and periodically during CSV processing. Local CLP utility commands run in their own process group with deadlines. On cancellation or expiry it signals the local CLP group and reaps its child. The separately authenticated statistics helper gets TERM and up to 35 seconds to stop its own CLP group and terminate its session. The caller escalates against its owned group while its unreaped leader still pins the process-group ID. After escalation it waits up to five seconds for the immediate child to exit. A permission error or unconfirmed exit during a bulk command leaves the attempt and receipt for operator reconciliation. The session avoids starting another utility on that handle. A process running as another identity can require the owner's cooperation to stop. A detached server-side utility can outlive local cancellation. Inspect the database lease, attempts, receipts, statistics and active edition. Reconcile the transaction before replay. |
| Backup | Local instance owner, protected backup mount and unique set per attempt. The host records a synced reader-resume receipt before an authorized reader stop. ExecStopPost can resume the same invocation's reader. Boot recovery checks the recorded boot ID. Failures leave the previous verified set alone. |
| Restore | Operator-selected set, matching manifest and image, named timestamp and empty isolated target. An interrupted target stays quarantined. Inspect it and use another explicitly approved empty target for a new rehearsal. |
| Docker client and engine | Managed jobs target the local Unix socket. Host wrappers restrict writes, use private tmp/devices and select AF_UNIX. The privileged Community image and engine administrators control the guest, including the container bootstrap environment. Use a dedicated non-production guest. Preserve the digest, mount/identity receipts and read-only administrative package closure. The server's native profile retains its image-specific privileges. |
| IBM registration | The legacy Greenfield registration oneshot uses a private systemd runtime directory. Its temporary registration state expires when the unit stops. Persistent registration output and reader-owned cache/dump paths have separate lifetimes. The candidate private reader package contains immutable service-independent files. |

Administrative systemd units have bounded start/stop deadlines, 0077 umask, zero core limits and explicit dependencies. Native provisioning needs account and storage writes. Native jobs use site CLP/ODBC profiles. Container host clients receive narrowly scoped host write access and the Docker socket. Docker's execution privilege extends beyond the host client sandbox. Rotation of a root-owned bootstrap source and systemd's copy takes effect on a new unit invocation. Once health checks succeed the staging environment file is removed. The reader bind source lives through that invocation. Docker retains bootstrap environment values in container metadata. Keep dumps, inspection output and private backups inside the administrative trust boundary. [Server setup](db2-server.md) · [Reader credential rotation](db2-client.md)

## Cancellation and reconciliation

For a failed unit, start with `systemctl show swiss-address-import.service -p Result -p InvocationID -p ExecMainStatus` and the private journal for that invocation. On the admitted local server, `docker --host unix:///run/docker.sock inspect --format '{{.Id}} {{.State.Status}} {{.State.Health.Status}}' postdata` reports engine state without dumping the bootstrap environment. Check the target identity and durable receipts before repeating a mutating command.

### Import stopped or publication acknowledgement lost

Preserve work and receipts. Compare current publication, source hash, attempt and native utility status. Follow the [reconciliation table](database-administration.md#resolve-a-failed-or-uncertain-import) using a fresh connection. A later activation can supersede a committed import. The current edition alone cannot settle a lost reply.

### Migration, restore or backup failed

Keep readers and writers drained, retain receipts, inspect ledger, hashes, database identity and storage. Escalate uncertain outcomes to the database operator. A generation rollback changes software. Restore database state only from a verified backup into an approved target. [Check binary compatibility](database-administration.md#check-binary-compatibility).

**Disk full, permissions or transfer failure.** Inspect the intended mount, capacity, owner, modes, any new partial set and reader-resume receipt. Keep previous verified backups. Restore the intended service state, repair prerequisites, then take a fresh backup during a new authorized window. [Verify the backup set](database-administration.md#create-and-protect-a-verified-set).

### Database unavailable or login stalled

Check `/api/v1/live` and `/api/v1/ready` separately. IBM [ConnectTimeout](https://www.ibm.com/docs/en/db2/11.5.x?topic=keywords-connecttimeout) permits one extra timer second. [ReceiveTimeout](https://www.ibm.com/docs/en/db2/11.5.x?topic=cck-receivetimeout) excludes connection establishment. The API and doctor enforce login_seconds plus one second from dispatch to the login acknowledgement or login error. A blocked read-only child is terminated and reaped before its permit returns. HTTP also limits total connection time. The statement timeout still depends on the driver. The [development CLI diagnostic deadline](db2-client.md#diagnostic-timeout) also covers work after login.

On systemd stop, KillMode=mixed lets the listener drain requests before closing idle sessions, with up to one second for driver disconnect. The final systemd deadline covers the whole cgroup.

### Credential absent or rejected

For API file sources use a root-owned 0400/0600 file or the secret provider's equally restrictive ACL. LoadCredential isolates its snapshot. Source ACLs remain the provider's responsibility. The local Db2 bootstrap explicitly checks root ownership and rejects any group/other mode bits. Atomically replace file sources. Restart the consuming unit for a new snapshot. Validate readiness. Never grant another role read access to diagnose a credential. [Rotate a reader password](db2-client.md#rotate-a-reader-password).

### Container missing or maintenance blocked

Inspect docker.service, the digest, verified mount and ownership receipts. Restore the exact prerequisite. An incomplete initialization requires reconciliation before another attempt. Do not remove receipts or initialize a replacement data directory. [Inspect the instance](db2-server.md#initialize-start-and-adopt).

Units take a nonblocking host directory lock. Managed mutating container commands also acquire a nonblocking lock on /run/postdata-maintenance **inside the admitted container**. The directory is 0550, owned by chaddrm with group chaddrw. The reader cannot open it. A missing directory or incorrect owner/mode fails admission.

When upgrading an earlier container, drain clients and utilities, verify its image, backed-up storage and receipts, then restart the admitted docker-postdata unit in the agreed maintenance window to run the updated identity hook. Check health before starting administration.

The flock parent survives loss of the host client while its command runs. A new command fails admission while the lock is held. After a reboot, container replacement or utility detach, inspect instance utilities, sessions and durable outcomes before resuming.

Filesystem locks cover participating processes on the same kernel and inode. Reserve the maintenance window across clients and external operators. Database transactions, import lease, expected-edition checks and Db2's offline utility exclusion protect their specific operations. An uncontrolled restore, DDL, privileged change or storage replacement requires isolation and a fresh compatibility check.

Public VM and synthetic utility tests cover OS boundaries and failure handling. Database outcome, timing, locks and utility interruption require an entitled disposable environment. [Private qualification](database-administration.md#private-qualification)

## Authorization for the private rehearsal

Supply one approval naming the permitted operations, participating machines and scope below. Record machine IDs, image digest, server build, data and client hashes, approved accounts and time window. Supply credential **paths** through the site's secret provider. Keep credential values outside project records.

1. Confirm entitlement, archive provenance, named hosts and operator acceptance for the [full unmodified client](db2-client.md#full-unmodified-installation). Keep the archive and installed tree outside all Nix stores. Give the API only reader access. Reserve CHADDRV for the fixed verification launcher, separate from the writer and schema owner.
2. Allocate two isolated x86-64 guests on dedicated storage, with no production credentials or host filesystem shares. The local KVM facility can boot the public fixtures. The restricted CI worker is reserved for public jobs. Use the documented reference sizing of four vCPUs, 8192 MiB RAM and an 80 GiB disk per reference guest. Preflight free space for a working copy, staged files, backup and restoration. Supply additional protected storage sized to the actual fixture. Authorize the exact development image or name an independently qualified licensed server. [Reference sizing and deployment](../../examples/greenfield/README.md)
3. Use a disposable CHADDRT clone with a known 006 ledger/backup for reader compatibility, and POSTDATA for the local Community administration drills. Reserve a separate initialized **empty** instance for a restore into POSTDR. Record db2inst1, the authorized instance/backup operator and distinct CHADDRM, CHADDRW and CHADDRR identities. Provide a reviewed synthetic publisher-format ZIP with known SHA-256, counts, address and edition expectations, and the previous candidate binary/generation.
4. Permit connections only among the test API, server ports, private build/backup endpoints and nominated administrators. Supply a verified CA, matching DNS name, alternate resolvable mismatched name, unrelated CA and reachable plaintext control port. Prepare protected backup and off-host destination with checked ownership, capacity and return path.
5. Authorize read-only media/header checks, private relocation, loader test, clean-environment driver calls and redacted diagnostics separately from writes. Run the scalar probe and the TLS controls. On the hardened NixOS API guest run `bash acceptance/reader-hardening.sh VERIFIED_MACHINE_ID 8786` as a permitted process inspector. Compare private registry, cache, temp and dump writes across successful and failed login, reconnect and shutdown. Record only paths, modes, redacted codes and timings.
6. Authorize fixture provisioning, controlled 006 grant and forward migration, manifest corruption/restoration in the clone, concurrent queries, writer denials, import interruption, timed loss of the admin client, intentional publication/backup failures, reboot, offline backup, isolated restore, generation rollback and nominated image-upgrade rehearsal. Follow the target-checked commands and ledger/latency/edition checks in the administration guide. For an uncertain commit, interrupt only the disposable client near commit, reconnect, compare the ledger/attempt/publication with captured evidence and refuse automatic replay. For the image rehearsal take and return a verified backup, clone storage to an isolated disk, and check identity, schema and contents before/after the separately approved upgrade. While writers are drained, run `SWISS_ADDRESS_EXPECTED_IMAGE="$approved_reference" bash acceptance/admin-units.sh image-state "$machine_id"` before and after, supplying each side's independently approved digest. Require successful exit and identical snapshot hashes. Run `python3 acceptance/live_api.py http://127.0.0.1:8786 "$fixture_postcode" "$fixture_sha256"` on both sides. A different image also requires a separately qualified module profile. Record any outcome that could not be induced.
7. Quiesce only these named disposable workloads. Retain a protected verified backup and redacted test report. Discard or restore disposable disks and rotate/revoke the fixture credentials under the owner's cleanup authorization. Keep an interrupted restore isolated. Do not delete an existing backup or use a shared production server for these drills. [Executable private drills](database-administration.md#private-qualification)

## Restored-instance upgrade prerequisite

A source-only 12.1.5 to 12.1.6 rehearsal does not qualify a restored instance. Obtain site entitlement and explicit approval for the exact image pair before acquiring or running it. Record both immutable digests, original database and backup identities, server settings, client and trust inventory. Keep the recovery source offline and unchanged.

1. **Restore.** Use the original server build on an empty isolated target. Verify checksums, ledger, publication generation, selected and retained identities, fields, grants, traversal ACLs, authenticated searches and positive and negative validation. Preserve that checkpoint.
2. **Upgrade.** Use a separate authorized copy. Repeat those comparisons after the supported upgrade and restart. [Check TLS after recreation](db2-server.md#check-remote-tls-after-recreation) before admitting remote clients.
3. **Recover.** Demonstrate recovery from the untouched baseline. Stop on any divergence and discard plans based on the other history. Record recovery time and data loss against site objectives.
