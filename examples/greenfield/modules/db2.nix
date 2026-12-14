{ ... }:
{
  virtualisation.oci-containers.backend = "docker";
  virtualisation.oci-containers.containers.postdata = {
    image = import ../image.nix;
    pull = "missing";
    log-driver = "local";
    environmentFiles = [ "/var/lib/postdata-private/db2.env" ];
    ports = [ "127.0.0.1:50000:50000" ];
    volumes = [
      "/srv/postdata/database:/database"
      "/srv/postdata/hadr:/hadr"
      "/srv/postdata/backup:/backup"
      "/srv/postdata/incoming:/incoming:ro"
      "/srv/postdata/work:/work"
      "/etc/postdata-tools/owner:/usr/local/sbin/postdata-owner-statistics:ro"
      "/etc/postdata-tools/writer:/usr/local/sbin/postdata-writer-statistics:ro"
      "/nix/store:/nix/store:ro"
      "/etc/postdata-container/identities:/var/custom/10-identities:ro"
      "/var/lib/postdata-private/reader:/run/postdata-reader:ro"
      "/etc/swiss-address/odbc.ini:/etc/odbc.ini:ro"
      "/run/current-system/sw/bin/swiss-address:/usr/local/bin/swiss-address:ro"
    ];
    extraOptions = [
      "--hostname=postdb2"
      "--privileged"
      "--health-cmd=su - db2inst1 -c 'db2gcf -s' | grep -q 'DB2 State : Available'"
      "--health-interval=30s"
      "--health-timeout=10s"
      "--health-start-period=180s"
      "--health-retries=3"
      "--stop-timeout=110"
      "--cpus=4"
      "--memory=6g"
      "--memory-swap=6g"
      "--shm-size=1g"
      "--log-opt=max-size=10m"
      "--log-opt=max-file=3"
    ];
  };
  systemd.services.docker-postdata.unitConfig.ConditionPathExists = [
    "/var/lib/postdata-private/db2.env"
    "/var/lib/postdata-private/reader"
  ];
  systemd.tmpfiles.rules = [
    "d /srv/postdata 0700 root root -"
    "d /srv/postdata/database 0755 root root -"
    "d /srv/postdata/hadr 0700 root root -"
    "d /srv/postdata/backup 0700 - - -"
    "d /srv/postdata/incoming 0750 root 24002 -"
    "d /srv/postdata/work 0700 24002 24002 -"
  ];
  environment.etc."postdata-tools/owner" = {
    source = ./statistics-owner.sh;
    mode = "0555";
  };
  environment.etc."postdata-tools/writer" = {
    source = ./statistics-writer.sh;
    mode = "0555";
  };
  environment.etc."postdata-container/identities" = {
    source = ./identities.sh;
    mode = "0555";
  };
  environment.etc."swiss-address/odbc.ini".text = ''
    [POSTDATA]
    Driver=/opt/ibm/db2/V12.1/lib64/libdb2o.so
    Database=POSTDATA
  '';
}
