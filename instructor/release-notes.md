# CHEME 4660/5660 Fall 2026 practicum release

Release target is Tuesday, December 1, 2026. The assignment is due Saturday,
December 19, 2026, at 11:59 PM ET.

The student ZIP contains the three track handouts, fixed market data, Julia
environment, fund runner, submission checker, optional notebooks, and the
paper broker tools. The ZIP opens on Standard. Advanced and Expert use the
same backtest, stress test, paper test, and report.

Before publishing, run the authorized paper-account checks. The release
ships the price panel pulled on November 25, 2026, which ends on November
24, 2026. We did not refresh it after the November 30 close. Each paper run
fetches the daily bars after the stored prices end, and the estimates and
the generator are fitted on 2016-2024, so the three trading days after
November 24 change neither the paper test nor the fits. Run
`python3 instructor/validate_release.py` on the release commit and use the
validated student ZIP for the release.
The Canvas description is in `instructor/canvas-assignment-description.html`.
