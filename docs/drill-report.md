# Disaster drill report

Written by `make drill` on 2026-12-22 at 07:16 UTC. The outage was caused on purpose, in a local cluster with made-up data.

| Measure | Result |
| --- | --- |
| What was destroyed | The database pod and its disk |
| Time until the alert | 24 seconds |
| Time until payments worked again | 30 seconds |
| Payments before the outage | 26 |
| Payments restored from the backup | 23 |
| Payments lost (made after the backup) | 3 |
| Ledger adds up to zero after the restore | Yes |

The lost payments show the limit of this design: anything newer than the last backup is gone.
Backups run every 15 minutes, so up to 15 minutes of payments could be lost.
A real bank would also stream every change to a second database.
