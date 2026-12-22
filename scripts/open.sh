#!/usr/bin/env bash
# Makes the web pages available on this computer until you press Ctrl+C.
source "$(dirname "$0")/lib.sh"
trap stop_forwards EXIT
forward payments payments-api 8080 80
forward monitoring grafana 3000 3000
forward monitoring prometheus 9090 9090
forward monitoring alertmanager 9093 9093
# In a codespace, each port has its own web address that only you can open.
address() {
  if [ -n "${CODESPACE_NAME:-}" ]; then
    echo "https://$CODESPACE_NAME-$1.${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-app.github.dev}"
  else
    echo "${2:-http}://localhost:$1"
  fi
}
echo "Dashboard      $(address 3000)"
echo "Prometheus     $(address 9090)/alerts"
echo "Alertmanager   $(address 9093)"
echo "Payments API   $(address 8080)/healthz"
if k -n argocd get service argocd-server >/dev/null 2>&1; then
  forward argocd argocd-server 8443 443
  echo "Argo CD        $(address 8443 https) (a warning about the certificate is expected on localhost)"
  echo "               user: admin"
  echo "               password: $(k -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)"
fi
echo "Press Ctrl+C to stop."
wait
