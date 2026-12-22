#!/usr/bin/env bash
# Creates the cluster and installs everything.
#   up.sh          the full platform: Argo CD deploys what is on the main branch in GitHub
#   up.sh --local  a quick test: builds the image here, no Argo CD and no signature check
source "$(dirname "$0")/lib.sh"

mode=gitops
[ "${1:-}" = --local ] && mode=local

docker info >/dev/null 2>&1 || fail "Docker is not running. Start Docker Desktop, or: sudo service docker start"
if [ $mode = gitops ]; then
  ! grep -rq 'OWNER/REPO' deploy chart || fail "Run 'make configure' first."
  grep -q '^  digest: "\?sha256:' chart/values.yaml ||
    fail "No release yet. Merge the release branch that the CI pipeline made, run 'git pull', then try again. (For a quick test: make local)"
  # The cluster downloads the image without a login, so it must be public.
  image=$(sed -n 's/^  repository: //p' chart/values.yaml) digest=$(sed -n 's/^  digest: "\(.*\)"/\1/p' chart/values.yaml)
  if [[ $image == ghcr.io/* ]]; then
    path=${image#ghcr.io/}
    pull_token=$(curl -s "https://ghcr.io/token?scope=repository:$path:pull" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')
    curl -fsS -o /dev/null -H "Authorization: Bearer $pull_token" -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
      "https://ghcr.io/v2/$path/manifests/$digest" 2>/dev/null ||
      fail "The image is not public yet. On GitHub open your profile, then Packages, payments-api, Package settings, Change visibility, Public."
  fi
fi

if ! kind get clusters 2>/dev/null | grep -x "$CLUSTER" >/dev/null; then
  say "Creating the kind cluster '$CLUSTER'"
  kind create cluster --name "$CLUSTER" --config "${KIND_CONFIG:-infra/kind.yaml}" --wait 120s
fi

say "Installing the platform with Terraform"
terraform -chdir=infra init -input=false >/dev/null
gitops=true
[ $mode = local ] && gitops=false
terraform -chdir=infra apply -input=false -compact-warnings -auto-approve \
  -var "kube_context=kind-$CLUSTER" -var "gitops=$gitops"

say "Setting up secrets"
scripts/openbao.sh

if [ $mode = local ]; then
  say "Building and installing the app"
  docker build -q -t payments-api:dev app
  kind load docker-image payments-api:dev --name "$CLUSTER"
  k apply -n monitoring -k deploy/monitoring
  helm --kube-context "kind-$CLUSTER" upgrade --install payments chart -n payments \
    --set image.repository=docker.io/library/payments-api --set image.tag=dev --set image.digest=
else
  say "Handing over to Argo CD"
  k apply -f deploy/argocd/project.yaml
  k apply -f deploy/argocd/policies.yaml
  wait_for 300 "the security policies" k get validatingadmissionpolicybinding payments-allowed-images
  wait_for 300 "the signature policy" k get imagevalidatingpolicy payments-image-is-signed
  k apply -f deploy/argocd
fi

say "Waiting for the payments API"
wait_for 400 "the API deployment" k -n payments get deployment payments-api
k -n payments rollout status deployment/payments-api --timeout=400s
wait_for 200 "monitoring" k -n monitoring get deployment prometheus grafana
k -n monitoring rollout status deployment/prometheus --timeout=300s
k -n monitoring rollout status deployment/grafana --timeout=300s
if ! k -n payments get job payments-first-backup >/dev/null 2>&1; then
  say "Making the first backup"
  k -n payments create job --from=cronjob/payments-backup payments-first-backup
  k -n payments wait --for=condition=complete job/payments-first-backup --timeout=180s
fi
say "Ready. Next: make check, make open, make drill"
