#!/bin/bash
set -eu
test "$#" = 1 && test "$1" = POSTDATA
exec /usr/bin/sudo -n -Hu chaddrm -- /usr/local/sbin/postdata-owner-statistics
