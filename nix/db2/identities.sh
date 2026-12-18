#!/bin/bash
set -euo pipefail
for pair in chaddrm:24001 chaddrw:24002 chaddrr:24003 chaddrv:24004; do
    account=${pair%:*}
    number=${pair#*:}
    if ! getent passwd "$account" >/dev/null; then
        groupadd -g "$number" "$account"
        useradd -m -u "$number" -g "$account" -s /bin/bash "$account"
    fi
    test "$(id -u "$account")" = "$number"
    test "$(id -G "$account")" = "$number"
done
{ printf 'chaddrr:'; cat /run/postdata-reader; } | chpasswd
install -d -m 0700 -o db2inst1 -g db2iadm1 /backup
command -v sudo >/dev/null
printf '%s\n' 'chaddrw ALL=(chaddrm) NOPASSWD: /usr/local/sbin/postdata-owner-statistics ""' \
    'chaddrw ALL=(chaddrv) NOPASSWD: NOSETENV: /usr/local/sbin/postdata-verifier ""' > /etc/sudoers.d/postdata-statistics
chmod 0440 /etc/sudoers.d/postdata-statistics
visudo -cf /etc/sudoers.d/postdata-statistics
# Only the schema owner, writer group and instance administrator run managed maintenance.
install -d -m 0550 -o chaddrm -g chaddrw /run/postdata-maintenance
touch /run/postdata-identities-ready
