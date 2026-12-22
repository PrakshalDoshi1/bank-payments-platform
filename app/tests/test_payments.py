import uuid
from concurrent.futures import ThreadPoolExecutor

import psycopg
import pytest


def pay(client, auth, amount=100, source="chequing-001", target="merchant-001", key=None):
    headers = {**auth, "Idempotency-Key": key or uuid.uuid4().hex}
    body = {"from_account": source, "to_account": target, "amount_cents": amount}
    return client.post("/v1/payments", json=body, headers=headers)


def balance(client, auth, account):
    return client.get(f"/v1/accounts/{account}", headers=auth).json["balance_cents"]


def test_payment_moves_money(client, auth):
    before = balance(client, auth, "chequing-001"), balance(client, auth, "merchant-001")
    response = pay(client, auth, 250)
    assert response.status_code == 201
    after = balance(client, auth, "chequing-001"), balance(client, auth, "merchant-001")
    assert after == (before[0] - 250, before[1] + 250)
    saved = client.get(f"/v1/payments/{response.json['id']}", headers=auth)
    assert saved.json == response.json


def test_retry_does_not_charge_twice(client, auth):
    first = pay(client, auth, 300, key="retry-1")
    before = balance(client, auth, "chequing-001")
    second = pay(client, auth, 300, key="retry-1")
    assert (first.status_code, second.status_code) == (201, 200)
    assert first.json == second.json
    assert balance(client, auth, "chequing-001") == before


def test_key_cannot_be_reused_for_another_payment(client, auth):
    pay(client, auth, 300, key="reuse-1")
    assert pay(client, auth, 301, key="reuse-1").status_code == 409


def test_parallel_retries_create_one_payment(client, auth):
    before = balance(client, auth, "chequing-001")
    with ThreadPoolExecutor(8) as workers:
        codes = list(workers.map(lambda _: pay(client, auth, 10, key="parallel").status_code, range(16)))
    assert codes.count(201) == 1 and codes.count(200) == 15
    assert balance(client, auth, "chequing-001") == before - 10


def test_parallel_payments_cannot_overdraw(client, auth):
    available = balance(client, auth, "chequing-002")
    amount = available // 3
    with ThreadPoolExecutor(8) as workers:
        codes = list(workers.map(lambda _: pay(client, auth, amount, source="chequing-002").status_code, range(8)))
    assert codes.count(201) == 3 and codes.count(422) == 5
    assert balance(client, auth, "chequing-002") >= 0


@pytest.mark.parametrize("amount", [0, -5, 1.5, "10", True, None, 100_000_001])
def test_bad_amounts_are_refused(client, auth, amount):
    assert pay(client, auth, amount).status_code == 400


def test_bad_requests_are_refused(client, auth):
    assert pay(client, auth, target="chequing-001").status_code == 400
    assert pay(client, auth, target="nobody").status_code == 404
    assert client.post("/v1/payments", json={}, headers=auth).status_code == 400
    assert client.post("/v1/payments", data="x", headers={**auth, "Idempotency-Key": "k"}).status_code == 400
    assert client.get(f"/v1/payments/{uuid.uuid4()}", headers=auth).status_code == 404


def test_token_is_required(client):
    assert client.get("/v1/accounts/chequing-001").status_code == 401
    wrong = {"Authorization": "Bearer wrong"}
    assert client.get("/v1/accounts/chequing-001", headers=wrong).status_code == 401


def test_ledger_adds_up_to_zero(client, auth):
    result = client.get("/v1/ledger/check", headers=auth).json
    assert result["balanced"] is True
    assert result["ledger_entries"] == 2 * result["payments"]


def test_health_and_metrics(client):
    assert client.get("/healthz").status_code == 200
    assert client.get("/readyz").status_code == 200
    text = client.get("/metrics").text
    assert "payments_ledger_sum_cents 0.0" in text
    assert "payments_database_up 1.0" in text


@pytest.mark.parametrize("statement", ["UPDATE {} SET amount_cents = 1", "DELETE FROM {}"])
@pytest.mark.parametrize("table", ["bank.payments", "bank.ledger_entries"])
def test_history_cannot_be_changed(database, table, statement):
    sql = statement.format(table)
    with psycopg.connect(database["app"]) as connection, pytest.raises(psycopg.errors.InsufficientPrivilege):
        connection.execute(sql)
    with psycopg.connect(database["owner"]) as connection, pytest.raises(psycopg.errors.RaiseException):
        connection.execute(sql)
