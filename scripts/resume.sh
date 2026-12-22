#!/usr/bin/env bash
# Starts everything again after the computer or codespace was stopped.
source "$(dirname "$0")/lib.sh"
wait_for 60 "Docker" docker info
nodes=$(docker ps -aq --filter "label=io.x-k8s.kind.cluster=$CLUSTER")
[ -n "$nodes" ] || fail "There is no '$CLUSTER' cluster on this machine. Run: make up"
say "Starting the cluster"
# shellcheck disable=SC2086 # one word per node
docker start $nodes >/dev/null
wait_for 120 "Kubernetes to answer" k get --raw /readyz
k wait --for=condition=Ready nodes --all --timeout=120s >/dev/null
say "Unlocking OpenBao"
scripts/openbao.sh
say "Restarting payments"
k -n kube-system rollout status deployment/coredns --timeout=120s >/dev/null
k -n payments delete pod -l 'app in (payments-api, payments-db)' --wait=true >/dev/null
wait_for 60 "the new database pod" k -n payments get pod payments-db-0
k -n payments wait --for=condition=Ready pod -l 'app in (payments-api, payments-db)' --timeout=240s
say "Running again."
