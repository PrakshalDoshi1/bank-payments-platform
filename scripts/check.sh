#!/usr/bin/env bash
# Proves that the running system does what the README says.
source "$(dirname "$0")/lib.sh"
trap stop_forwards EXIT

passed=0 failed=0
ok() { printf '  \033[32mPASS\033[0m %s\n' "$1"; passed=$((passed + 1)); }
bad() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; failed=$((failed + 1)); }
expect() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (expected $2, got $3)"; fi; }
# refused WHAT REASON COMMAND...: the command must fail, and its output must contain the reason,
# so that an unrelated error does not count as a pass.
refused() {
  local what=$1 reason=$2 output
  shift 2
  if output=$("$@" 2>&1); then bad "$what"
  elif grep -qiE "$reason" <<<"$output"; then ok "$what"
  else bad "$what (failed for another reason: $(tail -n 1 <<<"$output"))"; fi
}

forward payments payments-api 18080 80
api=http://127.0.0.1:18080
wait_for 30 "the API" curl -fsS $api/healthz
token=$(read_secret api-token)
# The header goes through a file descriptor, so the token is not visible in the process list.
call() { curl -s -o /dev/null -w '%{http_code}' -H @<(echo "Authorization: Bearer $token") "$@"; }
balance() { curl -s -H @<(echo "Authorization: Bearer $token") "$api/v1/accounts/chequing-001" | sed 's/.*"balance_cents":\([-0-9]*\).*/\1/'; }

say "Payments"
key="check-$(date +%s%N)"
body='{"from_account":"chequing-001","to_account":"merchant-001","amount_cents":125}'
pay() { call -X POST $api/v1/payments -H "Idempotency-Key: $key" -H 'Content-Type: application/json' -d "$body"; }
before=$(balance)
expect "a payment is accepted" 201 "$(pay)"
expect "sending it again returns the first payment" 200 "$(pay)"
expect "the customer was charged once" $((before - 125)) "$(balance)"
expect "a request without a token is refused" 401 "$(curl -s -o /dev/null -w '%{http_code}' $api/v1/accounts/chequing-001)"

say "Database"
sql() { k -n payments exec payments-db-0 -c postgres -- sh -c "PGPASSWORD=\$(cat /secrets/app-password) psql -h 127.0.0.1 -U payments_app -d payments -v ON_ERROR_STOP=1 -Atc \"$1\""; }
expect "ledger entries add up to zero" 0 "$(sql 'SELECT sum(amount_cents) FROM bank.ledger_entries')"
refused "the API's database user cannot edit history" "permission denied" sql 'UPDATE bank.payments SET amount_cents = 1'

say "Network"
connect() { # connect NAMESPACE POD CONTAINER HOST PORT
  k -n "$1" exec "$2" -c "$3" -- python -c "import socket; socket.create_connection(('$4', $5), 3)"
}
# The newest pod, because an old one may still be shutting down after an update.
api_pod=$(k -n payments get pod -l app=payments-api --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1:].metadata.name}')
if connect payments "$api_pod" api payments-db 5432 2>/dev/null; then ok "the API can reach the database"; else bad "the API can reach the database"; fi
refused "the API cannot reach monitoring" "timed out|refused" connect payments "$api_pod" api grafana.monitoring 3000
prom_pod=$(k -n monitoring get pod -l app=prometheus -o jsonpath='{.items[0].metadata.name}')
db_ip=$(k -n payments get pod payments-db-0 -o jsonpath='{.status.podIP}')
api_ip=$(k -n payments get pod "$api_pod" -o jsonpath='{.status.podIP}')
from_prometheus() { k -n monitoring exec "$prom_pod" -- sh -c "nc -w 3 $1 $2 </dev/null && echo open || { echo blocked; exit 1; }"; }
if from_prometheus "$api_ip" 8080 >/dev/null 2>&1; then ok "monitoring can reach the API"; else bad "monitoring can reach the API"; fi
refused "monitoring cannot reach the database" blocked from_prometheus "$db_ip" 5432

say "Permissions"
refused "the API's service account cannot read Kubernetes secrets" '^no' \
  k auth can-i get secrets -n payments --as system:serviceaccount:payments:payments-api
# shellcheck disable=SC2016 # The variables belong to the shell inside the pod.
as_api() { # Logs in to OpenBao as the API does, then reads one secret
  k -n payments create token payments-api --audience=openbao |
    k -n openbao exec -i openbao-0 -- sh -ec '
      BAO_TOKEN=$(bao write -field=token auth/kubernetes/login role=payments-api jwt=-)
      export BAO_TOKEN
      bao kv get -mount=secret -field="$1" "payments/$1"' _ "$1"
}
if as_api app-password >/dev/null 2>&1; then ok "the API can read its own password"; else bad "the API can read its own password"; fi
refused "the API cannot read the database admin password" "permission denied" as_api admin-password
pod_spec() { # pod_spec NAME IMAGE: a pod that follows every pod security rule, so only the image matters
  cat <<YAML
apiVersion: v1
kind: Pod
metadata: {name: $1, namespace: payments}
spec:
  securityContext: {runAsNonRoot: true, runAsUser: 1000, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: main
      image: $2
      resources: {limits: {memory: 32Mi}}
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
YAML
}
privileged() { pod_spec check-root docker.io/library/postgres:18 | sed 's/runAsNonRoot: true/runAsNonRoot: false/' | k apply --dry-run=server -f -; }
refused "a pod that runs as root is refused" "violates PodSecurity" privileged

if k get validatingadmissionpolicybinding payments-allowed-images >/dev/null 2>&1; then
  say "Images"
  unapproved() { pod_spec check-image "docker.io/library/nginx@sha256:$(printf '0%.0s' {1..64})" | k apply --dry-run=server -f -; }
  refused "an image that is not on the approved list is refused" "not on the approved list" unapproved
  running=$(k -n payments get deployment payments-api -o jsonpath='{.spec.template.spec.containers[0].image}')
  by_tag() { pod_spec check-tag "${running%@*}:latest" | k apply --dry-run=server -f -; }
  refused "an image without a digest is refused" "pinned by digest" by_tag
  signed() { pod_spec check-signed "$running" | k apply --dry-run=server -f -; }
  if signed >/dev/null 2>&1; then ok "the image that the pipeline signed is accepted"; else bad "the image that the pipeline signed is accepted"; fi
  # The signature is stored next to the image, as an object that is itself not signed.
  if [[ $running == ghcr.io/* ]]; then
    path=${running#ghcr.io/} path=${path%@*}
    pull_token=$(curl -s "https://ghcr.io/token?scope=repository:$path:pull" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')
    digest=$(curl -fsSI -H "Authorization: Bearer $pull_token" -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' \
      "https://ghcr.io/v2/$path/manifests/sha256-${running##*sha256:}" | tr -d '\r' | sed -n 's/^docker-content-digest: //Ip')
    unsigned() { pod_spec check-unsigned "${running%@*}@$digest" | k apply --dry-run=server -f -; }
    refused "an image that the pipeline did not sign is refused" "not signed by the CI pipeline" unsigned
  fi
fi

say "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
