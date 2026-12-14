# Independent installation qualification

## Scope and baseline

SwissAddress [v0.2.1](https://github.com/joel-furrer/swiss-address/releases/tag/v0.2.1), API v1 and schema 006 were tested from the public manual on a newly installed NixOS VM. The isolated replay imported the complete eligible ZIP, verified the published edition and served the data restored from its transferred physical backup. The [release qualification](acceptance.md) retains earlier installation measurements.

An independent operator installed a fresh NixOS 26.05.14630.f68407657ad2 guest from the official x86_64 installer onto its own sparse virtual disk. The installer SHA-256 matched the upstream digest. The host provided four vCPUs, 8 GiB RAM and a 52 GiB virtual disk. The guest reported 47 GiB free after first boot. These are measurements from one machine.

The first qualification run used a new operator identity, its own verified SSH host key, sudo and console recovery. A host-only management adapter and separate NAT adapter provided private management and outbound HTTPS. The NAT adapter had no forwarded ports. SSH was the only listening TCP service, and the guest began without SwissAddress, IBM software, ODBC configuration or a database. A powered-off base snapshot preserved that starting state.

The first run inherited a writable global VirtualBox shared folder through Guest Additions despite an empty per-VM share list. Documented transfers used SSH, and service bind sources were on guest storage. Historical access to the mount could not be audited. After preserving that run, the operator restored the clean OS baseline on the same VM and disabled Guest Additions and the vboxsf driver within the guest. The new kernel refused even an explicit driver load. Guest mount inspection showed no host shares, and SSH, console recovery, public HTTPS and the absence of IBM, SwissAddress, DSNs and archive data were reverified.

## Isolated installation replay

Starting again from the cold, empty OS baseline, the operator followed the published manual at `32cc84f6869ff6fcfb4de4ba8921b92a5e0eaad0`. The locked generation built in 6 min 32 s and switched in 17 s. After IBM initialization the native Db2 catalogue returned SQL1031N and the provisioning receipt was absent. Each container bind source resolved to the guest’s ext4 disk or tmpfs. The operator preserved an empty-instance checkpoint before provisioning.

With the public no-clobber procedure, a wrong expected checksum left the target absent. Repeating the original delivery succeeded. A different same-name file was rejected, and the original inode, permissions and digest were unchanged. Native inspection again counted 4,094,306 records. The confined disk-pressure test and first-attempt interruption/recovery also passed on this branch.

The uninterrupted original import and its catalog and edition checks took 7 min 54.642 s. Replay and checks took 3.683 s and returned the same published attempt 2. The active digest, all nine database counts and the six migration hashes matched the original ZIP and released SQL. From build start at 18:22:18 UTC to publication confirmation at 18:50:59 UTC, 28 min 41 s elapsed, including the empty-instance checkpoint and failure drills.

The second physical image was 196,296,704 bytes. Its checksum passed on the workstation, and an encrypted/decrypted round trip returned identical bytes. IBM validated the returned image. Restoring into POSTDR took 3 min 18.884 s. The revised reader checks rejected a postcode with no result. They then passed for both endpoints with the same digest and byte-identical nonempty search results. Exact and unmatched validation, all six ledger hashes and all nine counts matched on POSTDR.

| Isolated replay phase | Peak guest root use | Minimum guest MemAvailable | Peak sampled Db2 cgroup memory |
| --- | ---: | ---: | ---: |
| Complete import | 17.291 GiB | 6.175 GiB | 2.336 GiB |
| Physical restore | 18.192 GiB | 5.682 GiB | 2.643 GiB |

Samples were taken at 10-second intervals. No container OOM kill was recorded.

On this isolated installation, direct HTTP, the unintended-interface checks, proxy TLS, nginx reload and generation rollback all passed again. The operator preserved the complete guest in a powered-off snapshot. On a separate branch of the same VM disk, the operator selected the public annotated release commit `26918539c3fc2cd872cf8e9e2f7ebb5beb9e9fec`, verified only the application lock node changed, and built its named configuration. The transferred backup passed IBM validation and restored as POSTDATA in the previously empty instance.

The candidate host and container executable checksums matched. Migration initially returned SQL1326N / SQLSTATE 58038. The instance owner and TCP reader could connect, but the guide’s mode-0700 restore parent blocked the separate local migration identity. Changing just this newly created parent to owner `db2inst1`, group `chaddrm`, mode `0710` permitted traversal. The migration identity could neither list nor write the parent, and the writer and reader OS accounts could not traverse it. The permissions Db2 created underneath stayed intact. Both migration passes verified all six entries. The restored ledger, including application timestamps, matched the original byte-for-byte. The nine counts, digest, populated search and positive and negative validation results also matched.

On the disposable rehearsal branch, the operator built the saved non-flake OS before stopping services, restored and activated it, and confirmed the application and Db2 ports had closed. The deployed configuration, database files and private credentials were retained. The independently verified full installation and both backups were preserved separately.

## Measured installation times

The table below reports the first technical run. Times for the isolated replay are reported separately above.

| Operation | First run | Replay |
| --- | ---: | ---: |
| Base NixOS installation command | 84.446 s | — |
| Build locked guest generation | about 7 min 2 s | — |
| Activate built generation | 21.056 s | — |
| IBM image download and matching client preparation | 301 s | 1 s |
| Wait for healthy Db2 container | 35 s | — |
| Provision an empty database and grants | 320 s | 9 s |
| Apply six migrations and verify ledger | 30 s | 2 s |
| Import the eligible original ZIP | 9 min 35.126 s | 3.240 s |
| Restore transferred physical image into an isolated database | 3 min 9.609 s | — |

From starting the locked generation build at 16:15:37 UTC to confirming publication at 16:45:47 UTC, 30 min 10 s elapsed. That interval includes the provisioning replays and interrupted-import drill. Base OS installation, download of the installer and operator preparation were separate. Guest build time is approximate. Client preparation, database provisioning and migrations were timed inside the guest. The first service generation reported SwissAddress 0.2.1.

### Guest capacity during data operations

| Phase | Peak guest root use | Minimum guest MemAvailable | Peak sampled container memory.current |
| --- | ---: | ---: | ---: |
| Full import | 17.186 GiB | 5.983 GiB | 1.651 GiB |
| Restore into POSTDR | 18.165 GiB | 6.387 GiB | 1.144 GiB |
| Complete sampled qualification | 18.430 GiB | 5.198 GiB | 2.297 GiB |

The guest and Db2 cgroup were sampled every 10 seconds. The import interval contained 58 guest and 57 container samples, and the restore interval contained 19 samples. The full qualification also used 30-second samples for the early build. Intervals when the VM was rebooting or powered off are excluded. Container memory includes charged file cache. Between the first and last samples the container used 344.3 CPU-seconds over 567 seconds of import and 18.4 CPU-seconds over 182 seconds of restore. No container OOM kills were recorded. These sampled peaks describe one edition and its backup drill. Allow separate capacity for archive retention, future editions, logs and off-host backups.

## Input verification

The operator transferred a separate authorized copy of the original 27,985,896-byte ZIP. The guest's offline inspection matched the independent source count and SHA-256 `4c791e3df6c08c755da6a7079a0cc310a5af243934fb01a4c28483095a379e39`. The header gave an effective date of 2026-10-17, eligible on the 2026-12-14 test date.

| Record type | Source rows |
| --- | ---: |
| 00 | 1 |
| 01 | 5,044 |
| 02 | 1,993 |
| 03 | 2,123 |
| 04 | 168,187 |
| 05 | 27,133 |
| 06 | 1,923,926 |
| 07 | 41,974 |
| 08 | 1,923,925 |
| Total | 4,094,306 |

The four installed administrative commands came from the release. The six recorded migration hashes matched its SQL files.

A missing ZIP and a corrupt ZIP each exited with status 1 and an input-specific diagnostic. On an uninitialized host, all three prerequisite-dependent units were skipped. Running credential initialization twice retained both protected files.

A 2 MiB isolated staging filesystem produced ENOSPC before an attempt was created. In a separate test the operator interrupted an import after the durable receipt appeared. Immediate recovery refused an outstanding run lock. After the Db2 work drained, replaying the same recovery command marked attempt 1 FAILED. The original lock and receipt stayed intact.

The uninterrupted import published attempt 2. Repeating it returned the same attempt. SQL verification matched the nine source counts, all six migration hashes and the published archive digest. CLI search returned 20 candidates, exact validation resolved to the same entrance as its search result, and a nonexistent street had no match. The verifier from the public release passed through an authenticated SSH tunnel against the populated guest.

All fourteen required-reference predicates in schema 006 returned zero unresolved rows. The stored audit recorded 62 unresolved optional agglomeration references, zero resolved routing-postcode differences, 32 zero routing codes and one building without a route.

## Failure diagnostics

| Test on the populated service | Observed result |
| --- | --- |
| Missing reader file | systemd skipped the API. Reinitialization refused the incomplete credential pair. |
| Incorrect reader password | Liveness succeeded. Readiness returned HTTP 503 and doctor reported SQLSTATE 08001. |
| Absent ODBC DSN | Readiness returned HTTP 503 and doctor reported IM002. |
| Valid DSN and mismatched expected database | Readiness returned HTTP 500 and doctor reported `Unexpected directory result.` |
| Database unavailable | The HTTP process remained live. Readiness failed until database connectivity returned. |
| Restored original service configuration | POSTDATA returned ready with the edition published. |

Restarting the API, restarting Db2, recreating the container and rebuilding the same configuration retained the published edition. The container ID changed on recreation.

## Network and TLS

| Mode | Verified result |
| --- | --- |
| Loopback and SSH forwarding | The normal API and demo worked through authenticated SSH. The public verifier passed against the populated API through the tunnel. |
| Direct private HTTP | After the address-only switch, the operator used the documented console check to start the static interface service. Two independent SSH sessions verified the original guest key at its stable address before web activation. The allowed workstation reached the demo and API. A client in a separate network namespace routed through another guest interface, with a working ICMP control, could not reach the application or Db2. |
| Nginx with operator-supplied certificate | The TLS key was staged before the nginx group existed. After switching, the key was root:nginx mode 0640. HTTP redirected with 301 to the expected HTTPS hostname. A private-CA-trusting client received HTML and the populated readiness and edition responses. A wrong hostname failed certificate verification. |
| Listener isolation | With the proxy enabled, both the native service and Db2 used loopback. The authorized workstation could not reach either raw backend. On the unintended ingress interface, TCP 22, 80, 443, 8786 and 50000 were unreachable. |

The test included a verified certificate reload. During one additional warm reboot of the proxy generation, the guest kernel reported an RCU stall in the initrd before switching to the installed root. The previous boot had unmounted the filesystems cleanly. The operator retained a hypervisor snapshot of the stall. A retry of the identical disk and generation reached SSH in 32 seconds and served the original edition over verified HTTPS. A subsequent ordinary warm reboot of that generation also passed without intervention. The static NIC was up at 17:43:37 UTC, and Db2 was healthy with all 4,094,306 records served by 17:44:22 UTC. The cause of the single initrd stall was undetermined.

The private address transition, direct listener and first proxy switch were replayed from the public guide at `89e61c4ef7837f30d09fb700cbd949a52b1a7d3c`.

## Physical backup and restore

The first published manual lacked a complete off-guest transfer, return and restored-reader comparison. The [operations procedure](guide/operations.md#back-up-transfer-and-restore) now covers that round trip with the administrator’s existing verified SSH access.

The operator created a 200,757,248-byte offline IBM backup, transferred it over authenticated SSH to the administrator’s workstation, verified its checksum there and retained an AES-256-GCM encrypted copy. After decrypting and transferring it back to a fresh directory, the operator rechecked the SHA-256 and ran IBM's `db2ckbkp` on the returned image. Restoring from that copy created a separate POSTDR database. The backup vault was outside the guest disk, on the same physical workstation as the hypervisor. Recovery after loss of that workstation was outside this drill.

The six migration versions, hashes and timestamps, selected edition and nine view counts matched POSTDATA. An independent comparison matched both databases to the public release SQL and original ZIP. A second loopback reader connected to POSTDR, passed readiness, returned the same search payload byte-for-byte and matched both positive and negative validation results.

## Configuration audit

| Area | Configuration and evidence |
| --- | --- |
| Product and host pins | The CLI example locks the public v0.2.1 revision. The standalone example locks its package-source ancestor. The host evaluation retained each original lockfile and evaluated both standalone boot configurations. |
| Service privileges | The NixOS module uses a dedicated reader account, a private state directory and a systemd credential. The TOML in the Nix store contains settings. Operator-supplied passwords remain runtime files. The CLI-only profile creates no service. |
| Database boundary | The example binds the Db2 container port on loopback. The privileged container, Docker access and mounted storage are within the guest administrative boundary. Each installation needs its own credentials and data directories. |
| Administrative operations | Bootstrap, provisioning, migrations, import and activation are explicit. The writer-only example uses the separate writer identity and does not start on rebuild. Owner statistics use an argument-checked helper. |
| Startup | Missing reader and instance prerequisites gate the units. The client registry runs before the reader. Db2 startup and HTTP process liveness are separate from database readiness. |
| Site configuration | The installer keeps the guest's hardware and boot configuration. The operator supplies the management interface, private address, allowed client network and TLS files. The application module defaults to loopback and the headless package. |
| Upgrade boundary | A NixOS generation selects software. The persistent database, source archives and credentials survive generation changes. IBM image or client changes need separate compatibility and restore qualification. |

## Documentation and package checks

The locked Nix build generated the manual with MkDocs 1.6.1 and Material 9.7.6. Strict build, repository and rendered link/fragment checks passed. An independent Nix rebuild of the manual at `32cc84f6869ff6fcfb4de4ba8921b92a5e0eaad0` reproduced its existing output. The generated CLI reference came from the executable; the NixOS reference came from module evaluation. All eight product examples were covered by configuration or package checks. A fresh user profile resolved the public v0.2.1 tag anonymously, ran the installed CLI with an empty environment and removed the selected profile entry. The resulting profile contained zero packages. The restricted writer evaluated to `chaddrw` and the existing-server example selected the 0.2.1 headless package.

The locked workspace had 57 passing tests. Strict Clippy, formatting, the Flake checks, full, headless and Rocky package builds, isolated NixOS tests, disconnected OpenAPI verification and the repository-history secret scan passed. A Chromium check at 390 px and 1440 px verified layout, search results, command copying and light/dark switching.

## Installation findings and corrections

### Release download

The first attempt on the clean guest received HTTP 403 while the Nix GitHub fetcher resolved v0.2.1 through the anonymous REST API. No application files had been copied. Both the tag archive and commit archive were reachable over HTTPS. The [corrected public guide](https://joel-furrer.github.io/swiss-address/examples/greenfield/) at `82a6027c7e5e1d8bd1d005e2aa82fcc005ee3dfe` uses the immutable release commit on codeload and verifies its unpacked NAR hash. The strict manual build checks the commit and hash against the host template’s release lock. The independent operator restored the clean base snapshot and completed the documented copy, build and switch using the revised public site.

### First HTTPS activation

A fresh host can lack the local nginx group while the operator is staging the key. The proxy guide at `b0ef749e5f091a1be4763df76d370bc213af9802` obtains the numeric GID from the evaluated proxy configuration before the first switch. The public release lock returned GID 60 on the tested configuration.

### Private address and generation selection

Combining a DHCP-to-static management address change with the direct web switch interrupted SSH and produced a bind error. Console diagnostics showed that DHCP had removed the old address before the new one was assigned. Starting the configured interface service assigned the address, and the independent SSH session recovered. The next ordinary boot brought up the address and services automatically. During the rollback drill the unqualified rebuild command looked for an output matching the machine hostname and exited before changing the system generation. The example’s actual output is named `postdata`. From public revision `89e61c4ef7837f30d09fb700cbd949a52b1a7d3c`, the operator ran the named-output rollback from the guest console. Generation 4 returned to generation 3, and a fresh SSH session, database readiness, edition digest, all counts, six migration hashes and positive and negative validation passed.

## Independent usability review

A separate reviewer started from the anonymous public website at `89e61c4ef7837f30d09fb700cbd949a52b1a7d3c`. The reviewer located the CLI, managed Db2 and standalone paths, prerequisites, licensing and publisher source, first import, web/API access, updates, failure recovery and off-guest backup and restore. This was a documentation walkthrough after the technical installation.

| Finding | Correction |
| --- | --- |
| A delivery with an existing basename could overwrite the retained ZIP. | Transfer each archive to a new private directory, verify its checksum and stage it with an atomic no-replace link. An identical delivery reuses the original. |
| Two failed edition or search calls could produce matching empty output during restore verification. | Check each request separately, require a 64-digit hexadecimal digest and at least one known search candidate, then compare the payloads. The locked manual exercises success, endpoint errors and empty results. |
| Updating the unqualified input could follow main, and the fixed POSTDATA migration target had no rehearsal procedure. | Select a reviewed release revision, check the lock, restore into POSTDATA on an isolated empty instance and verify both copies of the candidate executable before migration. |
| Removing a profile-installed CLI or restoring an originally non-flake host was underspecified. | List and select the CLI profile entry. On the standalone guest, build the saved configuration first, retain deployed settings, explicitly select the original configuration and verify SSH, listeners and retained data. |

The reviewer repeated all four checks from public revision `32cc84f6869ff6fcfb4de4ba8921b92a5e0eaad0` and confirmed the original findings were corrected. The final operations guide also documents stopping the transient restore reader after an unsuccessful comparison so its port is available on retry.
