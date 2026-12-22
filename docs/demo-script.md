# Two-minute demo recording

Record the screen with the dashboard on one side and a terminal on the other. On Windows, the Snipping Tool can record video (Windows key + Shift + R).

**Before recording**

1. Terminal 1: `make open`, then open <http://localhost:3000>.
2. Terminal 2: `make traffic`, and wait two minutes so that the charts fill up.
3. Terminal 3: type `make drill` but do not press Enter.

**While recording**

| Time | Show | Say |
| --- | --- | --- |
| 0:00 | Dashboard, all green | This is a payments service on Kubernetes. Payments are flowing, and the ledger adds up to zero. |
| 0:15 | Press Enter, then `y` | I am going to delete the production database and its disk. |
| 0:35 | The service turns red | Payments now fail. Clients get a clear "try again" answer, and a retry can never charge twice. |
| 0:50 | The alert in the terminal | Prometheus noticed within half a minute. |
| 1:00 | The service turns green | The newest backup is restored, and payments work again. |
| 1:15 | The report in the terminal | The drill measures everything: time to detect, time to recover, and exactly which payments were lost. |
| 1:35 | The CI page on GitHub | The same drill runs automatically for every change. |

Use the numbers from your own run. If a step takes longer on your computer, change the words, not the numbers.
