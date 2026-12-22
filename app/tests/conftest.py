"""Tests run against a real PostgreSQL. TEST_ADMIN_DSN must point to a throwaway server."""

import os

import psycopg
import pytest

from payments.api import create_app
from payments.migrate import migrate

ADMIN = os.environ.get("TEST_ADMIN_DSN", "host=localhost port=55432 user=postgres password=test")
TOKEN = "test-token"


def _dsn(user: str) -> str:
    parts = psycopg.conninfo.conninfo_to_dict(ADMIN)
    parts.update(user=user, password="test", dbname="payments_test")
    return psycopg.conninfo.make_conninfo(**parts)


@pytest.fixture(scope="session")
def database():
    with psycopg.connect(ADMIN, autocommit=True) as admin:
        admin.execute("DROP DATABASE IF EXISTS payments_test WITH (FORCE)")
        for role in ("payments_owner", "payments_app"):
            if not admin.execute("SELECT 1 FROM pg_roles WHERE rolname = %s", (role,)).fetchone():
                admin.execute(f"CREATE ROLE {role} LOGIN PASSWORD 'test'")
        admin.execute("CREATE DATABASE payments_test OWNER payments_owner")
    migrate(_dsn("payments_owner"))
    migrate(_dsn("payments_owner"))  # A second run must change nothing.
    return {"owner": _dsn("payments_owner"), "app": _dsn("payments_app")}


@pytest.fixture(scope="session")
def client(database):
    app = create_app(dsn=database["app"], token=TOKEN)
    yield app.test_client()
    app.extensions["pool"].close()


@pytest.fixture
def auth():
    return {"Authorization": f"Bearer {TOKEN}"}
