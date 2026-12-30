# Monitor and recover a standalone Db2 server

<span id="operate-a-standalone-server"></span>

Use these procedures for the [dedicated NixOS guest](../../examples/greenfield/README.md). For a shared Rocky instance use the [native backup procedure](rocky-vm.md#backup-restore-and-updates).

Run these checks in guest Bash. Service inspection is read-only. Use a root shell for Docker, systemd changes and private files. The examples assume the standalone configuration, an initialized client and its dedicated POSTDATA instance.

| Check | Command | Healthy result |
| --- | --- | --- |
| Process | `systemctl is-active swiss-address docker-postdata` | Both active |
| Listener | `ss -lnt` | API on configured address, Db2 on loopback |
| Liveness | `curl -fsS http://127.0.0.1:8786/api/v1/live` | JSON with live true in loopback mode |
| Database readiness | `swiss-address health` | Connection and schema checks succeed |
| Publication | `swiss-address edition` | Expected effective date and archive digest |
| Diagnostics | `journalctl -b -u docker-postdata -u postdata-client-registry -u swiss-address --no-pager` | Startup completion and no repeated service failures |
| Capacity | `df -h /srv/postdata /var/lib/docker /nix/store` and `docker stats --no-stream postdata` | Free space for the next operation and memory below the container limit |

The candidate also provides explicit maintenance units, digest-pinned import scheduling and an optional offline backup timer. [Database administration](database-administration.md)

## Backup and restore

Choose the workflow that matches your backup **before** creating a restore target. Both require downtime for an offline backup and storage authorized for the licensed data.

| Backup | Restore target | Procedure |
| --- | --- | --- |
| Complete `set.XXXXXXXX` with `VERIFIED`, image, snapshot and checksums | Empty isolated instance, new POSTDR | [Backup and restore units](database-administration.md#offline-backup-and-isolated-restore) |
| Manual IBM image and checksum | Existing isolated test guest, new POSTDR beside POSTDATA | [Transfer and verify](#back-up-transfer-and-restore) below |
| Manual IBM image for an application upgrade | Empty rehearsal guest, new POSTDATA | [Rehearse the upgrade](../../examples/greenfield/README.md#rehearse-a-software-upgrade-on-a-separate-guest) |

```mermaid
flowchart TD
    accTitle: Protect the backup
    accDescr: Pause project readers and writers. Check the offline backup with db2ckbkp and checksums before protecting a copy off host.
    Fence[Pause project access] --> Backup[Offline Db2 backup]
    Backup --> Check[Check backup image]
    Check --> Protect[Protect off-host copy]
```

```mermaid
flowchart TD
    accTitle: Prove the restore
    accDescr: Use an empty, isolated target. Compare the ledger, privileges, selection and fields, then run an authenticated lookup and measure recovery time.
    Restore[Restore to empty target] --> Compare[Compare restored state]
    Compare --> Lookup[Test reader lookup]
    Lookup --> Time[Record recovery time]
```

A physical backup preserves history, generations and verification records. Reimporting an archive can reconstruct addresses but creates different administrative history. Discard old activation plans after restoration. A site establishes its recovery time and recovery point with its own storage and operators. [Restore checks](operations.md#verify-a-restored-database-through-an-isolated-reader)

## Restart and maintenance

1. Record the active digest with `swiss-address edition`.
2. In guest root Bash restart the API with `systemctl restart swiss-address`. For a Db2 restart, first wait for writers to finish, then run `systemctl restart docker-postdata`. Readiness can fail during database startup.
3. Repeat the checks above and compare the digest. For a site with remote TLS clients, [verify the server transport](db2-client.md#verify-tls-on-the-server) after recreation before admitting traffic.

**Search returns 503 during cutover.** Db2 can hold the publication row while validating the edition. A read can time out even if the write succeeds. Check the selection in a fresh session. Never replay an import based on a read timeout. [Measured availability limits](../api.md#search-during-publication)

An ordinary rebuild or guest reboot uses the same persistent database volume and private credentials. Follow [startup troubleshooting](troubleshooting.md) if readiness fails to recover.

## Back up, transfer and restore

1. On the guest, reserve an idle window and stop writers. Follow the [offline backup and IBM image check](../../examples/greenfield/README.md#take-a-manual-offline-backup). Keep the printed 14-digit timestamp. Record the current digest and the complete set of migration hashes privately.
2. Export a copy for an authorized backup operator. In **guest root Bash**, enter the existing non-root SSH account and the timestamp from Db2. The account must be authorized to hold the complete licensed database. Use a dedicated, private primary group for this account. Keep the export directory under root control. Check the group has no other users before continuing.

    ```bash
    set -euo pipefail
    umask 077
    read -rp 'Backup operator login on this guest: ' operator
    test "$(id -u -- "$operator")" -ne 0
    group=$(id -g -- "$operator")
    test "$group" -ne 0
    home_dir=$(getent passwd "$operator" | cut -d: -f6)
    [[ $home_dir == /* && -d $home_dir ]]
    read -rp 'IBM backup timestamp: ' stamp
    [[ $stamp =~ ^[0-9]{14}$ ]]
    image=POSTDATA.0.db2inst1.DBPART000.$stamp.001
    original="/srv/postdata/backup/$image"
    test -s "$original"
    exchange=$(mktemp -d /var/tmp/swiss-export.XXXXXXXX)
    install -m 0440 -o root -g "$group" "$original" "$exchange/$image"
    cmp "$original" "$exchange/$image"
    chgrp "$group" "$exchange"
    chmod 0750 "$exchange"
    printf 'Export directory: %s\n' "$exchange"
    sha256sum "$original"
    ```

    Retain the original SHA-256 independently in the protected backup record. Pass it and the export path to the operator over a trusted channel. Keep the original image unchanged during the drill.

3. In **workstation Bash** as the backup operator, verify the SSH host key. Use an encrypted, access-controlled backup volume with enough free space on a separate system or independent medium.

    ```bash
    set -euo pipefail
    umask 077
    read -rp 'Verified guest SSH login: ' guest
    read -rp 'IBM backup timestamp: ' stamp
    [[ $stamp =~ ^[0-9]{14}$ ]]
    read -rp 'Export directory: ' exchange
    [[ $exchange =~ ^/var/tmp/swiss-export[.][[:alnum:]]{8}$ ]]
    read -rp 'Trusted original SHA-256: ' digest
    [[ $digest =~ ^[0-9a-f]{64}$ ]]
    read -rp 'Existing secured backup volume directory: ' vault
    test -d "$vault"
    image=POSTDATA.0.db2inst1.DBPART000.$stamp.001
    mkdir -- "$vault/$stamp"
    cd -- "$vault/$stamp"
    scp -o StrictHostKeyChecking=yes "$guest:$exchange/$image" .
    printf '%s  %s\n' "$digest" "$image" | sha256sum --check --strict -
    ```

    Require `OK`. For the drill, send a copy back as the same operator.

    ```bash
    ssh -o StrictHostKeyChecking=yes "$guest" "umask 077; mkdir swiss-return-$stamp"
    scp -o StrictHostKeyChecking=yes "$image" "$guest:swiss-return-$stamp/"
    ```

    In the **original guest root Bash** session, read the returned image as the unprivileged operator. Compare the private copy byte for byte with the original before handing it to Db2.

    ```bash
    returned="$home_dir/swiss-return-$stamp"
    restored=$(mktemp -d /srv/postdata/backup/drill.XXXXXXXX)
    sudo -u "$operator" -- cat -- "$returned/$image" > "$restored/$image"
    chmod 0400 "$restored/$image"
    cmp "$original" "$restored/$image"
    inside=/backup/${restored##*/}
    docker exec postdata chown db2inst1:db2iadm1 "$inside" "$inside/$image"
    docker exec postdata su - db2inst1 -c "db2ckbkp '$inside/$image'"
    ```

    Stop on any mismatch or image check failure. After successful transfer, remove only this temporary export with `unlink "$exchange/$image" && rmdir "$exchange"`. Retain the verified vault copy and the private recovery image.

4. Follow the [same-guest restore procedure](../../examples/greenfield/README.md#restore-a-second-database-on-the-same-guest) with the new target alias and empty paths. In its `restore database` command substitute the verified `$inside` directory for `/backup`. Compare all expected ledger entries, the published digest and counts against the source. Use the isolated reader procedure below to repeat [API verification](../api.md). Retain the original installation until the restore has been checked.

## Verify a restored database through an isolated reader

These checks require **POSTDATA and POSTDR in the same instance**. Enter root Bash on the standalone guest after the manual restore. Keep the normal POSTDATA service on its existing port. The restored database contains the same reader grants and uses the same instance identities. Keep both databases under a maintenance fence during verification.

1. Record the source and restored ledgers, active edition and nine view counts. The two files must match. Keep diagnostics in a private directory.

    ```bash
    set -euo pipefail
    umask 077
    evidence=$(mktemp -d)
    for db in POSTDATA POSTDR; do
        {
            echo "connect to $db;"
            echo "select version,sha256,applied_at from chaddr.schema_migration order by version;"
            echo "select a.archive_sha256,a.expected_rows from chaddr.attempt a join chaddr.publication p on p.edition_id=a.attempt_id;"
            for n in 00 01 02 03 04 05 06 07 08; do
                echo "select '$n',count_big(*) from chaddr.v$n;"
            done
        } | docker exec -i postdata su - db2inst1 -c 'db2 -xts' > "$evidence/$db"
    done
    diff -u <(sed '/Database Connection Information/,/Local database alias/d' "$evidence/POSTDATA") \
            <(sed '/Database Connection Information/,/Local database alias/d' "$evidence/POSTDR")
    ```

2. Reserve an unused loopback port and a fresh runtime directory for the test DSN. These files contain public connection settings. The test service reads the existing reader password using a systemd credential.

    ```bash
    test -z "$(ss -H -ltn 'sport = :18787')"
    cfg=$(mktemp -d /run/swiss-address-restore.XXXXXXXX)
    chmod 0755 "$cfg"
    cat > "$cfg/odbc.ini" <<'INI'
    [POSTDR]
    Driver=/opt/ibm/db2/V12.1/lib64/libdb2o.so
    Database=POSTDR
    INI
    cat > "$cfg/db2cli.ini" <<'INI'
    [POSTDR]
    Database=POSTDR
    Hostname=127.0.0.1
    Port=50000
    Protocol=TCPIP
    INI
    cat > "$cfg/db2dsdriver.cfg" <<'XML'
    <configuration>
        <dsncollection><dsn alias="POSTDR" name="POSTDR" host="127.0.0.1" port="50000"/></dsncollection>
        <databases><database name="POSTDR" host="127.0.0.1" port="50000"/></databases>
    </configuration>
    XML
    chmod 0644 "$cfg"/{odbc.ini,db2cli.ini,db2dsdriver.cfg}
    libs=$(cat /etc/postdata-tools/client-libraries)
    test -n "$libs"
    systemd-run --unit=swiss-address-restore --collect \
        -p User=swiss-address -p Group=swiss-address -p NoNewPrivileges=yes \
        -p LoadCredential=db-password:/var/lib/postdata-private/reader \
        -E SWISS_ADDRESS_PASSWORD_FILE=/run/credentials/swiss-address-restore.service/db-password \
        -E SWISS_ADDRESS_DATABASE=POSTDR -E SWISS_ADDRESS_DSN=POSTDR \
        -E DB2INSTANCE=db2cli -E DB2CODEPAGE=1208 -E LD_LIBRARY_PATH="$libs" \
        -E ODBCSYSINI="$cfg" -E ODBCINI="$cfg/odbc.ini" -E DB2CLIINIPATH="$cfg" \
        -E DB2DSDRIVER_CFG_PATH="$cfg/db2dsdriver.cfg" \
        /run/current-system/sw/bin/swiss-address serve --listen 127.0.0.1:18787
    ```

3. In the same shell compare edition IDs, check readiness and run a lookup on the restore. For direct private mode set the source endpoint to the configured private URL. The restored API should return the same edition and query results as the source. Stop the temporary service after verification. Keep both databases and backup images.

    ```bash
    source_url=${SWISS_ADDRESS_API_URL:-http://127.0.0.1:8786/api/v1}
    restored_url=http://127.0.0.1:18787/api/v1
    set -euo pipefail
    swiss-address health --url "$source_url" > "$evidence/source-health.json"
    swiss-address health --url "$restored_url" > "$evidence/restored-health.json"
    for side in source restored; do
        jq -e '.ready == true and .published == true' "$evidence/$side-health.json" >/dev/null
    done
    swiss-address edition --url "$source_url" > "$evidence/source-edition.json"
    swiss-address edition --url "$restored_url" > "$evidence/restored-edition.json"
    source_id=$(jq -er '.id | select(type == "string" and test("^[0-9a-f]{64}$"))' "$evidence/source-edition.json")
    restored_id=$(jq -er '.id | select(type == "string" and test("^[0-9a-f]{64}$"))' "$evidence/restored-edition.json")
    test "$source_id" = "$restored_id"
    read -rp 'Postcode with a known address in the source edition: ' postcode
    [[ $postcode =~ ^[0-9]{4}$ ]]
    swiss-address search --url "$source_url" --postcode "$postcode" > "$evidence/source-search.json"
    swiss-address search --url "$restored_url" --postcode "$postcode" > "$evidence/restored-search.json"
    for side in source restored; do
        jq -e --arg id "$source_id" '.edition.id == $id and (.addresses | type == "array" and length > 0)' \
            "$evidence/$side-search.json" >/dev/null
    done
    cmp -- "$evidence/source-search.json" "$evidence/restored-search.json"
    systemctl stop swiss-address-restore
    ```

If a comparison fails, keep the private evidence and inspect `journalctl -u swiss-address-restore`, the runtime DSN files and the POSTDR catalogue. Check the source API separately. In guest root Bash, run `systemctl stop swiss-address-restore` and verify `ss -H -ltn 'sport = :18787'` returns no listener before retrying setup. The ordinary POSTDATA service stays on its configured port.

## Upgrades and retirement

Keep the tested host lockfile, generation, configuration and an independently verified backup. Build before switching. Rehearse schema changes on a restored database. IBM version changes require an IBM-supported upgrade path and a compatible client. [Upgrade and uninstall procedure](../../examples/greenfield/README.md#update-swissaddress-or-db2)

!!! warning "Check schema compatibility before rolling back"
    [Compare the binary and migration ledger](database-administration.md#check-binary-compatibility). If the previous binary cannot read the current ledger, keep the matching software in place and plan a separate restore. Account for writes since the backup.

To undo the last software or configuration switch on the standalone example, run the following in **guest root Bash**. Use the guest console when a generation changes its IP or SSH settings. Check that the preceding generation is the one you intend to restore. The public flake output is named `postdata` even on a guest with another hostname.

```bash
readlink -f /nix/var/nix/profiles/system
nix-env --list-generations -p /nix/var/nix/profiles/system
nixos-rebuild switch --rollback --flake path:/etc/nixos#postdata
readlink -f /run/current-system
systemctl is-active swiss-address docker-postdata
```

Verify the previous network settings, obtain a fresh SSH session and repeat readiness and edition checks using that generation's endpoint. A generation rollback selects earlier software and system configuration. Db2 retains its persistent data and migration ledger. Restore the corresponding host configuration files and lockfile from your saved copy before the next ordinary rebuild.
