# Operator setup

Maintainer runbook for the reference Forgejo runner and test database. For a public installation, start with the [installation and configuration guide](product.md).

For normal application operation, release health, backups and troubleshooting, use the [Rocky service runbook](operations.md). This guide covers CI activation and initial database access.

Start in the active project checkout. The runner and database use separate machines and credentials. Either sequence can be completed first.

- [Forgejo and NixOS](#forgejo-runner) — register the guest, activate the pinned module, verify isolation, start automatic CI, require its status and demonstrate failure and correction on a disposable PR.
- [IBM Db2](#ibm-db2-test-database) — discover the instance, verify the isolated CHADDRT and CHADDR databases, apply migrations and use local OS authentication.

## Forgejo runner

Use Bash. The control workstation needs Git, curl and jq. If jq is missing, enter `nix shell --no-update-lock-file --inputs-from . nixpkgs#jq` from the project checkout. For the external-guest option, the deployment must supply an installed NixOS baseline, its hardware configuration, 2 vCPUs, 6 GiB RAM, a 40 GiB capped disk, its own store and a clean recovery snapshot. The hypervisor/network operator must supply the dedicated interface, default-deny IPv4/IPv6 rules, a guest-reachable Forgejo HTTPS relay and filtered dependency gateway described in the [pilot acceptance tests](proposals/runner.md#hosted-pilot-acceptance). For workstation Forgejo, the [local QEMU option](#local-qemu-on-the-nixos-workstation) needs no external VM or routing changes. The workstation API below is loopback-only. The guest uses the TLS relay.

### 1. Register once on the control workstation — repository administrator

Use the administrator's existing protected curl configuration. Keep the runner token on workstation tmpfs until transferring it at the trusted guest console. Turn off shell tracing. An existing registration can be reused with its own UUID and token. The project credential can currently list runners and jobs, but the branch protection endpoint denied access. The signed-in owner can manage the repository rule without changing credential scopes.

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

If a workstation reboot lost the only copy of the runner token, stop its VM and wait until Forgejo lists it offline. Read its ID and UUID from the runner list above. At the control workstation, retire only that verified, offline project registration. A successful DELETE returns HTTP 204. Then repeat the new-registration POST in step 1, rebuild the VM with the **new UUID**, and use the new registration response at startup.

```bash
read -rp 'Offline pilot ID: ' old_id
read -rp 'Offline pilot UUID: ' old_uuid
[[ $old_id =~ ^[1-9][0-9]*$ ]]
admin "$api/actions/runners/$old_id" | jq -e --arg u "$old_uuid" \
    '.uuid == $u and .name == "swiss-address-pilot" and .status == "offline"'
admin --request DELETE --write-out '%{http_code}\n' "$api/actions/runners/$old_id"
```

### 2. Activate the prepared module — dedicated guest deployment owner and guest root

In the guest deployment flake pin the reviewed project commit in its `swiss-address` Git input and set `inputs.nixpkgs.follows = "swiss-address/nixpkgs";`. Add the following module to the installed guest's existing `nixosConfigurations.swiss-address-runner` modules. Supply the real public origin, its verified public CA, and the returned UUID. For the first build only, substitute 64 zeroes in the digest. Preserve the guest's existing boot, hardware and interface definitions.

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
# The same preflight is a required dependency of the running service.
systemctl start swiss-address-preflight.service
systemctl show swiss-address-preflight -p Result -p ExecMainStatus
```

Expect the current main SHA, `Result=success` and exit 0. The preflight exercises the isolated job UID, private PID namespace, guest Nix daemon's untrusted-client result and absence of the runner token, engine socket and guest credential paths. Check the network denial and approved dependency fetch using the actual gateway. Snapshot the powered-down, credential-free guest and boot it again before provisioning the token.

### 3. Start automatic CI — guest root once per clean boot

Forgejo admits routine jobs from the trusted project owner or writers. Keep write access to that group. Treat workflow edits as executable changes and review them before publishing them from a trusted identity. Keep external fork and AGit submissions subject to Forgejo's approval and avoid assigning standing trust to external authors. Before first activation, check all already eligible runs in the repository Actions page, including stale PRs, and cancel obsolete ones. The worker accepts event metadata only and fetches the actual repository refs itself. [Forgejo PR trust](https://forgejo.org/docs/v15.0/user/actions/security-pull-request/)

At a **dedicated guest root console**, provision the registration token from step 1 on guest tmpfs and start the service. The registration stays outside the checkout, Nix store and baseline image.

```bash
set -euo pipefail
set +x
umask 077
if ! test -d /run/secrets; then install -d -m 0700 /run/secrets; fi
if ! test -f /run/secrets/swiss-address-runner; then
    read -rsp 'Repository runner token: ' pilot_token
    echo
    test -n "$pilot_token"
    printf '%s' "$pilot_token" > /run/secrets/swiss-address-runner
    unset pilot_token
    chmod 0400 /run/secrets/swiss-address-runner
fi
systemctl start swiss-address-preflight.service
systemctl start swiss-address-runner.service
systemctl show swiss-address-runner -p ActiveState -p Result -p ExecMainStatus
```

The preflight makes the digest-pinned container call the real guest worker with a synthetic marker. A failed preflight prevents the runner from fetching a job. The service checks every 30 seconds with one job slot. Before polling, it checks for leftover containers, volumes, active workers and Nix builds. An empty queue is expected exit 2. A runner error or a dirty guest stops polling. Stop it with `systemctl stop swiss-address-runner` before recovery or trust changes. Inspect `journalctl -u swiss-address-runner -u swiss-address-preflight -b`, the rootless engine and `systemd-cgls --unit=nix-daemon.service`. Restore the clean baseline if interruption or cleanup is uncertain.

On the **control workstation**, use the run list to choose the relevant PR run. For the hosted drill and acceptance record these variables and check the actual event against the reviewed head and base. This audits an automatic run.

```bash
admin "$api/actions/runners" | jq 'map({id,name,labels,status})'
admin "$api/actions/runs?limit=50" | jq -r '.workflow_runs[] | [.id,.html_url,.commit_sha,.status] | @tsv'
read -rp 'PR number: ' pr
read -rp 'API run ID: ' run
read -rp 'Full reviewed head SHA: ' reviewed_head
read -rp 'Full reviewed base SHA: ' reviewed_main
run_index=$(admin "$api/actions/runs/$run" | jq -er '.index_in_repo')
admin "$api/actions/runs/$run" | jq -e --arg h "$reviewed_head" --arg b "$reviewed_main" \
    --argjson p "$pr" '.event == "pull_request" and .workflow_id == "quality.yaml" and
    .commit_sha == $h and (.event_payload | fromjson | .number == $p and
    .pull_request.base.sha == $b and .pull_request.head.sha == $h)'
```

Check the run log shows `Checking <base>..<head>`, the actual status and diagnostics. The repository runner should advertise only `swissaddress-nix-x86_64`. Use a current PR for hosted acceptance if the original candidate has already merged.

### Local QEMU on the NixOS workstation

For a project-only pilot using the workstation's loopback Forgejo, the [QEMU VM](../infra/runner/local-vm.nix) and [nginx configuration](../infra/runner/relay.conf) provide an alternative to provisioning an external guest and dependency gateway in steps 2–3. Complete repository registration in step 1. Use the following commands as the **ordinary workstation user**. They need a running user systemd manager. All guest and proxy settings apply only to this project.

The guest has its own store image, a capped 16 GiB writable disk and zero shared filesystems. Static networking has no default route. QEMU restricted networking exposes a single guest port through a fixed `socat` forward to a loopback TLS listener. The listener permits anonymous Git reads for SwissAddress and the stock runner RPCs. Builds use locally realized locked inputs. Refresh the seed manifest and VM when a dependency changes.

```bash
set -euo pipefail
set +x
umask 077
cfg="${XDG_CONFIG_HOME:-$HOME/.config}/swiss-address-runner"
state="${XDG_STATE_HOME:-$HOME/.local/state}/swiss-address-runner"
run_dir="$XDG_RUNTIME_DIR/swiss-address-runner"
install -d -m 0700 "$cfg" "$state" "$run_dir"
test "$(findmnt -nro FSTYPE -T "$run_dir")" = tmpfs
# Once per deployment. Keep the key local and the registered UUID in the project configuration.
if ! test -e "$cfg/issuer.pem" && ! test -e "$cfg/key.pem"; then
    openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
        -subj /CN=forgejo.swiss-address.invalid -addext subjectAltName=DNS:forgejo.swiss-address.invalid \
        -keyout "$cfg/key.pem" -out "$cfg/issuer.pem"
fi
read -rp 'Registered repository runner UUID: ' uuid
printf '%s\n' "$uuid" > "$cfg/uuid"
# Run the locked checks on the local revisions first. Include any pending PR revision to be tested.
python3 -B infra/runner/seed.py origin/main HEAD > "$state/inputs.json"
args=(--impure --file infra/runner/local-vm.nix --argstr runnerUuid "$uuid"
      --arg publicCaFile "$cfg/issuer.pem" --arg seedManifest "$state/inputs.json"
      --arg softwareEmulation true)
image=$(nix build --no-link --print-out-paths "${args[@]}" image)
digest=$(nix shell --no-update-lock-file --inputs-from . nixpkgs#skopeo -c \
    skopeo --tmpdir "$state" inspect --format '{{.Digest}}' docker-archive:"$image")
nix build --out-link "$state/vm" "${args[@]}" --argstr launcherDigest "$digest" vm
nix build --no-update-lock-file --inputs-from . --out-link "$state/nginx" nixpkgs#nginx
install -m 0600 infra/runner/relay.conf "$cfg/relay.conf"
```

For each clean start, provision the registration token into tmpfs. Stop any earlier instance of the same registration before starting this pair. Use the existing registration response in step 1 or enter its token at the hidden prompt. Keep its trusted original in the operator's existing secret store. The only secret passed on the QEMU command line is a file **path**. The guest kernel restricts the firmware data to guest root, which places the token on guest tmpfs before activation.

```bash
install -m 0600 "$cfg/issuer.pem" "$cfg/key.pem" "$cfg/relay.conf" "$run_dir/"
if [[ -n ${session_dir:-} && -s ${session_dir:-}/registration.json ]]; then
    jq -jer '.token | select(type == "string" and length > 0)' "$session_dir/registration.json" > "$run_dir/token"
else
    read -rsp 'Repository runner token: ' runner_token
    echo
    test -n "$runner_token"
    printf '%s' "$runner_token" > "$run_dir/token"
    unset runner_token
fi
"$state/nginx/bin/nginx" -t -p "$run_dir/" -c relay.conf -e "$run_dir/error.log"
systemd-run --user --collect --unit=swiss-address-relay \
    "$state/nginx/bin/nginx" -p "$run_dir/" -c relay.conf -e "$run_dir/error.log" -g 'daemon off;'
systemd-run --user --collect --unit=swiss-address-vm \
    --property="WorkingDirectory=$state" --property=CPUQuota=200% --property=MemoryMax=9G \
    --setenv="QEMU_OPTS=-fw_cfg name=opt/swiss-address-token,file=$run_dir/token" \
    "$state/vm/bin/run-swiss-address-runner-vm"
systemctl --user status swiss-address-vm swiss-address-relay --no-pager
```

Expect an online repository runner with its sole project label, then check the hosted SHA using step 3. For shutdown, wait for the active run to finish and use `systemctl --user stop swiss-address-vm swiss-address-relay`. The configuration, capped VM disk and Nix GC roots survive reboot. The two transient services and tmpfs credentials last for the user-manager session. Repeat the clean-start block after reboot. Inspect the previous guest before resuming after an unclean shutdown. A VM without access to KVM can use the software-emulation setting shown above.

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

Find the automatic run and use the workstation audit in step 3 with its API ID and `reviewed_head="$bad"`. After the job finishes run the assertions below. In the English PR merge panel, as an administrator or another normally merge-authorized user, verify **Some required checks were not successful** and that immediate merge is unavailable. In the same PR page console, `[...document.scripts].some(s => /['"]canMergeNow['"]:\s*false/.test(s.textContent))` checks the server-rendered immediate-merge decision in 15.0.7. Expect true on the failing revision. Capture that evidence with the failing test log, PR, run, context, head and unchanged target SHA. A pending check, a conflict or an absent permission cannot demonstrate this gate.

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

Audit the automatic corrected run using its API ID and `reviewed_head="$good"`. After `assert_status "$good" success`, confirm the failed-check reason has cleared on the same PR and the immediate-merge decision is true when all other requirements pass, record the successful run and close the drill PR unmerged with `admin --request PATCH --json '{"state":"closed"}' "$api/pulls/$pr" > /dev/null`. Keep protection active. Record cancellation, clean restore and resource evidence separately in #9. A single green job satisfies only the hosted quality test.

For an actual integration, audit the separate main push run at its published SHA and preceding main SHA using the recorded push event and run log. Finish #11 only after its clean-clone and hosted acceptance criteria are met.

## IBM Db2 test database

The project runs on Rocky 9.8 with Db2 LUW 12.1.5.0, instance `db2inst1`. CHADDRT is the test database and CHADDR serves the deployed application. Connections on this VM use IBM's 64-bit ODBC driver `libdb2o.so` through unixODBC 2.3.12, a project-local DSN and local OS authentication. This installation needs no Db2 network password or listener change. The distinct Unix identities are `chaddrm` for migrations, `chaddrw` for import and `chaddrr` for reads. The same roles and database checks apply after a restart.

For a fresh installation, stage the reviewed provisioning and migration scripts directly from the checkout and provision both project databases first. Then run `bash deploy/install.sh` on the workstation. The installer needs the reader identity and a connectable CHADDR database for its health check. On an existing deployment, the following commands verify the target and migrations. [Initial database commands](../db/README.md#apply-a-reviewed-release) · [Service operations](operations.md)

```bash
ssh -o StrictHostKeyChecking=yes -o ForwardAgent=no swiss-address-vm-admin
sudo -iu db2inst1 db2level
sudo -u chaddrm env DB2INSTANCE=db2inst1 ODBCSYSINI=/etc/swiss-address ODBCINI=/etc/swiss-address/odbc.ini LD_LIBRARY_PATH=/opt/ibm/db2/V12.1/lib64 /opt/swiss-address/current/bin/swiss-address migrate CHADDRT
sudo -u chaddrm env DB2INSTANCE=db2inst1 ODBCSYSINI=/etc/swiss-address ODBCINI=/etc/swiss-address/odbc.ini LD_LIBRARY_PATH=/opt/ibm/db2/V12.1/lib64 /opt/swiss-address/current/bin/swiss-address migrate CHADDR
sudo systemctl is-active swiss-address.service
curl --fail --silent --show-error http://127.0.0.1:8786/api/v1/edition
```

Each applied migration must report its verified checksum. A populated production service returns its edition SHA-256, effective date, edition code and record count. Use the [import and recovery procedure](../ingest/README.md) for a new edition. The [README](../README.md) gives browser and API access from the workstation.
