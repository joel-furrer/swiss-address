pkgs:
(pkgs.formats.ini { }).generate "postdata.ini" {
  POSTDATA = {
    Driver = "/opt/ibm/db2/V12.1/lib64/libdb2o.so";
    Database = "POSTDATA";
  };
}
