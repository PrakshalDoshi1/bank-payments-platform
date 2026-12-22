#!/usr/bin/env bash
# Sends a few payments per second, so that the dashboard has something to show. Stop with Ctrl+C.
source "$(dirname "$0")/lib.sh"
trap stop_forwards EXIT
forward payments payments-api 18082 80
api=http://127.0.0.1:18082
wait_for 30 "the API" curl -fsS $api/healthz
token=$(read_secret api-token)
end=$((SECONDS + ${1:-3600}))
echo "Sending payments. Press Ctrl+C to stop."
while (( SECONDS < end )); do
  # One in ten asks for more money than the account has, to show refused payments.
  amount=$((RANDOM % 900 + 100))
  source=chequing-001
  (( RANDOM % 10 )) || { source=chequing-002 amount=99999999; }
  curl -s -o /dev/null --max-time 5 -X POST $api/v1/payments \
    -H @<(echo "Authorization: Bearer $token") \
    -H "Idempotency-Key: traffic-$RANDOM-$(date +%s%N)" -H 'Content-Type: application/json' \
    -d "{\"from_account\":\"$source\",\"to_account\":\"merchant-001\",\"amount_cents\":$amount}" || true
  sleep 0.2
done
