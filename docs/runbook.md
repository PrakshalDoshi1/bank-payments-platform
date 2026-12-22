# Runbook

What to do when an alert fires. All commands assume `kubectl config use-context kind-bank`. If `kubectl` is not installed, use `.tools/kubectl`.

## PaymentsDown

No API pod can use the database. Payments are failing.

1. See what is broken:

   ```bash
   kubectl -n payments get pods,pvc
   kubectl -n payments logs payments-db-0 -c postgres --tail=30
   kubectl -n payments logs deployment/payments-api -c api --tail=30
   ```

2. Pick the matching case:

   | What you see | What to do |
   | --- | --- |
   | `payments-db-0` is stuck in `Init` | OpenBao is probably locked, which happens after a restart. Run `make resume`. |
   | `payments-db-0` is running and the API log says `UndefinedTable` | The database is empty. Restore the backup, below. |
   | `payments-db-0` keeps restarting | Read its log. If the data is damaged, delete the disk and restore, below. |
   | API pods are missing | `kubectl -n payments describe replicaset` shows the reason. If the image was refused, undo the release: revert its merge commit on GitHub. |

### Restore the newest backup

This replaces the current data. Payments made after the backup are lost.

```bash
# Only if the disk is damaged: start again with an empty one.
kubectl -n payments delete pvc data-payments-db-0 --wait=false
kubectl -n payments delete pod payments-db-0

kubectl -n payments wait --for=condition=Ready pod/payments-db-0 --timeout=180s
kubectl -n payments create job --from=cronjob/payments-restore restore-now
kubectl -n payments wait --for=condition=complete job/restore-now --timeout=180s
kubectl -n payments logs job/restore-now
```

Then run `make check`. It confirms that payments work and that the ledger adds up to zero.

## PaymentsErrors

More than 1% of requests fail, but the service is not fully down.

1. `kubectl -n payments logs deployment/payments-api -c api --tail=50` and look for `"level": "error"`.
2. If it started right after a release, undo the release: revert its merge commit on GitHub. Argo CD puts the old image back.

## PaymentsSlow

5% of requests take longer than half a second.

1. `kubectl -n payments describe pod -l app=payments-db` and check for restarts or a memory limit.
2. If traffic grew, raise `replicas` in `chart/values.yaml` through a pull request.

## LedgerOutOfBalance

Money appeared or disappeared. Treat this as the most serious alert.

1. Stop payments, so that nothing else changes: set `replicas: 0` in `chart/values.yaml` through a pull request. A manual change would be undone by Argo CD.
2. Find the payments that do not add up:

   ```bash
   kubectl -n payments exec payments-db-0 -c postgres -- psql -U postgres -d payments -c \
     "SELECT payment_id, sum(amount_cents) FROM bank.ledger_entries GROUP BY 1 HAVING sum(amount_cents) <> 0"
   ```

3. Do not edit entries. Correct mistakes with a new, opposite payment, so that the history stays complete.

## BackupTooOld

The last good backup is more than 40 minutes old.

1. `kubectl -n payments get jobs` and read the log of the failed one: `kubectl -n payments logs job/NAME`.
2. Make one now: `kubectl -n payments create job --from=cronjob/payments-backup backup-now`.
