"""HTTP API for payments."""

import hmac
import json
import logging
import sys
import time
import uuid

from flask import Flask, Response, g, jsonify, request
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    CollectorRegistry,
    Counter,
    Gauge,
    Histogram,
    generate_latest,
)
from psycopg import Error as DatabaseError
from psycopg_pool import ConnectionPool, PoolTimeout

from .config import database_dsn, read_secret
from .ledger import (
    PaymentError,
    PaymentRequest,
    create_payment,
    get_account,
    get_payment,
    ledger_totals,
)

MAX_AMOUNT_CENTS = 100_000_000
UNTIMED_PATHS = ("/healthz", "/readyz", "/metrics")

log = logging.getLogger("payments")


class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        entry = {
            "time": self.formatTime(record, "%Y-%m-%dT%H:%M:%S%z"),
            "level": record.levelname.lower(),
            "message": record.getMessage(),
        }
        entry.update(getattr(record, "fields", {}))
        return json.dumps(entry)


def _configure_logging() -> None:
    if log.handlers:
        return
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonFormatter())
    log.addHandler(handler)
    log.setLevel(logging.INFO)
    log.propagate = False


def _parse_payment() -> PaymentRequest:
    key = request.headers.get("Idempotency-Key", "").strip()
    if not key or len(key) > 100:
        raise PaymentError(400, "missing_key", "send an Idempotency-Key header (100 characters at most)")
    body = request.get_json(silent=True)
    if not isinstance(body, dict):
        raise PaymentError(400, "invalid_body", "send a JSON object")
    source, target, amount = (body.get(k) for k in ("from_account", "to_account", "amount_cents"))
    if not isinstance(source, str) or not isinstance(target, str) or source == target:
        raise PaymentError(400, "invalid_accounts", "from_account and to_account must be two different accounts")
    # bool is a subclass of int in Python, so check the exact type.
    if type(amount) is not int or not 0 < amount <= MAX_AMOUNT_CENTS:
        raise PaymentError(400, "invalid_amount", f"amount_cents must be a whole number from 1 to {MAX_AMOUNT_CENTS}")
    return PaymentRequest(key, source, target, amount)


def create_app(dsn: str | None = None, token: str | None = None) -> Flask:
    _configure_logging()
    dsn = dsn or database_dsn("payments_app", "app-password")
    token = token or read_secret("api-token")

    app = Flask(__name__)
    pool = ConnectionPool(dsn, min_size=1, max_size=8, timeout=3, open=True, check=ConnectionPool.check_connection)
    app.extensions["pool"] = pool

    registry = CollectorRegistry()
    requests_total = Counter(
        "payments_http_requests_total", "HTTP requests", ["method", "route", "status"], registry=registry
    )
    request_seconds = Histogram(
        "payments_http_request_seconds",
        "HTTP request time",
        ["route"],
        buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5),
        registry=registry,
    )
    created_total = Counter("payments_created_total", "Payments created", registry=registry)
    rejected_total = Counter("payments_rejected_total", "Payments refused", ["reason"], registry=registry)
    ledger_sum = Gauge("payments_ledger_sum_cents", "Sum of all ledger entries, always 0", registry=registry)
    last_backup = Gauge("payments_last_backup_timestamp_seconds", "Time of the last backup", registry=registry)
    database_up = Gauge("payments_database_up", "1 if the database answers", registry=registry)

    @app.before_request
    def start():
        g.started = time.perf_counter()
        g.request_id = request.headers.get("X-Request-Id", "")[:64] or uuid.uuid4().hex
        if request.path.startswith("/v1/"):
            sent = request.headers.get("Authorization", "")
            if not hmac.compare_digest(sent.encode(), f"Bearer {token}".encode()):
                raise PaymentError(401, "unauthorized", "send a valid bearer token")

    @app.after_request
    def finish(response):
        response.headers["X-Request-Id"] = g.get("request_id", "")
        if request.path not in UNTIMED_PATHS:
            seconds = time.perf_counter() - g.started
            route = request.url_rule.rule if request.url_rule else "unknown"
            requests_total.labels(request.method, route, response.status_code).inc()
            request_seconds.labels(route).observe(seconds)
            log.info(
                "request",
                extra={
                    "fields": {
                        "request_id": g.request_id,
                        "method": request.method,
                        "path": request.path,
                        "status": response.status_code,
                        "ms": round(seconds * 1000, 1),
                    }
                },
            )
        return response

    @app.errorhandler(PaymentError)
    def payment_error(error):
        if request.path == "/v1/payments":
            rejected_total.labels(error.code).inc()
        return jsonify(error=error.code, message=error.message), error.status

    @app.errorhandler(DatabaseError)
    @app.errorhandler(PoolTimeout)
    def database_error(error):
        log.error("database error", extra={"fields": {"request_id": g.request_id, "error": type(error).__name__}})
        return jsonify(error="unavailable", message="try again with the same Idempotency-Key"), 503

    @app.post("/v1/payments")
    def post_payment():
        payment_request = _parse_payment()
        with pool.connection() as connection:
            payment, is_new = create_payment(connection, payment_request)
        if is_new:
            created_total.inc()
            log.info(
                "payment created",
                extra={
                    "fields": {
                        "request_id": g.request_id,
                        "payment_id": payment["id"],
                        "amount_cents": payment["amount_cents"],
                    }
                },
            )
        return jsonify(payment), 201 if is_new else 200

    @app.get("/v1/payments/<uuid:payment_id>")
    def read_payment(payment_id):
        with pool.connection() as connection:
            payment = get_payment(connection, payment_id)
        if not payment:
            raise PaymentError(404, "not_found", "no such payment")
        return jsonify(payment)

    @app.get("/v1/accounts/<account_id>")
    def read_account(account_id):
        with pool.connection() as connection:
            account = get_account(connection, account_id)
        if not account:
            raise PaymentError(404, "unknown_account", "no such account")
        return jsonify(account)

    @app.get("/v1/ledger/check")
    def check_ledger():
        with pool.connection() as connection:
            totals = ledger_totals(connection)
        return jsonify(balanced=totals["sum_cents"] == 0, **totals)

    @app.get("/healthz")
    def healthz():
        # No database check here: restarting this pod would not fix the database.
        return "ok"

    @app.get("/readyz")
    def readyz():
        with pool.connection() as connection:
            connection.execute("SELECT 1 FROM bank.accounts LIMIT 1")
        return "ok"

    @app.get("/metrics")
    def metrics():
        try:
            with pool.connection() as connection:
                totals = ledger_totals(connection)
            ledger_sum.set(totals["sum_cents"])
            last_backup.set(totals["last_backup_unix"])
            database_up.set(1)
        except (DatabaseError, PoolTimeout):
            database_up.set(0)
        return Response(generate_latest(registry), content_type=CONTENT_TYPE_LATEST)

    return app
