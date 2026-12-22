#!/usr/bin/env bash
# Disaster drill: destroys the payments database, waits for the alert, restores the backup,
# and writes the measured times to docs/drill-report.md.
source "$(dirname "$0")/lib.sh"
trap stop_forwards EXIT

if [ "${1:-}" != --yes ]; then
  read -rp "This deletes the database in the kind cluster '$CLUSTER' (made-up data only). Continue? [y/N] " answer
  [[ $answer =~ ^[Yy]$ ]] || exit 1
fi

forward payments payments-api 18081 80
forward monitoring prometheus 19090 9090
api=http://127.0.0.1:18081
wait_for 30 "the API" curl -fsS $api/readyz
wait_for 30 "Prometheus" curl -fsS http://127.0.0.1:19090/-/ready
token=$(read_secret api-token)
auth() { echo "Authorization: Bearer $token"; }
pay() {
  curl -fsS -o /dev/null -X POST $api/v1/payments -H @<(auth) -H "Idempotency-Key: drill-$1-$run" \
    -H 'Content-Type: application/json' -d '{"from_account":"chequing-001","to_account":"merchant-001","amount_cents":100}'
}
ledger() { curl -fsS -H @<(auth) $api/v1/ledger/check; }
number() { sed "s/.*\"$1\":\([-0-9]*\).*/\1/"; }
alert_firing() {
  curl -fsS http://127.0.0.1:19090/api/v1/query \
    --data-urlencode 'query=ALERTS{alertname="PaymentsDown",alertstate="firing"}' | grep PaymentsDown >/dev/null
}
payment_works() { pay "after-$SECONDS"; }
run=$(date +%s)

say "1. Making 20 payments, then a backup"
for i in $(seq 20); do pay "before-$i"; done
at_least=$(ledger | number payments)
k -n payments create job --from=cronjob/payments-backup "drill-backup-$run" >/dev/null
k -n payments wait --for=condition=complete "job/drill-backup-$run" --timeout=120s >/dev/null
at_most=$(ledger | number payments) # Differs only if other payments arrive at the same time.

say "2. Making 3 more payments after the backup"
for i in 1 2 3; do pay "late-$i"; done
before=$(ledger | number payments)

say "3. Destroying the database and its disk"
old_volume=$(k -n payments get pvc data-payments-db-0 -o jsonpath='{.metadata.uid}')
outage=$(date +%s)
k -n payments delete pvc data-payments-db-0 --wait=false >/dev/null
k -n payments delete pod payments-db-0 --grace-period=0 --force >/dev/null 2>&1
new_volume() { [ "$(k -n payments get pvc data-payments-db-0 -o jsonpath='{.metadata.uid}')" != "$old_volume" ]; }
wait_for 120 "a new, empty disk" new_volume

wait_for 180 "the PaymentsDown alert" alert_firing
detected=$(date +%s)
echo "Prometheus raised PaymentsDown after $((detected - outage)) seconds."

say "4. Restoring the newest backup"
k -n payments wait --for=condition=Ready pod/payments-db-0 --timeout=180s >/dev/null
k -n payments create job --from=cronjob/payments-restore "drill-restore-$run" >/dev/null
k -n payments wait --for=condition=complete "job/drill-restore-$run" --timeout=180s >/dev/null ||
  { k -n payments logs "job/drill-restore-$run" --tail=20; fail "The restore failed."; }
ledger_ready() { ledger | grep balanced >/dev/null; }
wait_for 90 "the API to reach the database" ledger_ready
after=$(ledger)
wait_for 90 "a payment to go through" payment_works
recovered=$(date +%s)

say "5. Checking the result"
restored=$(number payments <<<"$after")
sum=$(number sum_cents <<<"$after")
(( restored >= at_least && restored <= at_most )) ||
  fail "Expected $at_least to $at_most payments, found $restored."
[ "$sum" -eq 0 ] || fail "The ledger does not add up to zero: $sum"

mkdir -p docs
cat > docs/drill-report.md <<MD
# Disaster drill report

Written by \`make drill\` on $(date -u '+%Y-%m-%d at %H:%M UTC'). The outage was caused on purpose, in a local cluster with made-up data.

| Measure | Result |
| --- | --- |
| What was destroyed | The database pod and its disk |
| Time until the alert | $((detected - outage)) seconds |
| Time until payments worked again | $((recovered - outage)) seconds |
| Payments before the outage | $before |
| Payments restored from the backup | $restored |
| Payments lost (made after the backup) | $((before - restored)) |
| Ledger adds up to zero after the restore | Yes |

The lost payments show the limit of this design: anything newer than the last backup is gone.
Backups run every 15 minutes, so up to 15 minutes of payments could be lost.
A real bank would also stream every change to a second database.
MD
cat docs/drill-report.md
