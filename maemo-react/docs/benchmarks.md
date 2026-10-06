# maemo-react benchmarks

Measured on a Nokia N810 (RX-44, Diablo-Turbo, n810-modern PREEMPT backport
kernel) with `examples/bench --auto`. One update every 50 ms from a timer,
timed from the click to the end of the paint (spec section 11).

## M1, measured on 2026-10-06

| Test | Governor | Total median | Total p95 | JS median | GTK median | Paint median |
| --- | --- | --- | --- | --- | --- | --- |
| Counter x100 | ondemand | 29.8 | 31.6 | 16 | 3.9 | 9.8 |
| Counter x100 | performance | 29.4 | 31.3 | 15.7 | 3.9 | 9.7 |
| List of 200 x10 | ondemand | 994.6 | 1154 | 824.1 | 84.6 | 84.9 |
| List of 200 x10 | performance | 990.5 | 1138.8 | 824.1 | 85.5 | 82.2 |

All times are in milliseconds. The CPU ran at 400 MHz in all four runs.

The probe (spec appendix A) measured the counter at 12.6 ms (400 MHz) and
31.8 ms (165 MHz), and the list at 635 ms.
