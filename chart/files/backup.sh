#!/bin/sh
# Writes a dump, checks that it can be read, records the time, removes old dumps.
set -eu
PGPASSWORD=$(cat /secrets/owner-password)
export PGPASSWORD
name="payments-$(date -u +%Y%m%dT%H%M%SZ).dump"
pg_dump --format=custom --schema=bank --file="/backups/$name.part"
pg_restore --list "/backups/$name.part" > /dev/null
mv "/backups/$name.part" "/backups/$name"
size=$(stat -c %s "/backups/$name")
psql -q -v ON_ERROR_STOP=1 -c "INSERT INTO bank.backups (size_bytes) VALUES ($size)"
# shellcheck disable=SC2012 # names are made above and contain no spaces
ls -1t /backups/payments-*.dump | tail -n "+$((KEEP + 1))" | xargs -r rm --
echo "backup $name, $size bytes"
