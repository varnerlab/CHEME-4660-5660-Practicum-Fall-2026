# Practicum grading rubric

The checker runs the checks for your track and writes the results to
`results/Report.md`. The teaching team reruns the same checks with the settings
in the supplied `config/defaults.toml` and reads your three answers.

| Score | Standard (13 checks) | Advanced (16 checks) | Expert (8 checks) |
|:--|:--|:--|:--|
| 0 | 0 pass | 0 pass | 0 pass |
| 1 | 1–6 pass | 1–8 pass | 1–4 pass |
| 2 | 7–12 pass | 9–15 pass | 5–7 pass |
| 3 | All pass | All pass | All pass |
| 4 | All pass and all three answers are complete | All pass and all three answers are complete | All pass and all three answers are complete |

An answer is complete when it answers each part of its question and the
numbers it cites match your fund report, `results/FundReport.html`.

Every track has these seven checks:

- Two valid funds and a deployment choice
- Both funds run the backtest
- Both funds run the quick stress test
- Paper test files exist in logs/paper
- Five distinct paper trading days
- A filled ticket order in each sleeve
- Wealth recorded at the last paper run

The quick stress test runs both funds on 10 synthetic markets in place of 200.

The Standard track adds one check for each of its six functions, and the
Advanced track adds one for each of its nine. The Expert track adds one check
that `decide(...)` returns valid orders. On the Expert track, the backtest and
the stress test drop any order that `check_orders(...)` rejects, and a dropped order also
fails the backtest and quick stress test checks.

The five deployment gates give evidence for your fund choice. A failed gate
can support a complete answer when you explain what caused the result and
cite the numbers. There are no Magic Points.

An untouched starter earns zero. A missing, empty, or unreadable submission
receives a Frozen Zero.
