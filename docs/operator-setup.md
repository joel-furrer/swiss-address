# Operator setup

Start in the active project checkout. The runner and database use separate machines and credentials. Either sequence can be completed first.

- [Forgejo and NixOS](#forgejo-runner) — register the guest, activate the pinned module, verify isolation, run the reviewed job, require its status and demonstrate failure and correction on a disposable PR.
- [IBM Db2](#ibm-db2-test-database) — discover the instance, create the isolated CHADDRT database, grant the dedicated read-only role and run a TLS-protected parameter-binding test.

## Forgejo runner

Use Bash. The control workstation needs Git, curl and jq. If jq is missing, enter `nix shell --no-update-lock-file --inputs-from . nixpkgs#jq` from the project checkout. The existing guest deployment must supply an installed NixOS baseline, its hardware configuration, 2 vCPUs, 6 GiB RAM, a 40 GiB capped disk, its own store and a clean recovery snapshot. The hypervisor/network operator must supply the dedicated interface, default-deny IPv4/IPv6 rules, a guest-reachable Forgejo HTTPS relay and filtered dependency gateway described in the [pilot acceptance tests](proposals/runner.md#hosted-pilot-acceptance). These site values and a deployed online guest have not been established in this checkout. The workstation API below is loopback-only. The guest uses the TLS relay.

### 1. Register once on the control workstation — repository administrator

Use the administrator's existing protected curl configuration. Keep the runner token on workstation tmpfs until transferring it at the trusted guest console. Turn off shell tracing. An existing registration can be reused with its own UUID and token. The project's issue credential has insufficient permissions.

```bash
set -euo pipefail
set +x
api=http://localhost:3000/api/v1/repos/joel/swiss-address
site=http://localhost:3000/joel/swiss-address
read -rp 'Path to existing administrator curl config: ' admin_config
admin() { curl -q -fsS --noproxy '*' --max-time 30 --config "$admin_config" "$@"; }
admin "$api" | jq -e '.permissions.admin == true'
umask 077
test "$(findmnt -nro FSTYPE -T "$XDG_RUNTIME_DIR")" = tmpfs
session_dir=$(mktemp -d "$XDG_RUNTIME_DIR/swiss-runner.XXXXXXXX")
admin "$api/actions/runners" | jq 'map({id,name,uuid,status})'
# For a NEW registration only, after checking for an existing pilot:
admin --json '{"name":"swiss-address-pilot","description":"Dedicated NixOS one-job pilot"}' \
    "$api/actions/runners" > "$session_dir/registration.json"
jq -er '.uuid' "$session_dir/registration.json"
```

The POST returns HTTP 201 with the new repository runner's ID, UUID and token. Only the UUID belongs in the guest deployment. Use the local **Settings → Actions → Runners → Create new runner** form instead if the administrator uses a browser session. Never place the API credential on the guest. [Registration and credential handling](https://forgejo.org/docs/v15.0/admin/actions/registration/)

### 2. Activate the prepared module — dedicated guest deployment owner and guest root

In the guest deployment flake pin the reviewed project commit in its `swiss-address` Git input (for example `git+https://<verified-relay>/joel/swiss-address.git?ref=session/overnight-verified&rev=b81f6fef20433b809bda0a4bb36bb60a13335b80` for the original pilot) and set `inputs.nixpkgs.follows = "swiss-address/nixpkgs";`. Add the following module to the installed guest's existing `nixosConfigurations.swiss-address-runner` modules. Supply the real public origin, its verified public CA, and the returned UUID. For the first build only, substitute 64 zeroes in the digest. Preserve the guest's existing boot, hardware and interface definitions.

```nix
(import (swiss-address + "/infra/runner/guest.nix") {
  forgejoUrl = "https://forgejo.example.invalid";
  publicCaFile = ./forgejo-public-issuer.pem;
  runnerUuid = "00000000-0000-4000-8000-000000000001";
  launcherImage = "localhost/swiss-address-launcher@sha256:<64-hex-manifest-digest>";
  repositoryCheck = swiss-address.packages.x86_64-linux.repository-check;
})
```

From the **dedicated guest root console**, in that reviewed deployment checkout, build and load the archive from the same locked generation. The baseline must already trust the public issuer for the first fetch of a private-CA relay.

```bash
set -euo pipefail
archive=$(nix build --no-update-lock-file --no-link --print-out-paths \
    .#nixosConfigurations.swiss-address-runner.config.system.build.swissRunnerImage)
nixos-rebuild test --flake .#swiss-address-runner
test "$(systemctl is-active swiss-address-runner || :)" = inactive
systemctl --user --machine=swiss-ci@. is-active podman.socket
test ! -S /run/podman/podman.sock
pilot_podman() {
    runuser -u swiss-ci -- env HOME=/var/lib/swiss-ci XDG_RUNTIME_DIR=/run/user/970 podman "$@"
}
pilot_podman load --input "$archive"
digest=$(pilot_podman image inspect localhost/swiss-address-launcher:pilot --format '{{.Digest}}')
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]]
image_ref=localhost/swiss-address-launcher@"$digest"
pilot_podman image exists "$image_ref"
printf '%s\n' "$image_ref"
```

Set `launcherImage` in the deployment to the printed digest reference. Run the commands below from the same root console. Confirm the effective unit is manually started, the guest socket is rootless, and the image loads by digest with pulling disabled. Review the hypervisor's actual interfaces, storage, limits and forbidden-route counters. Use only operator-controlled deny canaries.

```bash
nixos-rebuild test --flake .#swiss-address-runner
test "$(systemctl is-active swiss-address-runner || :)" = inactive
test "$(nix config show trusted-users)" = root
test "$(nix config show sandbox)" = true
test "$(nix config show sandbox-fallback)" = false
test ! -e /run/secrets/swiss-address-runner
test -z "$(findmnt -rn -t virtiofs,9p || :)"
nixos-rebuild switch --flake .#swiss-address-runner
read -rp 'Guest-facing HTTPS Forgejo origin: ' origin
[[ $origin == https://* ]]
git -c credential.helper= -c http.followRedirects=false ls-remote \
    "$origin/joel/swiss-address.git" refs/heads/main
# Through the same rootless API socket used by the runner:
sock=unix:///run/user/970/podman/podman.sock
pilot_podman --remote --url "$sock" run --rm --pull=never --user 1000:1000 \
    --security-opt=no-new-privileges --cpus=2 --memory=4g --pids-limit=256 \
    "$image_ref" /bin/sh -eu -c '
        cat /proc/self/uid_map
        test ! -e /run/secrets/swiss-address-runner
        test ! -S /run/podman/podman.sock && test ! -S /run/user/970/podman/podman.sock
        test -S /nix/var/nix/daemon-socket/socket
        cat /proc/self/mountinfo
        bwrap --unshare-user --unshare-pid --unshare-uts --unshare-ipc --new-session \
            --die-with-parent --cap-drop ALL --clearenv --ro-bind /nix/store /nix/store \
            --ro-bind /nix/var/nix/daemon-socket /nix/var/nix/daemon-socket \
            --ro-bind /bin /bin --proc /proc --dev /dev --tmpfs /tmp \
            --setenv HOME /tmp --setenv PATH /bin --setenv NIX_REMOTE daemon \
            -- /bin/nix --extra-experimental-features nix-command store info --json
    '
```

Expected results are the current main SHA, read-only store and daemon-socket mount flags, container UID 1000 mapping to guest UID 200999, and `"trusted":false` from the guest daemon. Complete the dependency fetch, network denial, build sandbox and synthetic credential/process checks in stages 2 and 3 before dispatch. Keep the service offline on failure. Snapshot the powered-down, credential-free baseline after the checks and boot it again for dispatch.

### 3. Select and run one reviewed job — control workstation and guest root

For each attempt, set `pr` to the PR number and `run` to the Actions API run ID. List recent IDs, web URLs and commit SHAs with `admin "$api/actions/runs?limit=50" | jq -r '.workflow_runs[] | [.id,.html_url,.commit_sha] | @tsv'`. The original review of PR 30/run 3 was for head `b81f6fef20433b809bda0a4bb36bb60a13335b80` against `799401e566cbd42604cb66a60c07864b465c7ae7`. Each subsequent revision needs its own reviewed pair and run ID. Check both event SHAs, the reviewed title, the entire workflow tree and admission-sensitive build files. Compare the result to the diff actually reviewed. A later head, target SHA or edited title requires fresh review.

```bash
read -rp 'Reviewed PR number: ' pr
read -rp 'Reviewed API run ID: ' run
read -rp 'Full head SHA from the completed review: ' reviewed_head
read -rp 'Full main SHA from the completed review: ' reviewed_main
read -rp 'Exact reviewed PR title: ' reviewed_title
[[ $pr =~ ^[1-9][0-9]*$ && $run =~ ^[1-9][0-9]*$ ]]
[[ $reviewed_head =~ ^[0-9a-f]{40}$ && $reviewed_main =~ ^[0-9a-f]{40}$ ]]
test "$(admin "$api/branches/main" | jq -er '.commit.id')" = "$reviewed_main"
admin "$api/pulls/$pr" | jq -e --arg h "$reviewed_head" --arg b "$reviewed_main" \
    --arg t "$reviewed_title" '.state == "open" and .base.ref == "main" and
    .head.sha == $h and .base.sha == $b and .title == $t'
run_index=$(admin "$api/actions/runs/$run" | jq -er '.index_in_repo')
admin "$api/actions/runs/$run" | jq -e --arg h "$reviewed_head" --arg b "$reviewed_main" \
    --argjson p "$pr" --arg t "$reviewed_title" '.event == "pull_request" and .workflow_id == "quality.yaml" and
    .commit_sha == $h and .status == "waiting" and
    (.event_payload | fromjson | .number == $p and .pull_request.base.sha == $b and
    .pull_request.head.sha == $h and .pull_request.title == $t)'
git fetch origin refs/pull/"$pr"/head refs/heads/main
git show "$reviewed_head":.forgejo/workflows/quality.yaml
git diff --stat "$reviewed_main...$reviewed_head"
```

Open `$site/actions/runs/$run_index` in the administrator's browser. In its developer console use the following read-only expression. The run page gives the database job ID and attempt number. The trailing `/jobs/0` in a job URL is a display index.

```javascript
const d = document.getElementById("repo-action-view").dataset
;[d.runId, d.attemptNumber, d.workflowSourceUrl,
  JSON.parse(d.initialPostResponse).state.run.jobs[Number(d.jobIndex)]]
```

Compare that full workflow commit and run ID to the selected event. Use the displayed verify job ID and attempt to select exactly one waiting handle. Keep the handle inside the control and guest consoles.

```bash
read -rp 'Verified job database ID: ' job
read -rp 'Verified attempt number: ' attempt
admin "$api/actions/runners/jobs?labels=swissaddress-nix-x86_64" | \
    jq -er --argjson j "$job" --argjson a "$attempt" \
    '[.[] | select(.id == $j and .attempt == $a and .name == "verify" and
    .status == "waiting" and .runs_on == ["swissaddress-nix-x86_64"])] |
    if length == 1 then .[0].handle else error("job/attempt mismatch") end'
```

From a **root Bash console on the dedicated guest**, enter that handle. At the non-echoing token prompt use only this repository registration's token, transferred through the trusted console or secret provisioner. Reprovision after boot. On the workstation the value lives in the mode-0600 registration response on tmpfs. Keep it out of terminal recordings, shell history and journals.

```bash
set -euo pipefail
set +x
umask 077
install -d -m 0700 /run/swiss-address-pilot
if ! test -d /run/secrets; then install -d -m 0700 /run/secrets; fi
if ! test -f /run/secrets/swiss-address-runner; then
    read -rsp 'Repository runner token: ' pilot_token
    echo
    test -n "$pilot_token"
    printf '%s' "$pilot_token" > /run/secrets/swiss-address-runner
    unset pilot_token
    chmod 0400 /run/secrets/swiss-address-runner
fi
read -rp 'Selected job-attempt handle: ' handle
[[ $handle =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]
printf 'SWISS_JOB_HANDLE=%s\n' "$handle" > /run/swiss-address-pilot/attempt
systemctl start swiss-address-runner.service
systemctl show swiss-address-runner -p ActiveState -p Result -p ExecMainStatus
```

During the run, `admin "$api/actions/runners" | jq 'map({id,name,labels,status})'` should show the repository pilot and its sole label. In the run log verify the `Checking <base>..<head>` message and the job's exit status. After the service exits remove only `/run/swiss-address-pilot/attempt`. Inspect `pilot_podman ps -a`, `pilot_podman volume ls`, `systemd-cgls --unit=nix-daemon.service` and `df -h /nix/store` against the clean baseline. Restore the offline snapshot if cleanup, quotas or build termination are uncertain. Never admit the next handle before cleanup.

### 4. Require the observed passing context — repository administrator

After the first passing hosted PR run, on the control workstation capture its emitted context from the status on that exact SHA. The observed pending candidate context was `SwissAddress / verify (pull_request)`. Verify its target URL points at the selected run.

```bash
context=$(admin "$api/commits/$reviewed_head/status" | jq -er --arg r "/actions/runs/$run_index/" \
    '[.statuses[] | select(.status == "success" and (.target_url | contains($r)))] |
    if length == 1 then .[0].context else error("expected one passing job") end')
effective=$(admin "$api/branches/main" | jq -r '.effective_branch_protection_name // ""')
if [[ -z $effective ]]; then
    jq -n --arg c "$context" '{rule_name:"main",enable_push:false,apply_to_admins:true,
        enable_status_check:true,status_check_contexts:[$c]}' |
        admin --json @- "$api/branch_protections" > /dev/null
elif [[ $effective == main ]]; then
    admin "$api/branch_protections/main" | jq --arg c "$context" \
        '{enable_status_check:true,apply_to_admins:true,
          status_check_contexts:((.status_check_contexts // []) + [$c] | unique)}' |
        admin --request PATCH --json @- "$api/branch_protections/main" > /dev/null
else
    echo "Review the existing shared protection rule $effective before editing main" >&2
    exit 1
fi
admin "$api/branch_protections/main" | jq -e --arg c "$context" \
    '.enable_status_check and .apply_to_admins and (.status_check_contexts | index($c) != null)'
admin "$api/branches/main" | jq -e --arg c "$context" \
    '.protected and .enable_status_check and (.status_check_contexts | index($c) != null)'
```

The new exact rule disables direct pushes and enforces the check for administrators. Editing an existing exact rule adds the context to its current set. Coordinate concurrent settings changes with the other repository administrators. [Forgejo branch protection](https://forgejo.org/docs/v15.0/user/repository/protection/)

### 5. Prove the failure blocks integration, then correct it — project contributor and merge-authorized reviewer

Use a clean writable checkout, with its project hooks installed. Create a disposable PR targeting main from the exact reviewed local candidate. Its single synthetic test fails deliberately. Preserve the operational PR and its evidence.

```bash
test -z "$(git status --porcelain)"
drill=m00/gate-drill-$(date -u +%Y%m%dT%H%M%SZ)
git switch -c "$drill" "$reviewed_head"
test ! -e tests/pilot_gate.rs
cat > tests/pilot_gate.rs <<'RS'
#[test]
fn pilot_package_name() {
    assert_eq!(env!("CARGO_PKG_NAME"), "intentional-pilot-failure");
}
RS
git add -- tests/pilot_gate.rs
git commit -m 'test(ci): demonstrate the hosted quality gate failure'
bad=$(git rev-parse HEAD)
git push -u origin "$drill"
pr=$(jq -n --arg head "$drill" '{head:$head,base:"main",
    title:"test(ci): exercise hosted failure and correction",body:"Disposable M00.5 drill for #9. Close after verification."}' |
    admin --json @- "$api/pulls" | jq -er '.number')
printf '%s/pulls/%s\n' "$site" "$pr"
```

Find the new run on that PR, set `run` to its actual **API run ID** and repeat step 3 using this `pr`. Verify `reviewed_head == bad` before dispatch. After the job finishes run the assertions below. In the English PR merge panel, as an administrator or another normally merge-authorized user, verify **Some required checks were not successful** and that immediate merge is unavailable. In the same PR page console, `[...document.scripts].some(s => /['"]canMergeNow['"]:\s*false/.test(s.textContent))` checks the server-rendered immediate-merge decision in 15.0.7. Expect true on the failing revision. Capture that evidence with the failing test log, PR, run, context, head and unchanged target SHA. A pending check, a conflict or an absent permission cannot demonstrate this gate.

```bash
assert_status() {
    admin "$api/commits/$1/status" | jq -e --arg h "$1" --arg c "$context" --arg s "$2" \
        --arg r "/actions/runs/$run_index/" '.sha == $h and
        any(.statuses[]; .context == $c and .status == $s and (.target_url | contains($r)))'
}
assert_status "$bad" failure
admin "$api/pulls/$pr" | jq -e --arg h "$bad" '.state == "open" and (.merged | not) and .head.sha == $h'
test "$(admin "$api/branches/main" | jq -r '.commit.id')" = "$reviewed_main"
sed -i 's/intentional-pilot-failure/swiss-address/' tests/pilot_gate.rs
git add -- tests/pilot_gate.rs
git commit -m 'test(ci): correct the hosted quality gate fixture'
good=$(git rev-parse HEAD)
git push origin "$drill"
```

For the new run repeat step 3 with its ID and `reviewed_head == good`. After `assert_status "$good" success`, confirm the failed-check reason has cleared on the same PR and the immediate-merge decision is true when all other requirements pass, record the successful run and close the drill PR unmerged with `admin --request PATCH --json '{"state":"closed"}' "$api/pulls/$pr" > /dev/null`. Keep protection active. Record cancellation, clean restore and resource evidence separately in #9. A single green job satisfies only the hosted quality test.

For an actual integration, audit the separate main push run at its published SHA and preceding main SHA using the same reviewed-handle selection. Finish #11 only after its clean-clone and hosted acceptance criteria are met.

## IBM Db2 test database

The December 6 read-only attempt verified the SSH host key at `192.168.56.101:22`. Batch authentication for `bbwuser` returned exit 255 before the first remote command. The VM OS, Db2 server edition/fix pack, instance owner, listener, authentication method, database catalog, installed client and the user's authorities therefore remain unknown. The trial below targets Db2 LUW 11.5/12.1 and the 64-bit IBM CLI 12.1.2 on a Rocky 9 x86_64 client. Match the discovered releases to IBM's platform report before use. [IBM platform reports](https://www.ibm.com/support/pages/node/612045)

1. **VM operator, read-only.** Sign in with the existing authorized account and the previously verified host key. Inventory the running instance owners, without connecting to any database. If several owners appear, the DBA must identify the intended instance.

   ```bash
   ssh -o StrictHostKeyChecking=yes -o ForwardAgent=no bbwuser@192.168.56.101
   id
   cat /etc/os-release
   uname -m
   getconf GNU_LIBC_VERSION
   ps -C db2sysc -o user:32= | sort -u
   rpm -q unixODBC libxcrypt-compat
   command -v db2 db2level db2cli odbcinst
   if command -v odbcinst >/dev/null; then odbcinst -j; odbcinst -q -d; fi
   ```

2. **Instance operator, read-only.** Use an existing authorized instance-owner login. For a site that already allows the operator to assume that login, use the first two commands below. Run the rest in that owner's fresh shell. Record the selected instance, engine version and edition, OS groups with instance authority, authentication policy, existing TLS service and default database path. Resolve a named TLS service with `getent services SERVICE_NAME/tcp`. Ask the DBA for the certificate DNS name, trust anchor, a dedicated existing login without administrative group membership, and available space at the database path. Review the catalog locally for a pre-existing **name or alias** CHADDRT. Stop on any collision, unapproved storage, or a shared-instance configuration that would register a new database in an external directory. Existing databases and service configuration are outside this procedure.

   ```bash
   read -rp 'DBA-confirmed instance owner: ' instance_owner
   sudo -iu "$instance_owner"
   . "$HOME/sqllib/db2profile"
   id
   db2 get instance
   db2level
   db2licm -l | grep -Ei 'Product name|Product identifier|Version information'
   db2set DB2COMM
   db2 get dbm cfg | grep -Ei 'SYSADM_GROUP|SYSCTRL_GROUP|SYSMAINT_GROUP|SYSMON_GROUP|AUTHENTICATION|SRVCON_AUTH|SVCENAME|SSL_SVCENAME|DFTDBPATH'
   db2 list db directory
   ```

3. **DBA, privileged database creation.** Requires SYSADM or SYSCTRL on this running local instance, plus the creator's CHADDRT security authority for the grants. Run once, only after the previous checks. The example grants access to an existing dedicated authentication ID `CHADDRRO`; substitute the site's actual dedicated ID at the prompt. An identity collision or any failed CREATE stops the sequence before grants. On a partial run retain CHADDRT, inspect it as DBA and resume only uncompleted grants after confirming ownership. The final role membership grants a read-only scalar trial. Use a separate narrowly scoped migration or ingestion principal for future writes. [CREATE DATABASE](https://www.ibm.com/docs/en/db2/11.5.x?topic=commands-create-database) · [CLI packages](https://www.ibm.com/docs/en/db2/11.5.x?topic=environment-bind-files-package-names) · [Default workload usage](https://www.ibm.com/docs/en/db2/11.5.x?topic=workloads-granting-usage-privilege-workload)

   ```bash
   (
       set -euo pipefail
       unset DB2DBDFT DB2OPTIONS
       [[ ${DB2INSTANCE:?} == "$(id -un)" ]]
       read -rp 'Dedicated ordinary Db2 authorization ID (uppercase): ' probe_id
       [[ $probe_id =~ ^[A-Z][A-Z0-9_]{0,31}$ ]]
       db2 'CREATE DATABASE CHADDRT USING CODESET UTF-8 TERRITORY CH RESTRICTIVE AUTOCONFIGURE APPLY NONE'
       db2 -s -td@ -f /dev/stdin <<SQL
   CONNECT TO CHADDRT@
   BEGIN ATOMIC
       IF CURRENT SERVER <> 'CHADDRT' THEN
           SIGNAL SQLSTATE '75001' SET MESSAGE_TEXT = 'Expected CHADDRT';
       END IF;
   END@
   VALUES CURRENT SERVER@
   CREATE ROLE CHADDR_PROBE@
   GRANT CONNECT ON DATABASE TO ROLE CHADDR_PROBE@
   GRANT USAGE ON WORKLOAD SYSDEFAULTUSERWORKLOAD TO ROLE CHADDR_PROBE@
   GRANT EXECUTE ON PACKAGE NULLID.SYSSTAT TO ROLE CHADDR_PROBE@
   GRANT EXECUTE ON PACKAGE NULLID.SYSSH200 TO ROLE CHADDR_PROBE@
   GRANT EXECUTE ON PACKAGE NULLID.SYSSN200 TO ROLE CHADDR_PROBE@
   GRANT ROLE CHADDR_PROBE TO USER $probe_id@
   CONNECT RESET@
   SQL
   )
   ```

   Expect a new restrictive UTF-8 database, a `CURRENT SERVER` of `CHADDRT`, and successful grants. The configuration advisor is disabled for this creation to avoid instance-wide tuning. If a package is missing or a different package is required by the installed CLI, inspect its diagnostic as DBA and resolve that exact package in CHADDRT. Keep operational credentials separate from this role.

4. **Developer, ordinary workstation shell.** From the project checkout build the locked probe. For a matching x86_64 Rocky 9 client with unixODBC, libcrypt.so.1, and an already approved licensed IBM client installation, copy the probe and its launcher into a new private directory. The example uses the target VM as the client. Use the confirmed client host if the driver is elsewhere. No compiler is needed there.

   ```bash
   (
       set -euo pipefail
       export CARGO_TARGET_DIR="$PWD/target/odbc-probe"
       nix-shell --expr 'import ./research/db2/shell.nix { pkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.x86_64-linux; }' \
           --run 'cargo build --manifest-path research/db2/Cargo.toml --release --locked --example read_only'
       target=bbwuser@192.168.56.101
       ssh_opts=(-o StrictHostKeyChecking=yes -o ForwardAgent=no)
       probe_dir=$(ssh "${ssh_opts[@]}" "$target" 'mktemp -d /tmp/chaddrt-probe.XXXXXXXX')
       [[ $probe_dir =~ ^/tmp/chaddrt-probe\.[[:alnum:]]{8}$ ]]
       scp "${ssh_opts[@]}" "$CARGO_TARGET_DIR/release/examples/read_only" research/db2/chaddrt-client.sh "$target:$probe_dir/"
       printf 'Open a new ordinary client login and cd %s\n' "$probe_dir"
   )
   ```

5. **Test operator, ordinary client login.** In the printed directory, supply the values established by the DBA. Supply the CA or pinned server certificate through the site's authenticated channel. The launcher creates a private disposable unixODBC DSN and IBM driver configuration with TLS and hostname validation. It prompts for the dedicated user's password with echo disabled. The probe reads it from its environment and redacts raw driver diagnostics. A password-based test requires a server authentication policy that supports it. If TLS, the login mechanism, or the native driver dependencies are unavailable, retain the blocker for the DBA. [IBM certificate configuration](https://www.ibm.com/docs/en/db2/11.5.x?topic=ctsinjdc-configuring-tls-using-certificate-file-non-java-client) · [Hostname validation](https://www.ibm.com/docs/en/db2/11.5.x?topic=validation-configuring-db2-clients)

   ```bash
   read -erp 'Absolute IBM clidriver installation directory: ' CHADDR_CLI_ROOT
   read -rp 'Db2 certificate DNS name: ' CHADDR_TLS_HOST
   read -rp 'Existing Db2 TLS port: ' CHADDR_TLS_PORT
   read -erp 'Absolute path to verified public CA/server certificate: ' CHADDR_CA
   read -rp 'Dedicated CHADDRT login: ' SWISSADDRESS_TEST_USER
   export CHADDR_CLI_ROOT CHADDR_TLS_HOST CHADDR_TLS_PORT CHADDR_CA SWISSADDRESS_TEST_USER
   bash ./chaddrt-client.sh ./read_only
   ```

   Expect a valid CHADDRT client configuration followed by `Verified CHADDRT and prepared round trips of bound text, empty string and NULL.` Record the CLI and server versions and exit status. A successful configuration check alone establishes only that the client recognized the settings. The program checks the actual Db2 identity and reuses one prepared statement across all three values. A separate bound query requires server-side `HEX` of `é` to return `C3A9`, catching symmetric conversion errors an echo could hide. Use a UTF-8 client locale. [Db2 HEX](https://www.ibm.com/docs/en/db2/11.5.x?topic=functions-hex)
