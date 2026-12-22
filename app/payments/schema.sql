-- Safe to run again on every release.
CREATE SCHEMA IF NOT EXISTS bank;

CREATE TABLE IF NOT EXISTS bank.accounts (
    id              text PRIMARY KEY,
    owner_name      text NOT NULL,
    allow_overdraft boolean NOT NULL DEFAULT false
);

CREATE TABLE IF NOT EXISTS bank.payments (
    id              uuid PRIMARY KEY,
    idempotency_key text NOT NULL UNIQUE,
    from_account    text NOT NULL REFERENCES bank.accounts (id),
    to_account      text NOT NULL REFERENCES bank.accounts (id),
    amount_cents    bigint NOT NULL CHECK (amount_cents > 0),
    created_at      timestamptz NOT NULL DEFAULT now(),
    CHECK (from_account <> to_account)
);

CREATE TABLE IF NOT EXISTS bank.ledger_entries (
    id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    payment_id   uuid NOT NULL REFERENCES bank.payments (id),
    account_id   text NOT NULL REFERENCES bank.accounts (id),
    amount_cents bigint NOT NULL CHECK (amount_cents <> 0)
);
CREATE INDEX IF NOT EXISTS ledger_entries_account ON bank.ledger_entries (account_id);

CREATE TABLE IF NOT EXISTS bank.backups (
    finished_at timestamptz PRIMARY KEY DEFAULT now(),
    size_bytes  bigint NOT NULL
);

-- Payments and ledger entries are history. Even the table owner cannot edit them
-- without first removing this trigger.
CREATE OR REPLACE FUNCTION bank.refuse_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION '% on %.% is not allowed: records are append-only',
        TG_OP, TG_TABLE_SCHEMA, TG_TABLE_NAME;
END $$;

CREATE OR REPLACE TRIGGER payments_append_only
    BEFORE UPDATE OR DELETE OR TRUNCATE ON bank.payments
    FOR EACH STATEMENT EXECUTE FUNCTION bank.refuse_change();
CREATE OR REPLACE TRIGGER ledger_append_only
    BEFORE UPDATE OR DELETE OR TRUNCATE ON bank.ledger_entries
    FOR EACH STATEMENT EXECUTE FUNCTION bank.refuse_change();

-- The API can add records and read them. It cannot change or delete anything.
GRANT USAGE ON SCHEMA bank TO payments_app;
GRANT SELECT ON ALL TABLES IN SCHEMA bank TO payments_app;
GRANT INSERT ON bank.payments, bank.ledger_entries TO payments_app;

-- Made-up accounts for the demo.
INSERT INTO bank.accounts (id, owner_name, allow_overdraft) VALUES
    ('bank-float', 'Demo bank', true),
    ('chequing-001', 'Test customer A', false),
    ('chequing-002', 'Test customer B', false),
    ('merchant-001', 'Test coffee shop', false)
ON CONFLICT DO NOTHING;

-- Opening balances are ordinary payments, so the ledger always adds up to zero.
WITH opening AS (
    INSERT INTO bank.payments (id, idempotency_key, from_account, to_account, amount_cents)
    VALUES
        ('00000000-0000-0000-0000-000000000001', 'opening-chequing-001', 'bank-float', 'chequing-001', 10000000),
        ('00000000-0000-0000-0000-000000000002', 'opening-chequing-002', 'bank-float', 'chequing-002', 5000000)
    ON CONFLICT DO NOTHING
    RETURNING id, from_account, to_account, amount_cents
)
INSERT INTO bank.ledger_entries (payment_id, account_id, amount_cents)
SELECT id, from_account, -amount_cents FROM opening
UNION ALL
SELECT id, to_account, amount_cents FROM opening;
