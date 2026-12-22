"""Settings. Secrets are read from files, never from environment variables."""

import os
from pathlib import Path


def read_secret(name: str) -> str:
    directory = Path(os.environ.get("SECRETS_DIR", "/secrets"))
    return (directory / name).read_text().strip()


def database_dsn(user: str, password_file: str) -> str:
    host = os.environ.get("DB_HOST", "localhost")
    port = os.environ.get("DB_PORT", "5432")
    name = os.environ.get("DB_NAME", "payments")
    password = read_secret(password_file)
    return f"host={host} port={port} dbname={name} user={user} password={password} connect_timeout=3"
