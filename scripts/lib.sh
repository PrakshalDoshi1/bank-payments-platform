# shellcheck shell=bash
# Shared by the other scripts.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

CLUSTER=${CLUSTER:-bank}
export PATH="$PWD/.tools:$PATH"

# Always name the cluster, so that these scripts never touch another one.
k() { kubectl --context "kind-$CLUSTER" "$@"; }

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
fail() { printf '\n\033[31m%s\033[0m\n' "$*" >&2; exit 1; }

# wait_for SECONDS WHAT COMMAND...
wait_for() {
  local limit=$1 what=$2 start=$SECONDS
  shift 2
  until "$@" >/dev/null 2>&1; do
    (( SECONDS - start < limit )) || fail "Gave up after ${limit}s waiting for: $what"
    sleep 1
  done
}

# Prints one secret from OpenBao without putting the token on a command line.
# shellcheck disable=SC2016 # The variables belong to the shell inside the pod.
read_secret() {
  k -n openbao exec -i openbao-0 -- sh -c \
    'read -r BAO_TOKEN; export BAO_TOKEN; exec bao kv get -mount=secret -field="$1" "payments/$1"' _ "$1" \
    < .local/openbao-root-token
}

# forward NAMESPACE SERVICE LOCAL_PORT REMOTE_PORT: opens a port until the script ends.
FORWARDS=()
forward() {
  # Calls kubectl directly: with the k function, $! would be a subshell and kill would miss kubectl.
  kubectl --context "kind-$CLUSTER" -n "$1" port-forward "svc/$2" "$3:$4" >/dev/null 2>&1 &
  FORWARDS+=($!)
}
stop_forwards() { for pid in "${FORWARDS[@]:-}"; do [ -z "$pid" ] || kill "$pid" 2>/dev/null || true; done; }
