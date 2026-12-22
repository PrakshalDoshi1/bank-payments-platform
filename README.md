# Bank payments platform

A small payments service on Kubernetes, released and operated the way a bank has to do it: every release is approved and traceable, only signed images run, each part can reach only what it needs, and recovery is tested.

This is a personal project. It runs in a free GitHub codespace or on a laptop, and all accounts and payments are made up.

![ci](https://github.com/PrakshalDoshi1/bank-payments-platform/actions/workflows/ci.yaml/badge.svg)

![The dashboard during a disaster drill: payments fail for about 30 seconds, then recover](docs/images/dashboard.png)

*The dashboard during a drill. The database and its disk were destroyed on purpose. Failed requests are orange.*

## How a change reaches the cluster

```mermaid
flowchart LR
  dev[Pull request] --> ci[CI: tests, image scan,<br/>full run on a test cluster]
  ci --> merge[Merge to main]
  merge --> sign[Build and sign the image]
  sign --> release[Release pull request<br/>with the image digest]
  release --> approve[A person merges it]
  approve --> argo[Argo CD updates<br/>the cluster from Git]
  argo --> gate{Kyverno:<br/>signed by CI?}
  gate -->|yes| run[Runs]
  gate -->|no| refuse[Refused]
```

The pipeline has no access to the cluster. It can only propose a release. Argo CD, inside the cluster, reads the approved state from Git and undoes manual changes.

## What it shows

| Topic | How | Where |
| --- | --- | --- |
| Correct payments | Double-entry ledger, safe retries, no overdraft under parallel load, records that cannot be edited | [app](app) |
| Kubernetes | Helm chart, probes, disruption budget, quotas, "restricted" pod security | [chart](chart), [infra](infra) |
| Network | Everything is blocked unless a rule allows it | [networkpolicies.yaml](chart/templates/networkpolicies.yaml) |
| Secrets | OpenBao gives each workload only its own passwords, through short-lived tokens. No secrets in Git or in Kubernetes Secrets | [openbao.sh](scripts/openbao.sh) |
| Supply chain | Trivy scan, Cosign signature, Kyverno check, images pinned by digest | [ci.yaml](.github/workflows/ci.yaml), [policies](deploy/policies) |
| GitOps | Argo CD, limited to this repository and two namespaces | [argocd](deploy/argocd) |
| Monitoring | Prometheus alerts and a Grafana dashboard, with a runbook for each alert | [monitoring](deploy/monitoring), [runbook](docs/runbook.md) |
| Recovery | Backup every 15 minutes, and a measured drill that destroys the database | [drill.sh](scripts/drill.sh), [last report](docs/drill-report.md) |

[How this maps to Canadian bank rules](docs/bank-rules.md) links each control to the federal guideline it follows, and says what is only simulated.

## Try it

The easiest way needs only a browser: open the repository in [GitHub Codespaces](https://codespaces.new/PrakshalDoshi1/bank-payments-platform). It uses your own free monthly hours.

To run it on your computer instead, you need Linux or WSL with Docker, `make`, `curl`, `unzip` and `openssl`, and about 4 GB of free memory.

```bash
make tools    # downloads kind, kubectl, Helm and Terraform into this folder
make local    # creates a kind cluster called "bank" and installs everything
make check    # proves that the payment and security rules work
make drill    # destroys the database, restores it, and measures the time
make open     # prints the web addresses of the dashboard and the other pages
make resume   # starts it again after a restart
make down     # deletes the cluster
```

`make local` skips Argo CD and the signature check. For the full setup, fork the repository, run `make configure`, push, merge the release that the pipeline proposes, and run `make up`.

## Limits

- One PostgreSQL server. Payments made after the last backup are lost in a disaster. A bank would stream every change to a second server.
- Traffic inside the cluster is not encrypted. A bank would add TLS.
- OpenBao has a single unlock key, stored next to the cluster. A bank would split the key between people or use a hardware module.
- Alerts are shown but not sent to anyone.
- Balances are added up from the whole ledger on each request, which is simple and correct but would be slow with millions of payments.
