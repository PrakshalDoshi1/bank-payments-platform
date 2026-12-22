# How this maps to Canadian bank rules

Banks in Canada follow [Guideline B-13, Technology and Cyber Risk Management](https://www.osfi-bsif.gc.ca/Eng/Docs/B13-final.pdf), from the federal regulator, OSFI. This page links parts of the guideline to controls in this project. It is a learning exercise, not a compliance claim.

| B-13 section | What it asks for | What this project does | How to see it |
| --- | --- | --- | --- |
| 2.5.1 Change management | Production changes are documented, assessed, tested and approved | CI runs the tests and a full installation for every change. A new image goes live only through a release pull request. Argo CD deploys only the main branch | Merged pull requests, and Argo CD history |
| 2.5.2 Segregation of duties | The same person cannot develop, authorize and release a change | The pipeline cannot deploy, and an image not signed by it is refused. **Simulated:** one person owns this repository, so there is no second approver | [ci.yaml](../.github/workflows/ci.yaml), [signed-images.yaml](../deploy/policies/signed-images.yaml) |
| 2.5.3 Traceability | Change records are complete and cannot be tampered with | A running image has a digest. The digest leads to a release commit, a signature and a pipeline run | `git log chart/values.yaml` |
| 2.6 Patch management | Patches are tested and applied in time | CI stops on serious vulnerabilities that have a fix. Images take security updates when built | The `image` job in CI |
| 2.9.3 Disaster recovery | Recovery is tested against severe but plausible scenarios | `make drill` destroys the database and its disk, restores it and records the times. CI repeats it on every change | [Last report](drill-report.md) |
| 3.2.7 Access | Least privilege, and credentials kept in a secure vault | Each workload has its own identity, database user and OpenBao policy. Reads of secrets are logged | `make check`, and `kubectl -n openbao logs openbao-0` |

The ledger adds two controls that auditors look for: payments and ledger entries can be added but not changed or deleted, and an alert fires if the ledger stops adding up to zero.
