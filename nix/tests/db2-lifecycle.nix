{
  self,
  pkgs,
  useKvm ? false,
}:
let
  # Use an explicitly injected test profile image in this VM only. The public
  # module's manifest allowlist is exercised separately against the real digest.
  tag = "postdata-lifecycle-fixture:v1";
  inherit
    (import ../db2/admin-runtime.nix {
      inherit pkgs;
      product = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
    })
    withMaintenanceLock
    ;
  fixture = pkgs.runCommand "db2-lifecycle-fixture-root" { } ''
    mkdir -p "$out"/{bin,etc,home/chaddrr,run,tmp,usr/local/sbin}
    echo 'chaddrr:x:24003:24003:fixture:/home/chaddrr:/bin/sh' > "$out/etc/passwd"
    echo 'chaddrr:x:24003:' > "$out/etc/group"
    cp ${pkgs.pkgsStatic.busybox}/bin/busybox "$out/bin/"
    for cmd in sh grep test mkdir touch sleep chown chmod; do ln -s busybox "$out/bin/$cmd"; done
    cat > "$out/bin/start" <<'SH'
    #!/bin/sh
    set -eu
    mkdir -p /database/data /database/config/db2inst1/sqllib
    echo fixture >/database/config/db2inst1/sqllib/db2systm
    echo fixture >/database/config/db2inst1/sqllib/db2nodes.cfg
    test -s /run/postdata-reader && test -n "$DB2INST1_PASSWORD"
    mkdir -p /run/postdata-maintenance
    chown 24001:24002 /run/postdata-maintenance
    chmod 0550 /run/postdata-maintenance
    touch /run/postdata-identities-ready
    trap 'exit 0' TERM
    /bin/sleep 86400 &
    wait "$!"
    SH
    cat > "$out/bin/su" <<'SH'
    #!/bin/sh
    test ! -e /database/unhealthy && echo 'DB2 State : Available'
    SH
    chmod +x "$out/bin/start" "$out/bin/su"
  '';
  archive = pkgs.dockerTools.buildImage {
    name = "postdata-lifecycle-fixture";
    tag = "v1";
    copyToRoot = fixture;
    config = {
      Cmd = [ "/bin/start" ];
      Env = [ "PATH=/bin" ];
    };
  };
in
pkgs.testers.runNixOSTest {
  name = "swiss-address-db2-lifecycle";
  globalTimeout = 1100;
  requiredFeatures.kvm = useKvm;
  nodes.machine = { lib, ... }: {
    imports = [
      (import ../modules/db2.nix {
        inherit self;
        profileImage = tag;
      })
    ];
    networking.useDHCP = false;
    # Inject one engine failure separately from the TCG cold-boot timings.
    systemd.services.docker.preStart = lib.mkBefore ''
      if [[ -e /run/test-fail-next-engine ]]; then
        rm /run/test-fail-next-engine
        exit 1
      fi
    '';
    virtualisation = {
      vlans = lib.mkForce [ ];
      qemu.networkingOptions = lib.mkOverride 40 [ "-nic none" ];
      cores = lib.mkDefault (if useKvm then 1 else 2);
      qemu.options = [ "-machine accel=${if useKvm then "kvm" else "tcg"}" ];
      memorySize = 1536;
    };
    services.swiss-address-db2 = {
      enable = true;
      acceptLicense = true; # Local synthetic image.
      credentials = {
        environmentFile = "/var/lib/fixture-secrets/db2.env";
        readerPasswordFile = "/var/lib/fixture-secrets/reader";
      };
      resources = {
        cpus = 1;
        memoryMiB = 256;
        shmMiB = 64;
      };
      health = {
        intervalSec = 2;
        timeoutSec = 3;
        startPeriodSec = 0;
        retries = 2;
      };
      startupTimeoutSec = 600;
    };
  };
  testScript = ''
    machine.start(allow_reboot=True)
    machine.wait_for_unit("multi-user.target")
    machine.succeed("systemctl is-enabled docker-postdata; test ! -e /srv/postdata/database")
    assert "Missing storage directory" in machine.fail("postdata-instance initialize 2>&1")
    machine.succeed("postdata-instance prepare-storage")
    machine.succeed("mount -t tmpfs tmpfs /srv/postdata/database")
    assert "Expected storage mount" in machine.fail("postdata-instance initialize 2>&1")
    machine.succeed("umount /srv/postdata/database")
    assert "Db2 credential" in machine.fail("postdata-instance initialize 2>&1")
    machine.succeed("""umask 077
      install -d -m 0700 /var/lib/fixture-secrets
      cd /var/lib/fixture-secrets
      cat /proc/sys/kernel/random/uuid > reader
      cat /proc/sys/kernel/random/uuid > instance
      { printf 'DB2INST1_PASSWORD='; cat instance; printf '%s\\n' LICENSE=accept DB2INSTANCE=db2inst1 DBNAME= TO_CREATE_SAMPLEDB=false REPODB=false PERSISTENT_HOME=true BLU=false UPDATEAVAIL=NO; } > db2.env
    """)
    machine.succeed("chmod 0644 /var/lib/fixture-secrets/reader")
    assert "insufficiently protected" in machine.fail("postdata-instance initialize 2>&1")
    machine.succeed("chmod 0600 /var/lib/fixture-secrets/reader; cp -p /var/lib/fixture-secrets/db2.env /run/valid-bootstrap; echo DBNAME=unexpected >> /var/lib/fixture-secrets/db2.env")
    assert "Invalid bootstrap environment" in machine.fail("postdata-instance initialize 2>&1")
    machine.succeed("mv -T /run/valid-bootstrap /var/lib/fixture-secrets/db2.env")
    assert "Preload the exact" in machine.fail("postdata-instance initialize 2>&1")
    machine.succeed("test ! -e /var/lib/swiss-address-db2/pending; docker load -i ${archive}")
    machine.succeed("touch /srv/postdata/database/retain")
    assert "requires empty" in machine.fail("postdata-instance initialize 2>&1")
    assert "incomplete persistent" in machine.fail("postdata-instance adopt 2>&1")
    machine.succeed("test -e /srv/postdata/database/retain && mv /srv/postdata/database/retain /run/retain")
    machine.succeed("docker create --pull never --name other --mount type=bind,src=/srv/postdata/database,dst=/other ${tag}")
    assert "references the instance storage" in machine.fail("postdata-instance initialize 2>&1")
    machine.succeed("docker rm other; postdata-instance initialize; test -s /var/lib/swiss-address-db2/ready")
    machine.succeed("touch /srv/postdata/database/data/sentinel; systemctl restart docker-postdata; test -e /srv/postdata/database/data/sentinel")
    machine.fail("postdata-instance initialize")
    machine.fail("flock -n /srv/postdata/database true")
    # An older container lacks this directory. Admission must leave the missing path alone.
    machine.succeed("docker exec postdata /bin/sh -ec '/bin/busybox mv /run/postdata-maintenance /run/saved-lock; if ${withMaintenanceLock} /bin/sh -c true; then exit 1; fi; test ! -e /run/postdata-maintenance; /bin/busybox mv /run/saved-lock /run/postdata-maintenance'")
    # A live in-container worker still owns its lock after the exec client has left.
    machine.succeed("docker exec --user 24002:24002 postdata ${withMaintenanceLock} /bin/sh -c true")
    machine.fail("docker exec --user chaddrr postdata ${withMaintenanceLock} /bin/sh -c true")
    machine.succeed("docker exec -d postdata ${withMaintenanceLock} /bin/sh -c 'touch /tmp/holding; i=0; while test ! -e /tmp/done && test $i -lt 90; do sleep 1; i=$((i+1)); done'")
    machine.wait_until_succeeds("docker exec postdata test -e /tmp/holding", timeout=30)
    machine.succeed("rc=0; docker exec postdata ${withMaintenanceLock} /bin/sh -c true || rc=$?; test $rc = 75")
    machine.succeed("docker exec postdata touch /tmp/done")
    machine.wait_until_succeeds("docker exec postdata ${withMaintenanceLock} /bin/sh -c true", timeout=30)
    machine.succeed("test ! -e /run/swiss-address-db2/bootstrap.env")
    machine.succeed("postdata-role chaddrr swiss-address --version | grep -i swiss-address")
    machine.succeed("docker port postdata 50000/tcp | grep -Fx 127.0.0.1:50000")
    machine.succeed("""journalctl -b -u docker-postdata >/run/unit-log
      systemctl cat docker-postdata >/run/unit-conf
      pid=$(systemctl show --value -p MainPID docker-postdata)
      status=0
      grep -Fa -f /var/lib/fixture-secrets/reader -f /var/lib/fixture-secrets/instance /run/unit-{log,conf} /proc/$pid/{cmdline,environ} >/dev/null || status=$?
      test "$status" = 1""")
    machine.succeed("systemctl stop docker-postdata; mv /srv/postdata/database /srv/postdata/saved; mkdir -m 0755 /srv/postdata/database")
    machine.fail("systemctl start docker-postdata", timeout=90)
    machine.succeed("journalctl -b -u docker-postdata | grep -F 'incomplete persistent db2inst1 profile'")
    machine.succeed("rmdir /srv/postdata/database; mv /srv/postdata/saved /srv/postdata/database; touch /srv/postdata/database/unhealthy")
    machine.fail("systemctl start docker-postdata")
    machine.succeed("""set -eu
      test ! -e /run/swiss-address-db2/reader && test ! -e /run/swiss-address-db2/bootstrap.env
      journalctl -b -u docker-postdata >/run/failed-unit-log || exit 1
      rc=0
      grep -Fa -f /var/lib/fixture-secrets/reader -f /var/lib/fixture-secrets/instance /run/failed-unit-log >/dev/null || rc=$?
      test "$rc" = 1""")
    machine.succeed("rm /srv/postdata/database/unhealthy; test -e /srv/postdata/database/data/sentinel")
    machine.succeed("mv /var/lib/swiss-address-db2/ready /run/original-receipt; touch /var/lib/swiss-address-db2/pending")
    machine.fail("postdata-instance initialize")
    machine.fail("postdata-instance adopt")
    machine.succeed("systemctl start docker-postdata; test ! -e /run/swiss-address-db2/container-id; mv /var/lib/swiss-address-db2/pending /run/reconciled-pending")
    machine.succeed("postdata-instance adopt; test -e /srv/postdata/database/data/sentinel")
    machine.fail("touch /run/test-fail-next-engine && systemctl restart docker")
    machine.wait_until_succeeds("test ! -e /run/test-fail-next-engine && systemctl is-active --quiet docker && systemctl is-active --quiet docker-postdata", timeout=600)
    first_boot = machine.succeed("cat /proc/sys/kernel/random/boot_id").strip()
    machine.reboot()
    machine.wait_until_succeeds("systemctl is-active --quiet docker", timeout=600)
    machine.wait_for_unit("docker-postdata.service")
    assert machine.succeed("cat /proc/sys/kernel/random/boot_id").strip() != first_boot
    machine.succeed("test -e /srv/postdata/database/data/sentinel; test -s /var/lib/swiss-address-db2/ready; docker exec postdata test -f /run/postdata-identities-ready")
  '';
}
