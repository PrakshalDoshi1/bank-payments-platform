#!/bin/sh
# Restores the newest dump. Everything happens in one transaction, so it works fully or not at all.
set -eu
PGPASSWORD=$(cat /secrets/owner-password)
export PGPASSWORD
# shellcheck disable=SC2012
latest=$(ls -1t /backups/payments-*.dump | head -n 1)
until pg_isready -q; do sleep 1; done
pg_restore --clean --if-exists --single-transaction --exit-on-error --dbname="$PGDATABASE" "$latest"
echo "restored $latest"
