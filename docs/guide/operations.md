# Operate a standalone server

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

## Restart and maintenance

Record the active digest. In guest root Bash, restart the API with `systemctl restart swiss-address`. To restart Db2, first wait for writers to finish, then restart `docker-postdata`. Readiness can fail during database startup. Repeat the table checks until they pass and compare the digest. An ordinary rebuild or guest reboot uses the same persistent database volume and private credentials. Follow [startup troubleshooting](troubleshooting.md) if readiness fails to recover.

## Back up, transfer and restore

1. On the guest, reserve an idle window and stop writers. Follow the [offline backup and IBM image check](../../examples/greenfield/README.md#back-up-recover-and-uninstall). Keep the printed 14-digit timestamp. Record the current digest and six migration hashes privately.
2. With the guest's root Bash shell and a trusted off-host backup service, transfer the image and checksum to a new private directory. Set the backup SSH target and an **existing**, access-controlled absolute directory for this backup. Verify the host key independently. The example assumes the remote path contains only letters, digits, slash, dot, underscore or hyphen.

    ```bash
    set -euo pipefail
    read -rp 'IBM backup timestamp: ' stamp
    [[ $stamp =~ ^[0-9]{14}$ ]]
    cd /srv/postdata/backup
    image=POSTDATA.0.db2inst1.DBPART000.$stamp.001
    test -s "$image"
    umask 077
    sha256sum "$image" > "$image.sha256"
    read -rp 'Off-host SSH destination: ' vault
    read -rp 'New private backup directory on that host: ' directory
    [[ $directory =~ ^/[a-zA-Z0-9_./-]+$ ]]
    ssh -o StrictHostKeyChecking=yes "$vault" "test -d '$directory' && test ! -e '$directory/$image'"
    scp -o StrictHostKeyChecking=yes "$image" "$image.sha256" "$vault:$directory/"
    ssh -o StrictHostKeyChecking=yes "$vault" "cd '$directory' && sha256sum -c '$image.sha256'"
    ```

3. For the restore drill, fetch the transferred pair into a **new** guest backup subdirectory. Verify it again and run IBM's image validator on that copy. The filename and timestamp must match the successful backup.

    ```bash
    restored=$(mktemp -d /srv/postdata/backup/drill.XXXXXXXX)
    scp -o StrictHostKeyChecking=yes "$vault:$directory/$image" "$vault:$directory/$image.sha256" "$restored/"
    (cd "$restored" && sha256sum -c "$image.sha256")
    inside=/backup/${restored##*/}
    docker exec postdata chown -R db2inst1:db2iadm1 "$inside"
    docker exec postdata su - db2inst1 -c "db2ckbkp '$inside/$image'"
    ```

4. Follow the [isolated restore procedure](../../examples/greenfield/README.md#back-up-recover-and-uninstall) with the new target alias and empty paths. In its `restore database` command substitute the verified `$inside` directory for `/backup`. Compare all six ledger entries, the published digest and counts against the source. Configure a separate test reader with the restored alias and DSN, using a separate port, and repeat the [API verification](../api.md). Retain the original installation until the restore has been checked.

## Upgrades and retirement

Keep the tested host lockfile, generation, configuration and an independently verified backup. Build before switching. Rehearse schema changes on a restored database. To undo a software-only switch use `nixos-rebuild switch --rollback` in guest root Bash, then recheck the edition and readiness. A generation rollback changes executables and system configuration. Db2 keeps its persistent data and migration ledger. IBM version changes require an IBM-supported upgrade path and a compatible client. [Upgrade and uninstall procedure](../../examples/greenfield/README.md#update-swissaddress-or-db2)
