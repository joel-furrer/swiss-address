# Db2 client and managed ODBC on NixOS

Start with the [existing Db2 installation guide](first-address.md) if you need an API host. Use this page to install the IBM client, configure a DSN or diagnose a connection. The managed reader uses unixODBC. The writer needs a separate local CLP installation.

| Task | Procedure |
| --- | --- |
| New client on a dedicated NixOS guest | [Obtain the authorized archive](#obtain-the-private-qualification-input), then [install offline](#explicit-offline-installer) |
| Client and instance already installed | [Managed TLS](#configure-the-reader) or [external DSN](#external-dsn) |
| Connection opens but transport is uncertain | [Verify TLS on the server](#verify-tls-on-the-server) |
| Password change or failed startup | [Credential rotation](#rotate-a-reader-password) |

## Configure the reader

The [complete NixOS reader](first-address.md#configure-tls-and-the-reader-identity) includes the IBM runtime. For a host that already supplies the full adapter, client instance and library environment, the [minimal TLS module](../../examples/nixos/remote-tls.nix) extends [remote.nix](../../examples/nixos/remote.nix). This second example uses database `POSTDATA`. Set the database name, hostname, port, user, password path and CA for the actual site.

A host selects managed mode by specifying `database.host`. Set `database.dsn` for a custom alias. Supply one adapter using `odbc.driverLibrary` or `odbc.driverPackage`. A package must provide `lib/libdb2o.so` and its qualified runtime dependencies. A package reference retains its closure. An external library path needs an independently maintained runtime. IBM registry, cache, profile or diagnostic requirements depend on the actual client.

The API unit selects generated odbc.ini, odbcinst.ini and db2dsdriver.cfg through its own environment. unixODBC resolves the registered driver name to the absolute adapter. The IBM file describes the endpoint and, for TLS, explicitly selects SSL, the CA file and Basic hostname validation. Select the server's TLS port and a DNS name on its certificate. There is one configured endpoint. The reader passes its expected authorization ID and credential through SQLConnect. Real-driver tests must demonstrate rejection of a wrong CA, wrong name and plaintext listener before production use. [IBM TLS keywords](https://www.ibm.com/docs/en/db2/12.1.x?topic=clients-configuring-tls-using-keystore-non-java-client) · [IBM hostname validation](https://www.ibm.com/docs/en/db2/12.1.x?topic=validation-configuring-db2-clients)

### Verify TLS on the server

IBM gives database, node and DCS catalog entries precedence over XML in the full client. For managed TLS, the module prefixes a DSN of eight bytes or fewer with `SwissTLS_` in the generated TOML, unixODBC registration and IBM XML. For example, `POSTDATA` becomes `SwissTLS_POSTDATA`. The database name stays `POSTDATA`. [Db2 catalog aliases are limited to eight bytes](https://www.ibm.com/docs/en/db2/12.1.x?topic=rules-db2-object-naming). Longer DSNs and external registrations keep their names. Do not override `SWISS_ADDRESS_DSN` in a managed TLS service.

Ask the DBA to inspect a fresh API connection on the **intended server** during a readiness request. In a monitoring session on that database run the following, replacing the reader name if needed.

```sql
SELECT application_handle, session_auth_id, client_protocol
FROM TABLE(mon_get_connection(NULL, -2)) AS c
WHERE session_auth_id = 'CHADDRR';
```

Match the session to the reader and verify its protocol. Where available, compare `SSL_SRV_CERT_LABEL` and `TOTAL_TLS_CONNECTS` to site expectations. The tested IPv4 TLS session reported `SSL4`. Reject local and plaintext connections even if readiness succeeds.

!!! warning "A successful query can use the wrong transport"
    A local catalog alias bypassed the requested TLS endpoint in a Community test. In another test the server adapter took 181 seconds to reject a TLS handshake on a plaintext port despite a five-second login setting. Budget for blocked workers and measure actual deadlines.

Use a dedicated client profile. Include a conflicting catalog alias, wrong CA, wrong hostname and plaintext listener in isolated rejection tests. [IBM connection information precedence](https://www.ibm.com/docs/en/db2/12.1.x?topic=file-order-precedence-obtaining-database-information)

### External DSN

With no host, external ODBC remains the default. Set `odbc.directory` (default `/etc/swiss-address`) and supply the DSN and applicable IBM environment as before. Use ordinary systemd unit overrides for an existing external profile. The importer continues to use externally administered ODBC and local writer authentication. Existing `settings.database`, `settings.reader`, `settings.dsn`, `passwordFile` and `odbcDirectory` are readable compatibility aliases. Their replacements are `database.name`, `database.user`, `database.dsn`, `database.passwordFile` and `odbc.directory`. Normal Nix option priorities apply. TOML and CLI names stay the same.

### Reader credentials

Supply the reader password as an absolute runtime string path. systemd loads it under the credential name `db-password`. Alternatively set `database.useSystemdCredential = true` and supply that credential through the service's LoadCredential or LoadCredentialEncrypted directive. Use a normalized filename without control characters or systemd percent specifiers. The API needs only the reader identity. [Rotate a reader password](#rotate-a-reader-password)

## Listen socket and firewall

The candidate API module adds these options to the existing flake input. Pin a revision that contains them. The released v0.2.1 interface uses `settings.listen`.

```nix
{ inputs, ... }:
{
    imports = [ inputs.swiss-address.nixosModules.default ];
    services.swiss-address = {
        enable = true;
        listen.address = "127.0.0.1";
        listen.port = 8786;
        openFirewall = false;
    };
}
```

The socket and firewall settings above are the defaults. The API itself is disabled until you set `enable = true;`. Supply a numeric IPv4 or unbracketed IPv6 address. A numeric IPv6 scope ID is accepted, for example `fe80::1%3`. The generated Rust TOML contains one socket string such as `[::1]:8786`. Port zero requests a kernel-assigned port, which the API reports at startup. The legacy combined option accepts Rust IPv4:port and [IPv6]:port syntax and reads back the effective socket.

Nix resolves address and port separately. A stronger option definition supplies that component (including mkForce over a normal definition and a normal definition over mkDefault). A component omitted from the split interface inherits the legacy value. At equal priority, values must describe the same IP, scope and port. Explicitly setting the default counts as a definition. For example, with `settings.listen = lib.mkDefault "[::1]:9000"`, setting only `listen.port = 8786` yields `[::1]:8786`.

Setting `openFirewall = true` adds the fixed API port to the host's allowed TCP ports. Port zero with this switch fails evaluation. Apply interface-specific rules, source CIDRs or reverse-proxy policies in the host configuration with the switch off. Database port exposure belongs to the database operator. A loopback bind continues to accept only local traffic even if its port is opened.

## Boot, outages and credential rotation

Each read worker is a reusable process with one private ODBC session. The HTTP process validates and limits requests, sends queries over an inherited Unix socket and reaps a timed-out child before reusing the slot. The service and doctor require Linux procfs to re-execute the same binary. Keep configuration and credentials stable until restart. New processes read the same invocation and credential path. Allow memory for one driver per busy slot and measure the actual service cgroup.

On Rocky, `deploy/swiss-address.service` sets `TasksMax=64`. Parent threads, children, driver threads and helpers all consume that budget. Measure task peaks and memory under the intended service unit before choosing concurrency. For mutable installations drain and restart the API after replacing the executable, client or configuration. Otherwise a running parent can retain old code while a replacement child loads new files.

### Diagnostic timeout

The CLI `doctor` command uses the existing `request_seconds` setting for its entire worker operation (default 30 seconds, range 1–120). The budget starts before worker acquisition and covers login, queries, transaction completion, the complete reply and graceful disconnect. The existing shorter login limit still applies. Timeout, SIGINT and SIGTERM cancel the operation and return a nonzero status after terminating and reaping the child. No flag or configuration key changed. A short request budget can now end a slow diagnostic. This deadline does not cover loading configuration before the worker starts or an uninterruptible kernel wait. HTTP request deadlines are unchanged.

### Service startup and readiness

The enabled reader is wanted by multi-user.target. It binds loopback or wildcard addresses after network.target. A specific non-loopback bind also requests network-online.target to allow the host's configured address to appear. Boot never probes a remote database. With Type=exec, systemd bounds the unit start operation to 30 seconds and can mark the unit active before its listening socket is available. Use the HTTP liveness endpoint to verify that it accepts requests. systemd restarts a failed process after three seconds, subject to five starts per minute. systemd sends SIGTERM on stop. The server stops admitting sockets and drains accepted requests within its configured request lifetime. The unit's stop timeout adds ten seconds to that lifetime.

Use `/api/v1/live` to check the running HTTP process and `/api/v1/ready` to exercise the reader. An unavailable Db2 connection yields HTTP 503. The next request can open a fresh connection. Bounded reader workers, login and statement deadlines and the HTTP request lifetime apply separately. The reader discards handles on ODBC, unexpected-result, commit or rollback errors. The API performs no background reconnection loop. The unit requests journal rate limiting during sustained failures. Confirm effective driver deadlines with the installed IBM client.

The reader verifies the ordered version and checksum pairs in each read transaction. On exact 008, 009 and 010 it also checks directory consistency. It accepts exact 007 through the restricted projection and exact 006 only with separately authorized ledger access. The released 006 reader checked the editions view without this protocol. Qualify locking, privileges and recovery with the actual driver before rollout. [Upgrade matrix](database-administration.md#create-and-upgrade)

### Rotate a reader password

1. Prepare a new protected file on the same filesystem. Use one nonempty UTF-8 line of at most 4096 bytes. Keep credential bytes out of commands and logs.
2. Coordinate the Db2 password change and atomically rename the new file over the source. A running unit retains its systemd credential snapshot.
3. Restart `swiss-address.service`. Verify fresh readiness and a known lookup.

If the source is missing, restore the file and correct unit ordering. Use `stat` and unit status for diagnosis. After correcting a startup rate-limit failure, run `systemctl reset-failed swiss-address` and start the service again.

## Obtain the private qualification input

IBM identifies the full **IBM Data Server Client**, release **12.1.5.0**, build **s2606181600**, Linux **64-bit x86-64 on AMD64/Intel EM64T**, PTF **DYN2606181600AMD64**. In the Linux x86-64 section select the Client. Confirm the order summary before downloading. The expected base archive is `v12.1.5_linuxx64_client.tar.gz`. A differently named update or Runtime Client requires a separate identity and hash review. [Exact Fix Central product selection](https://www.ibm.com/support/fixcentral/quickorder?fixids=%2A-client-%2AFP000&platform=Linux+64-bit%2Cx86_64&product=ibm%2FInformation+Management%2FIBM+Data+Server+Client+Packages&release=12.1.5.0&searchtype=fix&source=dbluesearch) · [IBM release catalog](https://www.ibm.com/support/pages/db2-version-121-mod-5-fix-pack-0-linux-unix-and-windows) · [Archive filename example](https://community.ibm.com/community/user/blogs/hrishikesh-deshmukh/2026/09/15/connecting-to-ibm-db2-using-a-docker-container)

The operator must review the license presented for this exact media and its enclosed license information, including authority to install and use the full unmodified client in the proposed environment. Keep the order/entitlement evidence private. The public catalog does not establish a license identifier, a redistribution grant or a vendor checksum for the operator-supplied archive. Version 12.1.2 ODBC/CLI media had different terms and lacked the required unixODBC adapter. Historical Rocky tests observed incorrect scalar lengths with direct libdb2.so. [Prior adapter and license evidence](../feasibility/db2.md#ibm-client-distribution-review)

Use a private directory **outside every flake source**. After authorized download and before any installation, run the following in Bash.

```bash
set -eu
umask 077
name=v12.1.5_linuxx64_client.tar.gz
vendor="$HOME/.local/share/swiss-address/vendor"
install -d -m 0700 "$vendor"
if test -e "$vendor/$name"; then
    cmp "$HOME/Downloads/$name" "$vendor/$name"
else
    install -m 0600 "$HOME/Downloads/$name" "$vendor/$name"
fi
sha256sum "$vendor/$name"
nix hash file --type sha256 --sri "$vendor/$name"
tar -tzf "$vendor/$name" > "$vendor/$name.members"
```

Compare the digest or signature to IBM's separately supplied verification information when available. Record the exact acquisition source if IBM supplies none. Inventory component archives and their license/notice files offline before extracting reviewed members in an isolated private workspace. Installer top-level listings alone can miss nested libraries. Report the file path, verified digest, applicable terms and permitted builder scope to resume private qualification.

## Full unmodified installation

This is the owner-approved delivery route. Keep the licensed tree outside the Nix store. Repeat installed-file verification after recovery, upgrade or movement to an authorized host. The public tools and service definitions remain reproducible Nix outputs. The historical modified subset and its private-build comparison are excluded from acceptance. [Decision and limitations](../adr/0004-nixos-deployment.md#phase-8-owner-amendment-for-client-delivery-and-upgrade)

IBM identifies Linux x86-64 PTF DYN2606181600AMD64 and build s2606181600 in the [12.1.5 release inventory](https://www.ibm.com/support/pages/db2-version-121-mod-5-fix-pack-0-linux-unix-and-windows). Its Signature field is the version number. IBM documents detached signatures and public keys for Linux images. The public inventory did not furnish an independently trusted checksum, detached signature or key for this client tarball. An authenticated order and matching local copies provide acquisition and continuity evidence. Report cryptographic verification separately.

For an entitled full client, preserve the installer and vendor tree. Use [IBM db2_install](https://www.ibm.com/docs/en/db2/12.1.x?topic=commands-db2-install-install-db2-database-product) in a private compatible environment. Check the client prerequisites with `./db2prereqcheck -c -v 12.1.5.0`. Noninteractive installation requires confirmation of the holder's existing acceptance with `-y`. Select CLIENT and the full path /opt/ibm/db2/V12.1. Keep the client profile and registry separate from the application package. Use the external driverLibrary setting in the managed example and supply the dependency search path only to the reader unit. Verify actual CLI and GSKit loading, the client instance, writable caches, credentials and TLS before admitting requests. The private qualification record tracks what has run on NixOS. This approach requires its own installation and access rights. It requires neither a changed RUNPATH nor the candidate subset.

For the [tested guest profile](../proposals/nixos-refactoring-progress.md#standalone-client-on-both-nixos-guests), the [IBM runtime module](../../examples/nixos/ibm-client-runtime.nix) supplies the dependencies, restricts cache writes and binds a service-private diagnostic directory. Apply these service bindings **after** creating the vendor instance. Both reader examples import this file.

<!-- include: examples/nixos/ibm-client-runtime.nix -->

Keep media outside the flake source and verify the full SHA-256 before running the installer. Use a dedicated private installation step and record the installer version, input digest, public prerequisites, product path and [client instance creation](https://www.ibm.com/docs/en/db2/12.1.x?topic=clients-data-server) separately. A managed account alone does not create the IBM instance. Confirm runtime access as the service identity. Limit profile writes to the observed cache file and service-private diagnostics. Verify the executable and library inventory before and after service use. Do not rerun the installer on ordinary activation or automatically replace an existing copy. A NixOS rollback changes the declared service and dependencies independently of this installation.

The tested installer ran inside each guest in a private mount namespace with the Rocky 9.9 minimal root pinned in nix/rocky-image.nix. Direct NixOS prerequisite detection had failed with DBT3505E. This is a compatibility test without a vendor support claim. The installed reader runs directly under systemd on NixOS. No installer, container or compatibility root is required at reader startup.

### Explicit offline installer

#### Prepare the guest

On a dedicated x86-64 NixOS guest, [configure the locked flake input](install.md#configure-a-declarative-host). Reserve unused `db2cli` and `swiss-address` accounts, a fresh IBM installation root, empty `/var/db2` and empty `/var/lib/db2cli`. Budget for the archive, temporary copies, Rocky root and final tree. Restrict guest access to authorized users.

For the first generation save this file as `client-setup.nix` beside the host flake. In the host template replace `./swiss-address.nix` with `./client-setup.nix`, omit `config.services.swiss-address.package` and skip the reader checks. Build and switch that generation before disconnecting. It provides both accounts and the installer. No IBM files enter the store.

```nix
{ inputs, lib, pkgs, ... }:
{
    environment.systemPackages = [
        inputs.swiss-address.packages.x86_64-linux.db2-client-installer
    ];
    users.groups.swiss-address = {};
    users.users.swiss-address = {
        isSystemUser = true;
        group = "swiss-address";
    };
    users.groups.db2cli = {};
    users.users.db2cli = {
        isSystemUser = true;
        group = "db2cli";
        home = "/var/lib/db2cli";
        createHome = true;
        homeMode = "0710";
        shell = lib.mkDefault pkgs.bashInteractive;
    };
}
```

#### Install and verify

Acquire the authorized archive once per version and keep it in private custody. Transfer the unchanged bytes only to entitled guests over a protected channel. Use a private root-owned directory and a root-owned 0400 or 0600 regular file. Keep it out of the Nix store, flake, caches and service environment. Verify the [rights and provenance](#verify-the-input-and-scope) first. **Only a holder who has already read and accepted the applicable terms** may record that decision. The following explicit guest command passes IBM's -y flag on first installation. There is no activation hook.

```bash
sudo swiss-address-install-client install --record-existing-acceptance /var/lib/p8-client/v12.1.5_linuxx64_client.tar.gz
sudo swiss-address-install-client verify
```

Expect `Verified full IBM Client 12.1.5.0 installation.` The reader does not depend on this installer at runtime. Keep the setup module if you want to repeat verification. Continue with [TLS](first-address.md#connect-the-remote-reader) or [SSH](ssh-reader.md#configure-the-nixos-host).

The command locks /var/lib/swiss-address-client and checks SHA-256 `422126f21d76cf3d92717981927644e316101fb4480b4fc67694a79ad50ee526` on a private copy before unpacking. It validates the signed RPMs, runs db2prereqcheck, db2_install for CLIENT and db2icrt for the db2cli client instance. Setup uses private mounts and loopback-only networking. This is privileged installation of trusted software. The temporary root exposes guest devices, proc and sys, and the guest store read-only. No vendor path is a Nix build input.

#### Diagnose an interrupted installation

A repeat checks the archive and existing installation without reinstalling. Standalone verify needs no archive. Both check required registry and instance paths and compare the versioned product tree against the private manifest of content hashes, paths, links, modes and numeric ownership. This local baseline detects drift. It does not authenticate the first install or hash mutable instance state. Preserve setup.log and any pending marker under /var/lib/swiss-address-client on failure. Reconcile with the registry, inventory and instance before proceeding. Never adopt an unknown installation by regenerating the manifest.

#### Check the running reader

After installation check db2level under the client profile, the traversal ACL and the service mounts. Provide the protected reader credential and CA, start the unit, check live, ready, expected edition, known addresses and CHADDRR over SSL4 and repeat verify. For an upgrade prepare a separate authorized installation with its own reviewed media pin, registry, instance and receipt. Qualify and switch the reader explicitly. Retain the old environment for rollback. V12.1 alone does not identify a fix pack. The versioned tree is read-only to the service. Vendor-created state remains outside Nix generation rollback and there is no byte-reproducibility claim for this installation.

## Private Nix media intake and loader test

**Excluded historical experiment.** Use the [full unmodified installation](#full-unmodified-installation) above. Keep `services.swiss-address.odbc.acceptLicense` false. Server image acceptance is a separate operator decision under `services.swiss-address-db2.acceptLicense`. Neither setting authorizes client acquisition, modification or distribution.

### Read-only media inventory

The supplied Linux x86-64 archive has local SHA-256 `422126f21d76cf3d92717981927644e316101fb4480b4fc67694a79ad50ee526`. Its product tag identifies IBM Data Server Client 12.1.5 and client/db2/license/client contains the s2606181600 build marker. The nested BASE_CLIENT 12.1.5.0 archive contains lib64/libdb2o.so pointing to libdb2o.so.1. The target is a 43,188,728-byte x86-64 ELF64 shared object. Its direct NEEDED list includes libcrypt.so.1, libpam.so.0, libxml2.so.2, libstdc++, libgcc_s, libc, libm and IBM g11n, genreg, install, locale, osse, osse_db2, sdbin and trcapi libraries. RUNPATH includes vendor build paths and /opt/ibm/db2/V12.1/lib64 and its gskit directory. These findings come from archive headers and readelf on an anonymous memory file. Compare the digest with a trusted IBM source, confirm provenance, rights and authorized private builders, then test the full dependency closure and real authentication/TLS. No vendor scripts or driver were run for this inventory.

### Private reader candidate

**Historical analysis only.** Use the [full unmodified installation](#full-unmodified-installation).

The included English License Information for IBM Data Server Client 12.1.5 Tool names L-LMXF-493H3B and the base IPLA i125-3301-15 subject to the operator's applicable agreement. Review its supporting-program and redistributable-object provisions against the exact components and intended use. The separate redist.txt identifies the Driver Package. The appearance of an adapter name in a file list alone cannot authorize redistribution of this Client payload, modifying vendor objects, or exposing downstream systems to other store users.

#### Verify the input and scope

Read `client/db2/license/en_US.iso88591/client_LI_en` from the original archive. It includes [L-LMXF-493H3B](https://www.ibm.com/terms?id=L-LMXF-493H3B&lc=en) and [IPLA i125-3301-15](https://www.ibm.com/terms?id=i125-3301&lc=en) (October 2021). Check the applicable prior agreement, transaction documents, country terms and proof of entitlement with the license holder. The IPLA preamble covers downloading, installation, access and copying. Have the authorized holder decide before intake.

| Operation | Evidence required from the operator |
| --- | --- |
| Authenticate | Record the authenticated Fix Central order or the holder's acquisition statement and local hash. Check the exact order for verification files. IBM describes [detached signatures for Linux installation images](https://www.ibm.com/docs/en/db2/12.1.x?topic=installing-requirements-db2-products). If supplied, authenticate the key separately and use the [verification method matching the actual signature and key](https://www.ibm.com/docs/en/db2/11.5.x?topic=installing-code-signing-db2-images-post-02282023). Record the verified key fingerprint, command, outcome and archive digest privately. Local byte agreement alone cannot prove origin. |
| Extract, install and run | IPLA `1(a–g) addresses partial copies, installation supporting authorized use, a backup copy, notices, users acting for the licensee and limits on separate use. The LI limits use to Db2 12.1 or successors. Supporting programs including GSKit and ODBC/CLI must support the principal program. Confirm entitlement covers the selected subset, each guest and builder and every operator. |
| Change ELF files | The LI's Modifiable Third Party Code section concerns specifically identified third-party code. Review NOTICES and NON_IBM_LICENSE and obtain an applicable basis for changing IBM RUNPATHs. The excluded prototype changes vendor files. Stop before building if that basis is absent. |
| Private Nix propagation | Inventory store readers, build accounts, logs, mirrors, backups and downstream closures. Confirm copying and access rights for every destination and organizational boundary under `1(c–g). Isolate the store and disable upload hooks, external builders and substitution. A trusted cache signature authenticates a build without granting deployment rights. |
| Automate acquisition | IBM describes [secure Fix Central transfer methods](https://www.ibm.com/support/pages/changes-fix-central-bulkftp-download-method). Confirm product-specific access, service-account permission, order and signature handling before automating. No stable authenticated unattended URL was established. Prefer one verified acquisition per version with explicitly permitted private transfers. The external installer requires no store intake. |
| Distribute externally | The LI Redistributables section lists Unix libdb2o.so and libdb2o.so.1. Check each object against the list, the value-added application condition, purpose, notices, trademark restrictions and protective end-user agreement. No blanket right for the archive, modified subset or system closure was established. Keep the public flake free of these bytes. |

The excluded prototype assembles BASE_CLIENT, DB2_PRODUCT_MESSAGES_EN and GSK_CRYPTO from the supplied archive. Its reader layout includes the unixODBC adapter, dependent vendor libraries, configuration templates, conversion and message data, authentication plugins, notices and GSKit 9 with its signed ICC tree. It excludes CLP and the administrative API shim that needs server libdb2e and vendor ICU 77. Static inspection of 413 selected paths found external ELF dependencies on glibc, the C++ and GCC runtimes, legacy libcrypt, PAM, libxml2.so.2 and Kerberos. The derivation sets explicit runpaths on the top-level shared libraries and client authentication plugins, leaving the ICC objects intact. Runtime loading, additional plugins, ICU/GSKit discovery, NSS, registry access and service-private mutable files remain qualification gates.

The historical `lib.db2Client` function remains available for interface compatibility only. No private subset build, relocation, distribution or independent proprietary reproduction is qualified. The five public build comparisons include installer tooling alone. Keep all vendor files, installed trees and dependent closures out of public inputs, builders and caches. [Private rehearsal](security-and-recovery.md#authorization-for-the-private-rehearsal)
