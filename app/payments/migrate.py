"""Creates or updates the database schema. Runs as a Kubernetes Job."""

import sys
import time
from pathlib import Path

import psycopg

from .config import database_dsn


def migrate(dsn: str) -> None:
    schema = (Path(__file__).parent / "schema.sql").read_text()
    with psycopg.connect(dsn) as connection:
        connection.execute(schema)


def main() -> int:
    dsn = database_dsn("payments_owner", "owner-password")
    for _ in range(60):
        try:
            migrate(dsn)
            print("schema is up to date")
            return 0
        except psycopg.OperationalError as error:
            print(f"database not ready: {error}", flush=True)
            time.sleep(2)
    return 1


if __name__ == "__main__":
    sys.exit(main())
