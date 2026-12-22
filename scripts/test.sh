#!/usr/bin/env bash
# Runs the tests against a throwaway PostgreSQL.
source "$(dirname "$0")/lib.sh"
name=payments-test-db
trap 'docker rm -f $name >/dev/null 2>&1' EXIT
docker rm -f $name >/dev/null 2>&1 || true
docker run -d --name $name -e POSTGRES_PASSWORD=test -p 127.0.0.1:55432:5432 postgres:18.7-alpine >/dev/null
[ -d app/.venv ] || python3 -m venv app/.venv
app/.venv/bin/pip install -q -r app/requirements-dev.txt
wait_for 60 "PostgreSQL" docker exec $name pg_isready -h 127.0.0.1 -U postgres
cd app
.venv/bin/ruff check .
.venv/bin/pytest -q
