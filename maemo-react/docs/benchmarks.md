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

All times are in milliseconds. The CPU ran at 400 MHz in all four runs. The
"list" rows have n=10, so the p95 is the same as the maximum.

The benchmark load keeps the `ondemand` governor at the top clock. The
`ondemand` and `performance` rows are therefore one measurement, made twice.

The first paint is done before the loop starts: the benchmark waits 500 ms and
calls `flushPaint()`. Spec section 11 says to start after the first
`expose-event`. The result is the same on the tablet.

The recorded rows use the old sampling: `cpu()` ran once after the loop, not
during it. The table does not change, because the clock was at 400 MHz. Run
the tablet again to record the new sampling.

## Comparison with the probe

The probe (spec appendix A) is the React 18 prototype on the same N810. All
values are in milliseconds.

| Measure | Probe | M1, 400 MHz | Ratio |
| --- | --- | --- | --- |
| Counter, total | 12.6 | 29.8 | 2.4 |
| Counter, JavaScript | 5.8 | 16 | 2.8 |
| Counter, GTK setters | 0.4 | 3.9 | about 10 |
| Counter, layout and paint | 6.4 | 9.8 | 1.5 |
| List of 200, total | 635 | 994.6 | 1.6 |
| List of 200, JavaScript | 510 | 824.1 | 1.6 |
| List of 200, GTK setters | 59 | 84.6 | 1.4 |
| List of 200, layout and paint | 65 | 84.9 | 1.3 |

The probe's counter rows are at 400 MHz. The spec gives no clock for the probe's list rows; under load, ondemand probably held 400 MHz.

The probe measured the counter at 31.8 ms at 165 MHz. The probe ratio between
400 and 165 MHz is 2.5.

The spec asks that a simple update paints in less than 50 ms at 165 MHz. This
target is NOT measured. All four runs used 400 MHz. If the 2.5 ratio holds, the
counter takes about 75 ms at 165 MHz. That is over the target.

The M1 runtime is slower than the probe in every row. The gap is largest in
the GTK setters of the counter (about 10 times).

## Open items for M2b

1. Run `examples/bench --auto` on the tablet at `ondemand` and at 165 MHz
   (`userspace`), with the modes `counter`, `list`, `tree` and `tree1`, and
   record the results. The M2a code is ready; the tablet was offline when M2a
   was built.
2. Find the cause of the gap to the probe. The candidates are:
   - react-reconciler 0.34 in the interpreter (the probe used React 18).
   - the allocations of `applyProps` at each update.
   - the layout of the label after each text change.
3. Time `js_set` alone on the tablet.
4. If `tree` (200 `listStore.set` calls at each step) is still far from the
   probe's list, add a `listStore.setRow` helper that sets a whole row in one
   call, and measure again.
5. `bridgeTime()` counts a signal handler twice when the handler runs inside a
   helper that is not marked "emits". This affects only the GTK column, and
   only if a handler is connected to `show` or `hide`.
