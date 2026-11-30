# CHEME 4660/5660 Fall 2026 Practicum

**Does the fund you design hold up from the backtest to the stress test to a live market?**

Download **Source code (zip)** under **Assets** and extract the archive. In
VS Code, open the extracted folder, which contains `Project.toml`,
`README.md`, and `check_submission.jl`. Begin with `README.md`, which links
the handout for each track: `4660/README.md` for the Standard track (CHEME
4660), `5660/README.md` for the Advanced track (CHEME 5660), and
`Expert/README.md` for the Expert track, which is open to both courses. Set
`TRACK.txt` to `standard`, `advanced`, or `expert`.

Install the packages with
`julia --project=. --startup-file=no -e "using Pkg; Pkg.instantiate()"`, then
follow your track's handout. Run
`julia --project=. --startup-file=no check_submission.jl` to check your work.
The starter functions are unfinished, so the checks fail at first.

The release includes the starter code for the three tracks, the daily prices
of the stocks and exchange-traded funds in the universe from January 4, 2016
through November 24, 2026, the fund runner, the paper-trading guide and tools,
the optional notebooks, the checks, the submission checker, and the grading
rubric. The reference solutions are not included. Use Julia **1.12.7**.

**Release:** Tuesday, December 1, 2026.

**Due:** Saturday, December 19, 2026, at **11:59 PM ET** on Canvas.
