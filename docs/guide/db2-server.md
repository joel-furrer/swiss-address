# Configure the local Db2 instance on NixOS

<span id="local-db2-instance-on-nixos"></span>

For a new combined server and API, [install the standalone guest](../../examples/greenfield/README.md). Use this reference for a database-only host or to [adopt existing storage](#adopt-an-existing-instance). For a remote reader, [connect to the existing instance](first-address.md) without installing this server.

!!! warning "Dedicated non-production host only"
    The Community container runs privileged. Treat the image and Docker administrators as trusted host administrators. Review and accept the terms for the exact image before setting `acceptLicense`. License the separate IBM client independently.

## Configure a database-only guest

[Pin the development flake and pass its inputs](install.md#configure-a-declarative-host). Save this as `swiss-address.nix`. Omit `config.services.swiss-address.package` and skip the two reader checks in the host template. This module imports the [server example](../../examples/nixos/db2.nix) directly from that revision. Supply the [two runtime files](#provide-runtime-credentials) before initialization.

```nix
{ inputs, ... }:
{
    imports = [ (inputs.swiss-address + "/examples/nixos/db2.nix") ];
    services.swiss-address-db2.acceptLicense = true;
}
```

The server module creates a Docker instance service, administrative tools and protected controller directories. [Provisioning, grants, migrations, import and backup](database-administration.md) remain explicit operations.

The [combined example](../../examples/nixos/combined.nix) adds an API and administrative units. It needs a separately qualified managed client and site settings. The standalone guest uses a different, external POSTDATA DSN. Do not combine those profiles. The API can start before the instance becomes ready. [Check reader readiness](db2-client.md#service-startup-and-readiness).

## Supported image and offline preparation

The profile `community-12.1.5` selects the Linux amd64 Community 12.1.5 image at `icr.io/db2_community/db2@sha256:e48ca934c29ab72d9e8b602929e6a52b64841cb7f8ef9426ee8cf5e1bc3e5fb3`. IBM limits this Docker offering to non-production use. It uses a privileged container for instance setup and kernel operations, a persistent instance home, fixed hostname postdb2 and local identities. Treat Docker administrators and the image as trusted administrators of a dedicated host. The server image and the separate Data Server Client archive have different qualification gates. [IBM Community Docker terms](https://www.ibm.com/docs/en/db2/12.1.x?topic=deployments-db2-community-edition-docker) · [IBM persistent home layout](https://ibm.github.io/IBM-Db2-Developer-Extension/docs/tips-and-tricks/manual-db2-installation)

After reviewing the terms and enabling the module, an authorized administrator runs `postdata-instance preload` once per empty engine. Docker verifies content against the exact registry digest and reports the local image ID. A site may instead preseed its engine using an entitled private distribution process. Verify that `docker image inspect` accepts the **complete reference above** and reports linux/amd64 before disconnecting. Some Docker archive transports preserve only a tag and image configuration ID. Such a load requires reconciliation of the manifest identity before use.

Ordinary starts use Docker's never-pull policy. The pinned OCI module supports imageFile and imageStream through a service-start load. dockerTools.pullImage also requires a verified archive output hash and exposes that artifact to store readers. The preloaded policy keeps restricted layers out of the application flake, public caches and runner seeds. A future server image needs its own licensed, qualified profile.

## Storage and credentials

Defaults bind /srv/postdata/database, hadr, backup, incoming and work to their respective paths under the container root. Incoming is read-only. Defaults for CPU, memory and shared memory are 4 CPUs, 6144 MiB and 1024 MiB. The service publishes 127.0.0.1:50000. Select an explicit non-loopback listenAddress and allowExternal for a remote reader. An external bind needs an administrator-controlled Docker forwarding and source-address policy, including IPv6 where applicable. Check access from both an allowed and a denied peer. The module adds no firewall ports.

### Check remote TLS after recreation

This module does not configure server TLS. In an isolated Community 12.1.5.0 recreation, DB2COMM reverted to TCPIP despite retained SSL settings and key material. Where TLS is required, arrange persistent server-side configuration before admitting traffic. Verify an authenticated TLS query with hostname checks after every recreation, and test rejection of the plaintext endpoint. A healthy container alone cannot establish this. Follow the [session check](db2-client.md#verify-tls-on-the-server). See the [native results](../proposals/nixos-refactoring-progress.md#reader-correction-and-final-candidate).

### Prepare the mounts

Before first use, inspect capacity, inodes, mounts, ownership and backups. Set storage.mountPoints to the intended backing mountpoints (default [ "/" ] for a root-disk installation). For a separate filesystem mounted at /srv/postdata set [ "/srv/postdata" ] and declare that filesystem in the host configuration. Identify each separately mounted subtree. Use dedicated host-local storage, stable filesystem IDs and root-controlled parent directories. Fence other engines or hosts at the storage layer if storage could be shared.

Run `postdata-instance prepare-storage` after mounting. This creates missing directories only. The database root is root:root 0755, HADR root:root 0700, backup initially root:root 0700, incoming root:24002 0750 and work 24002:24002 0700. The IBM hook assigns backup to the instance user. Host UID and GID 24002 must be unused or dedicated to chaddrw. The controller checks existing paths without recursively changing ownership. Keep the underlying directories and /var/lib/swiss-address-db2 on persistent storage across generations.

### Provide runtime credentials

Supply two protected, root-owned files with no group or other access. A compatible secret provider can install these before boot of the unit. The environment file accepts exactly the fields emitted by the Greenfield postdata-initialize-secrets command. Set LICENSE=accept, DB2INSTANCE=db2inst1, DBNAME empty, TO_CREATE_SAMPLEDB=false, REPODB=false, PERSISTENT_HOME=true, BLU=false and UPDATEAVAIL=NO, and provide DB2INST1_PASSWORD from the instance secret. Use one nonempty password line for the separate reader file. Keep file bytes out of shell arguments, Nix expressions and diagnostics.

systemd delivers the two files with LoadCredential. Root-only runtime copies supply Docker's environment-file interface and read-only reader mount. The documented IBM image uses an environment password. A verified file-based instance-password switch is still unavailable. Engine administrators can inspect container environment values and the privileged container can access mounted data. The API receives only its configured reader credential. Coordinate rotation with the actual database identity change and recreate the container in a maintenance window. Restart the reader after replacing its credential source.

## Initialize, start and adopt

1. Prepare storage, credentials and the pinned image. Check available resources. Quiesce competing engines. On a fresh host run `postdata-instance initialize` as root. This permits initialization of one empty database/HADR tree. It creates the instance and profile identities. DBNAME stays empty.
2. A persistent pending receipt precedes the one-use runtime authorization. The attached Docker service locks the database directory and rejects colliding container names or mounts. The receipt records the profile, manifest, fixed instance and storage paths, filesystem IDs and directory inodes. Successful instance health, completion of the identity hook and persistent Db2 metadata allow promotion to ready. A configured or running container alone cannot complete this step.
3. On subsequent boots docker-postdata.service checks the ready receipt, protected directories and persisted db2inst1 profile. The instance probe is db2gcf -s. Defaults are 30-second intervals, 10-second probe deadlines, a 180-second start period, three failures and a 600-second total startup deadline. Stop allows the engine 110 seconds. Use `systemctl status docker-postdata` and `docker inspect --format '{{.State.Health.Status}}' postdata` for diagnosis. Check the target database and API separately. Docker activation also requests the guarded instance service. This lets a later daemon activation recover a boot job lost to an engine startup failure. Docker continues probing after startup. An unhealthy result is visible to monitoring and requires investigation.
4. A failed first attempt retains pending. Quiesce the instance, preserve the data and receipts, inspect the storage mapping, engine health and private instance logs, and rehearse recovery on a restore. After resolving the cause, archive the pending receipt outside the controller directory under DBA supervision. Use adopt only for a verified complete layout. A wiped, moved or replaced directory is a recovery event. Never delete a live tree to satisfy preflight.

### Recover from an engine startup failure

If Docker reaches its start limit, inspect `systemctl status docker.service docker.socket` and `journalctl -b -o short-monotonic -u docker.service`. Resolve the daemon, storage or resource fault before clearing a failed engine state. On a dedicated database host an operator can then run `systemctl reset-failed docker.service docker.socket` and `systemctl start docker.service`. Check the guarded instance unit, health and receipt separately. Re-initialization is unnecessary for engine recovery.

### Adopt an existing instance

1. On the existing standalone guest verify a backup. Record the digest, mounts, `db2level`, instance health, POSTDATA ledger, edition and counts.
2. Quiesce clients and writers. Stop the old service **before switching**. Confirm Docker has released the old name and bind mounts. Keep the original private credentials and provisioning receipt.
3. Set the same five directories and mountpoints. Enable the candidate module. As guest root run `postdata-instance prepare-storage` to check permissions, then `postdata-instance adopt`. Adoption requires the persistent instance files, data directory and the same instance health checks.
4. Compare the ledger, counts and reader results before reopening traffic.

A NixOS rollback needs coordinated service cutover. Database recovery uses a verified backup. Rehearse adoption and IBM image startup in isolation before cutover.

The package postdata-role runs fixed-role commands without a running API. The image sees the immutable application and its declared loader/library closure. The API host store and current-system profile are unnecessary. Docker administrators retain control over the privileged engine. The original writer-to-owner statistics delegation remains limited to POSTDATA and its fixed helper. [Optional administrative units](database-administration.md) cover explicit migration, import, backup scheduling and isolated recovery. Rehearse a real backup and restore privately before relying on those units.

## Instance and verifier checks

After a controlled recreation, wait for a healthy admitted container. In the Community guest confirm `docker exec postdata id chaddrv`, `docker exec postdata test -x /usr/local/sbin/postdata-verifier` and the matching application generation. The NixOS module supplies the launcher and grants only the fixed delegation. The authorized instance owner must also apply the database grants on an upgrade. Do not store a verifier, owner or writer password in the API unit.

Retest authenticated queries with the intended hostname and CA after recreation. Preserving database storage does not establish that a site-specific server TLS configuration survived. Preserve the original instance until the replacement has passed these checks.
