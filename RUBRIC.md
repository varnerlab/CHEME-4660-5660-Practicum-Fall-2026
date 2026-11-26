# Practicum grading rubric

The checker runs the public checks for your track and writes
[results/Report.md](results/Report.md). The teaching team reruns the checks
with the supplied defaults and reads your three answers.

| Score | Standard (13 checks) | Advanced (16 checks) | Expert (8 checks) |
|:--|:--|:--|:--|
| 0 | 0 pass | 0 pass | 0 pass |
| 1 | 1–6 pass | 1–8 pass | 1–4 pass |
| 2 | 7–12 pass | 9–15 pass | 5–7 pass |
| 3 | All pass | All pass | All pass |
| 4 | All pass and all three answers are complete | All pass and all three answers are complete | All pass and all three answers are complete |

The Standard and Advanced tracks have one check per part. The Expert track
checks that `decide` returns valid orders. On every track, the checker
reads two valid funds and their deployment choice and runs both funds through
the backtest and a quick stress test. On the Expert track, a dropped order
fails the backtest and quick stress test checks. The paper checks look for the two logs,
five distinct trading days, a matched fill in each sleeve, and the last
recorded fund value.

The five deployment gates give evidence for your fund choice. A failed gate
can support a complete answer when you explain what caused the result and
cite the numbers. There are no Magic Points.

An untouched starter earns zero. A missing, empty, or unreadable submission
receives a Frozen Zero.
