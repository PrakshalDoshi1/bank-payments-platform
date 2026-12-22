#!/usr/bin/env bash
# Deletes this project's cluster and its local state. Other kind clusters are not touched.
source "$(dirname "$0")/lib.sh"
kind delete cluster --name "$CLUSTER"
rm -rf .local infra/terraform.tfstate infra/terraform.tfstate.backup
