#!/usr/bin/env bash
# Starts and unlocks OpenBao, then creates random passwords and one access rule per workload.
# Safe to run again. After a restart, "make resume" runs it to unlock OpenBao.
source "$(dirname "$0")/lib.sh"

bao() { k -n openbao exec -i openbao-0 -- env BAO_TOKEN="${BAO_TOKEN:-}" bao "$@"; }
# "bao status" reports a locked OpenBao as an error, which is expected here.
status() { bao status -format=json 2>/dev/null || true; }
field() { sed -n "s/.*\"$1\": *\[* *\"\{0,1\}\([^\",]*\).*/\1/p" | head -n 1; }

k apply -f deploy/openbao/openbao.yaml
wait_for 180 "OpenBao to start" k -n openbao exec openbao-0 -- sh -c 'bao status >/dev/null; [ $? -ne 1 ]'

umask 077
mkdir -p .local
if status | grep '"initialized": false' >/dev/null; then
  say "Creating the OpenBao keys (kept in .local, which Git ignores)"
  bao operator init -key-shares=1 -key-threshold=1 -format=json | tr -d '\n' > .local/openbao-init.json
  field unseal_keys_b64 < .local/openbao-init.json > .local/openbao-unseal-key
  field root_token < .local/openbao-init.json > .local/openbao-root-token
  rm .local/openbao-init.json
fi
[ -s .local/openbao-unseal-key ] || fail "The OpenBao keys in .local are missing. Run: make down && make up"

if status | grep '"sealed": true' >/dev/null; then
  bao operator unseal "$(cat .local/openbao-unseal-key)" >/dev/null
fi
wait_for 60 "OpenBao to be ready" k -n openbao wait --for=condition=Ready pod/openbao-0 --timeout=5s
BAO_TOKEN=$(cat .local/openbao-root-token)

bao secrets list | grep '^secret/' >/dev/null || bao secrets enable -path=secret -version=2 kv >/dev/null
bao auth list | grep '^kubernetes/' >/dev/null || bao auth enable kubernetes >/dev/null
bao write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc >/dev/null

for key in admin-password owner-password app-password api-token; do
  if ! bao kv get -mount=secret "payments/$key" >/dev/null 2>&1; then
    openssl rand -hex 24 | tr -d '\n' | bao kv put -mount=secret "payments/$key" "$key=-" >/dev/null
  fi
done

# grant WORKLOAD KEY...: this workload may read these secrets and nothing else.
grant() {
  local workload=$1
  shift
  for key in "$@"; do printf 'path "secret/data/payments/%s" { capabilities = ["read"] }\n' "$key"; done |
    bao policy write "$workload" - >/dev/null
  bao write "auth/kubernetes/role/$workload" \
    bound_service_account_names="$workload" bound_service_account_namespaces=payments \
    audience=openbao token_policies="$workload" token_ttl=5m >/dev/null
}
grant payments-api app-password api-token
grant payments-db admin-password owner-password app-password
grant payments-migrate owner-password
grant payments-backup owner-password
echo "OpenBao is ready."
