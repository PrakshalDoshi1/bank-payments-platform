#!/bin/sh
# Runs once, when PostgreSQL starts with an empty volume.
set -eu
psql -v ON_ERROR_STOP=1 -U postgres -d payments \
  -v owner_password="$(cat /secrets/owner-password)" \
  -v app_password="$(cat /secrets/app-password)" <<'SQL'
CREATE ROLE payments_owner LOGIN PASSWORD :'owner_password';
CREATE ROLE payments_app LOGIN PASSWORD :'app_password';
REVOKE ALL ON DATABASE payments FROM PUBLIC;
GRANT CONNECT, CREATE ON DATABASE payments TO payments_owner;
GRANT CONNECT ON DATABASE payments TO payments_app;
SQL
