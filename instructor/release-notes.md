# CHEME 4660/5660 Fall 2026 Practicum

**How does the fund you design perform in a backtest, a stress test, and a live market?**

## Release 2026.3

This release updates release 2026.1. It adds commands that make the orders of the paper test easier to manage, fixes bugs in the paper test, the backtest, and the stress test, documents every setting, and shortens the fund report. The bug fixes can change the numbers in your report. The due date has not changed.

You can submit with either release, and you do not need to redo work that you did with release 2026.1. The teaching team grades each submission with the checker of the release that built it. The course [FAQ](https://varnerlab.org/CHEME-5660-CourseRepository-Fall-2026/dev/faq/questions/practicum-release-2026-3.html) explains the main changes.

### Move your work to this release

1. Download **Source code (zip)** under **Assets** and extract the archive into a new folder.
2. Copy these files from your old practicum folder to the same places in the new folder:
   - `TRACK.txt` and `config/funds.toml`;
   - your track file, `src/Standard.jl`, `src/Advanced.jl`, or `src/Expert.jl`;
   - your response file, `responses/Standard.md`, `responses/Advanced.md`, or `responses/Expert.md`;
   - the whole `logs/paper` folder, if you have started the paper test.

   Your old `config/funds.toml` has no `order_type` line, so its tickets use limit orders. To use market orders, add the line `order_type = "market"` below the `deploy` line. If you use an AI assistant, close it and start it again in the new folder, so that it uses the new order tools.

   If you ran the paper command today in the old folder, run `julia --project=. --startup-file=no run.jl paper` in the new folder before you run the report. That run records today's finished fills, leaves today's open orders working, and stops with a message that says what to run next. From the next trading day on, the paper command runs as usual.
3. Run the backtest, the stress test, and the report again in the new folder:

   ```text
   julia --project=. --startup-file=no run.jl backtest
   julia --project=. --startup-file=no run.jl stress
   julia --project=. --startup-file=no run.jl report
   ```

4. Update the numbers in your answers that come from the new report.

### What changed

**The fund report**
- The report is about half as long, and it shows the two funds side by side.
- The backtest charts and the stress fans plot each fund's net present value (NPV): the wealth discounted at the T-bill rate, less the starting capital of USD 100,000. The y axis of each chart fits its own lines.
- The backtest table adds the NPV on the last day of each fund and each benchmark. The stress table gives the median NPV of each fund, SPY, Equal weight, and 60/40. A note under the tables says what each benchmark holds.
- The stress fans draw the median and the middle 50% of SPY's paths as gray lines.
- The stress test now saves the T-bill discount of each day and SPY's paths, so the report needs stress results from this release. Run `julia --project=. --startup-file=no run.jl stress` again.
- The Margin calls and Option trades sections show only for a fund that borrows, has a margin call, or trades options.
- The Fund settings section shows each fund's settings as written in `config/funds.toml`, and marks the settings in which the two funds differ.
- The Paper test section counts tickets and the trading days they cover, and shows the wealth at the first and the last ticket, the numbers that Question 3 asks for. It lists every order of every ticket with its fill, or with its status in `logs/paper/sent.csv` until the paper command records the fill.
- The table that compared the model with the market is gone, and so is `data/model-vs-market.csv`.

**The paper test**
- Each ticket's title gives the date and the time the paper command wrote it, and the new `written` column of `logs/paper/books.csv` holds that time. The new `received` and `filled_at` columns of `logs/paper/fills.csv` give the times Alpaca received each order and filled it. A log from release 2026.1 gets the new columns, empty in its earlier rows.
- When you run the paper command a second time on the same trading day, the new ticket now holds the orders that take the account from its current positions to the fund's targets for that day, the stock and bond orders included. In release 2026.1, the second ticket held only the option orders.
- The new `julia --project=. --startup-file=no run.jl paper --send <ticket>` command sends a ticket that `run.jl paper` already wrote, until SPY first trades on the next trading day. The paper command prints this command with the ticket's path.
- The new `order_type` line in `config/funds.toml` makes every order of a ticket a limit order (`"limit"`, the default) or a market order (`"market"`).
- The new `julia --project=. --startup-file=no run.jl orders` command lists, cancels, and reprices the open orders, and changes an order to a market order. A changed order gets the tag of its ticket order with `-1`, `-2`, and so on added, and counts with its ticket order.
- The new file `logs/paper/sent.csv` records each order with a `prac-` tag that `run.jl paper --send` or `run.jl orders` sends, skips, or cancels, and each one that the AI assistant's order tools submit or replace. The row of a sent or canceled order gives Alpaca's status of the order, and the row of a refused order gives the reason. The `--send` prompt also accepts `yes`.
- The AI assistant's `replace_order` tool gives the new order the tag of its ticket order with `-1`, `-2`, and so on added, keeps the order's quantity, and refuses an order that has partly filled.
- Every date and time in `logs/paper` is New York time, whatever the time zone of your computer.
- The paper command waits up to 20 seconds for its cancels to finish before it reads the account, and stops when a cancel has not finished by then.
- A position outside `data/universe.csv` now stops the paper command with a message that names the position and tells you to close it in the Alpaca paper dashboard.

**The backtest and the stress test**
- An option on a ticker with `false` in the `weekly_options` column of `data/universe.csv` now expires on a monthly expiration, the third Friday of the month, as on Alpaca. Release 2026.1 gave these tickers weekly expirations.
- The wheel now records the assignment of a put that expires on the next trading day, and then sells calls.
- Bull-call and bear-put spreads are now sized with the bid-ask costs that their fills pay.
- A Standard or Advanced fund with `leverage = 1.0` now sizes each purchase of shares or USDG tokens to the cash it holds.
- The report lists every error and every dropped order before the other notes, and its maintenance requirement includes the full value of USDG.

**The Expert track**
- The `decide(...)` function gets a copy of the fund's `expert_settings` table, so a change to the table no longer stops `run.jl report`.
- The new `ticker_expirations(view, ticker)` function picks a ticker's expirations from `view.expirations` by the `weekly_options` column of `data/universe.csv`.
- Each test drops an option order with legs on two tickers, or with a leg whose expiration is not in `view.expirations` or is not after today.
- The backtest and the stress test stop when the `state` dictionary holds an entry that `logs/paper/state.toml` cannot hold, such as a `Float32`.

**The checks and the submission**
- Loading `config/funds.toml` stops when a Standard or Advanced fund holds no sleeve, or when the two funds have the same settings.
- The `julia --project=. --startup-file=no submit.jl` command stops when `results/FundReport.html` is missing, and adds `logs/paper/sent.csv` to the ZIP.
- The checker accepts the `config/defaults.toml` of every release.
- The submission ZIP holds `RELEASE.txt`, which names the release, so that the teaching team grades each submission with the checker of the release that built it.
- The check "Wealth recorded at the last paper run" is now named "Wealth recorded at the last ticket". It checks the same thing.

**The docs**
- The comments of `config/funds.toml` and the [fund settings](https://github.com/varnerlab/CHEME-4660-5660-Practicum-Fall-2026/blob/practicum-cheme-4660-5660-2026.3/4660/README.md#fund-settings) table list every setting of a Standard or Advanced fund's table, its default, and its allowed values.
- The comments of `config/defaults.toml` give the allowed values of each setting.
- The paper-trading guide, `PAPER-TRADING.md`, describes every file and column in `logs/paper`.
- The handouts, the guide, and the comments of the two settings files correct several statements, checked against the code. For example, the nightly check rejects a track file that defines any other function, an Expert fund cannot set `tickers`, and many of the AI assistant's other tools change the account.

## About the practicum

Download **Source code (zip)** under **Assets** and extract the archive. In
VS Code, open the extracted folder, which contains `Project.toml`,
`README.md`, and `check_submission.jl`. Begin with `README.md`, which links
the handout for each track: `4660/README.md` for the Standard track (CHEME
4660), `5660/README.md` for the Advanced track (CHEME 5660), and
`Expert/README.md` for the Expert track, which is open to both courses.

Install the packages with
`julia --project=. --startup-file=no -e "using Pkg; Pkg.instantiate()"`, then
follow your track's handout. Run
`julia --project=. --startup-file=no check_submission.jl` to check your work.
The starter functions are unfinished, so the checks fail at first.

The release includes the starter code for the three tracks, the daily prices
of the stocks and exchange-traded funds in the list of available tickers from
January 4, 2016 through November 24, 2026, the code that runs the funds, the
paper-trading guide and tools, the optional notebooks, the checks, the
submission checker, and the grading rubric. The reference solutions are not
included. Use Julia **1.12.7**.

**Release:** Tuesday, December 1, 2026.

**Due:** Saturday, December 19, 2026, at **11:59 PM ET** on Canvas.
