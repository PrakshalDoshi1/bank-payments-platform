"""Moves money. Every payment writes two ledger entries that cancel out."""

import uuid
from dataclasses import dataclass


class PaymentError(Exception):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message


@dataclass(frozen=True)
class PaymentRequest:
    idempotency_key: str
    from_account: str
    to_account: str
    amount_cents: int


PAYMENT_COLUMNS = "id, from_account, to_account, amount_cents, created_at"


def _as_dict(row) -> dict:
    return {
        "id": str(row[0]),
        "from_account": row[1],
        "to_account": row[2],
        "amount_cents": row[3],
        "created_at": row[4].isoformat(),
    }


def _find_by_key(connection, key: str):
    row = connection.execute(
        f"SELECT {PAYMENT_COLUMNS} FROM bank.payments WHERE idempotency_key = %s", (key,)
    ).fetchone()
    return _as_dict(row) if row else None


def balance_cents(connection, account_id: str) -> int:
    return connection.execute(
        "SELECT coalesce(sum(amount_cents), 0)::bigint FROM bank.ledger_entries WHERE account_id = %s",
        (account_id,),
    ).fetchone()[0]


def _lock(connection, name: str) -> None:
    connection.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))", (name,))


def create_payment(connection, request: PaymentRequest) -> tuple[dict, bool]:
    """Returns the payment and whether it is new.

    A client that retries with the same idempotency key gets the first payment
    back, so a network failure cannot charge a customer twice.
    """
    with connection.transaction():
        _lock(connection, "key:" + request.idempotency_key)
        existing = _find_by_key(connection, request.idempotency_key)
        if existing:
            same = (
                existing["from_account"] == request.from_account
                and existing["to_account"] == request.to_account
                and existing["amount_cents"] == request.amount_cents
            )
            if not same:
                raise PaymentError(409, "key_reused", "this idempotency key was used for a different payment")
            return existing, False

        # Sorted, so two payments between the same accounts cannot deadlock.
        for account in sorted({request.from_account, request.to_account}):
            _lock(connection, "account:" + account)

        accounts = dict(
            connection.execute(
                "SELECT id, allow_overdraft FROM bank.accounts WHERE id = ANY(%s)",
                ([request.from_account, request.to_account],),
            ).fetchall()
        )
        for account in (request.from_account, request.to_account):
            if account not in accounts:
                raise PaymentError(404, "unknown_account", f"account {account} does not exist")

        may_overdraw = accounts[request.from_account]
        if not may_overdraw and balance_cents(connection, request.from_account) < request.amount_cents:
            raise PaymentError(422, "insufficient_funds", "not enough money in the account")

        payment_id = uuid.uuid4()
        row = connection.execute(
            "INSERT INTO bank.payments (id, idempotency_key, from_account, to_account, amount_cents) "
            f"VALUES (%s, %s, %s, %s, %s) RETURNING {PAYMENT_COLUMNS}",
            (
                payment_id,
                request.idempotency_key,
                request.from_account,
                request.to_account,
                request.amount_cents,
            ),
        ).fetchone()
        connection.execute(
            "INSERT INTO bank.ledger_entries (payment_id, account_id, amount_cents) VALUES (%s, %s, %s), (%s, %s, %s)",
            (
                payment_id,
                request.from_account,
                -request.amount_cents,
                payment_id,
                request.to_account,
                request.amount_cents,
            ),
        )
        return _as_dict(row), True


def get_payment(connection, payment_id: uuid.UUID):
    row = connection.execute(f"SELECT {PAYMENT_COLUMNS} FROM bank.payments WHERE id = %s", (payment_id,)).fetchone()
    return _as_dict(row) if row else None


def get_account(connection, account_id: str):
    row = connection.execute("SELECT id, owner_name FROM bank.accounts WHERE id = %s", (account_id,)).fetchone()
    if not row:
        return None
    return {"id": row[0], "owner": row[1], "balance_cents": balance_cents(connection, account_id)}


def ledger_totals(connection) -> dict:
    """The sum must be zero. Anything else means money appeared or vanished."""
    payments = connection.execute("SELECT count(*) FROM bank.payments").fetchone()[0]
    entries, total = connection.execute(
        "SELECT count(*), coalesce(sum(amount_cents), 0)::bigint FROM bank.ledger_entries"
    ).fetchone()
    last_backup = connection.execute(
        "SELECT coalesce(extract(epoch FROM max(finished_at)), 0)::float8 FROM bank.backups"
    ).fetchone()[0]
    return {
        "payments": payments,
        "ledger_entries": entries,
        "sum_cents": total,
        "last_backup_unix": last_backup,
    }
