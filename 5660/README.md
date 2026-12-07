# Advanced practicum

> **How does the fund you design perform in a backtest, a stress test, and a live market?**

An angel investor has put USD 100,000 into your new proprietary trading firm. Before the firm trades the USD 100,000, the investor wants to know how your fund would have done on past prices, how it could do on markets we have not seen, and how it does when its orders fill at live prices. You will design two funds from the Advanced menu, backtest and stress test both funds, and then choose one fund to trade in an Alpaca paper account.

## Logistics

- The practicum opens **Tuesday, December 1, 2026**. Upload your ZIP to Canvas by **Saturday, December 19, 2026 at 11:59 PM ET**.
- You may submit early and revise with a **New Attempt** on Canvas until the deadline. The teaching team runs the checker each evening and posts feedback.
- Your score comes from the checks and your interpretation of the results. A fund can lose money or miss a gate and earn full credit. The three tracks earn the same credit and the practicum has no Magic Points. See the [grading rubric](../RUBRIC.md) for details.
- **Collaboration and AI:** Work in groups, discuss ideas, and use course materials, documentation, the internet, and AI tools as much as you like. You own what you submit, including any code or text that an AI tool writes for you. Submit your own work, run the paper test in your own Alpaca paper account, and do not share code or solutions.

## Getting started

1. Install the packages and open a terminal in the practicum folder. See the [setup instructions](../README.md#getting-started).
2. Open [`TRACK.txt`](../TRACK.txt), replace `standard` with `advanced`, and save the file.

## Design two funds

A fund can hold one, two, or three **sleeves**: an equity sleeve, an options sleeve, and a fixed income sleeve. You choose each sleeve from the Advanced menu, which adds betting against beta, updated estimates, and the wheel to the Standard menu. To leave out a sleeve, change its lines in that fund's table in `config/funds.toml`: for the equity sleeve, set `equity = "none"`, `equity_weight = 0.0`, and `tickers = []`; for the options sleeve, set `options = "none"`; and for the fixed income sleeve, set `fixed_income_weight = 0.0`.

| Sleeve | Choices |
|:--|:--|
| Equity | **Minimum variance** weights your list of tickers for low variance, with no short sales. The **utility basket** holds the stocks with the highest preference weights in each sector. **Betting against beta** buys low-beta stocks and sells short high-beta stocks. |
| Options | Use **covered calls**, **cash-secured puts**, **protective puts**, or **vertical spreads** from the Standard menu. The **wheel** sells a cash-secured put, writes covered calls on the shares bought at assignment, and returns to selling puts after the shares are called away. |
| Fixed income | **TLT** holds long-term US Treasury bonds. **SGOV** holds short-term Treasury bills. **USDG** is a stablecoin that earns the fund a daily reward. |

- Choose fixed estimates fitted on the 2016–2024 prices or updated estimates of the single-index model. Updated estimates use exponentially weighted least squares to give recent trading days more weight. To give a fund updated estimates, change the line `estimates = "fixed"` to `estimates = "updated"` in that fund's table in `config/funds.toml`.
- Betting against beta sells stocks short, so list only stocks with `true` in the `shortable` and `easy_to_borrow` columns of the [list of available tickers](../data/universe.csv). Betting against beta needs at least two tickers, and an empty `tickers` list uses every stock with `true` in both columns, except the wheel's tickers.
- To sell options that expire in about a week, change the line `days_to_expiration = 30` to `days_to_expiration = 7` in the wheel fund's table. A wheel ticker cannot also be one of the fund's tickers. Choose wheel tickers with `true` in the `weekly_options` column of the [list of available tickers](../data/universe.csv), because the paper command stops on a day when a wheel ticker has no tradable option that expires within 10 days.
- The `leverage` setting in each fund's table of `config/funds.toml` ranges from `1.0` to `2.0` and multiplies the equity sleeve's share of the fund. A fund that borrows or sells short follows the [margin rules](../PAPER-TRADING.md#margin-and-fixed-income).

See the list of [available tickers](../data/universe.csv), the [Standard menu](../4660/README.md#design-two-funds), and the [fund settings](../4660/README.md#fund-settings), which list every setting of a fund's table, its allowed values, and the pick days of the equity and fixed income sleeves.

Choose two funds that differ in the settings you want to test.

1. Sketch the two funds and answer Question 1 before you write code. See the [response file](../responses/Advanced.md).
2. Complete the nine functions in [`src/Advanced.jl`](../src/Advanced.jl): the six Standard functions, `ewls_update(...)` for updated estimates, `bab_weights(...)` for betting against beta, and `wheel_next(...)` for the wheel. Replace each `error("Complete ...")` line with the code in the comment above it. Keep the function names and arguments, and add no other functions, because the teaching team's nightly check rejects a file that defines any other function.
3. Edit the two example funds in [`config/funds.toml`](../config/funds.toml) to choose the sleeves, the tickers, and each sleeve's share of the fund.

## Step 1. Backtest both funds

Now that you have designed the two funds, it's time to backtest them. How would each fund have done on the real market? The backtest runs both funds from January 2, 2025 through the last trading day of the supplied prices, one trading day at a time, as if we had traded them. Each fund starts with USD 100,000.

```text
julia --project=. --startup-file=no run.jl backtest
julia --project=. --startup-file=no run.jl report
```

Open `results/FundReport.html` in a web browser and read the **Backtest** section. To open the report, double-click the file in Finder or File Explorer. The report compares each fund with four benchmarks: SPY, the exchange-traded fund that tracks the S&P 500; cash earning the 3-month Treasury bill rate; the fund's equity tickers in equal weights (every stock in the list of available tickers, for a fund with no equity tickers); and a fund that rebalances to 60% SPY and 40% TLT each month.

A backtest runs on the one price history we have. With different prices, the same fund could end with more or less wealth. We'll explore that uncertainty with a stress test.

## Step 2. Stress test both funds

How could each fund do on markets we have not seen? The stress test runs both funds on the same 200 synthetic markets. Each synthetic market starts at the last day of the supplied prices and runs for one year of trading days. The synthetic market model links the stocks through the market factor and correlated sector factors. Each synthetic market gives one path of each fund's wealth.

```text
julia --project=. --startup-file=no run.jl stress
julia --project=. --startup-file=no run.jl report
```

The **Stress test** section of the report shows the range of each fund's net present value (NPV) across the paths. The NPV on a day is the wealth on that day, discounted at the Treasury bill rate, less the starting capital of USD 100,000. A negative NPV at the end of a path means the fund ended with less than the same USD 100,000 invested in Treasury bills. The investor judges each fund with five **deployment gates**. The gates test the typical outcome, how often the fund fails, and how much the fund loses on the worst paths.

| Measure across the synthetic paths | Gate |
|:--|:--|
| Median Sharpe ratio | At least 0.30 |
| Median maximum drawdown, the largest fall from a prior peak on a path | At most 25% |
| Failure rate, the share of paths with a negative NPV | At most 10% |
| Median terminal wealth, the median value at the end of the paths | At least the comparison fund's median terminal wealth |
| Conditional value at risk (CVaR), the average loss on the worst 5% of paths, where a path's loss is minus its NPV | At most 20% of the starting capital |

When your fund uses updated estimates, the comparison fund is the same fund with fixed estimates. When your fund uses fixed estimates, the comparison fund is the 60% SPY and 40% TLT benchmark.

Answer Question 2 with the gate results in the **Stress test** section. You can deploy a fund that fails a gate and make the case to the investor in Question 3.

The backtest command saves its results in `results/backtest.jld2`, and the stress command saves its results in `results/stress.jld2`. The report command reads both files and writes `results/FundReport.html`. After you change `config/funds.toml` or `src/Advanced.jl`, run the backtest and the stress test again before the report. The report stops and names the command to run when a saved result comes from other fund settings.

Both tests use past or synthetic prices. Before the firm trades the USD 100,000, you will trade one fund in a paper account at live market prices.

## Step 3. Paper test one fund

Pick one of your two funds. How does that fund do when its orders fill at live market prices?

An Alpaca paper account fills each order with simulated money. Set the `deploy` line of `config/funds.toml` to the name of your chosen fund, such as `"fund_a"`. Run the paper test on at least five distinct trading days, after 10:00 AM ET, in a fresh Alpaca paper account. Start early enough to see fills by Friday, December 18, the last trading day before the deadline. See the [paper-trading guide](../PAPER-TRADING.md) for more information.

Each time you run the paper command, the command writes a ticket: the fund's orders. Your paper test needs at least one filled order from a ticket, in any sleeve of the fund. The `order_type` line in `config/funds.toml` makes every order of the ticket a limit order (`"limit"`, the default) or a market order (`"market"`). You can place the orders from the terminal, without an AI assistant. This command writes the ticket and asks `y` or `n` before it sends each order.

```text
julia --project=. --startup-file=no run.jl paper --send
```

To place the orders with an AI assistant instead, write the ticket with this command. Then start Claude Code or Codex in the practicum folder and ask the assistant to place the orders in the ticket path that the command prints. The command also prints the command that sends the same ticket from the terminal.

```text
julia --project=. --startup-file=no run.jl paper
```

To list, cancel, or reprice the open orders of your tickets, or to change an order to a market order, use the commands in the [paper-trading guide](../PAPER-TRADING.md#change-or-cancel-an-open-order).

Each time you run the paper command, the command reads the fills of the earlier tickets from Alpaca, so the fills of your last ticket count only after you run the paper command once more. Then run `julia --project=. --startup-file=no run.jl report` again and read the **Paper test** section, which shows the paper fills and the fund's wealth. Answer Question 3 with numbers from the **Stress test** and **Paper test** sections.

## Check and submit your work

1. Run the checker. Open `results/Report.md` to see the checks and any questions you have not answered yet.

   ```text
   julia --project=. --startup-file=no check_submission.jl
   ```

2. Build the submission ZIP.

   ```text
   julia --project=. --startup-file=no submit.jl
   ```

   The ZIP holds `TRACK.txt`, `config/funds.toml`, `src/Advanced.jl`, `responses/Advanced.md`, `results/FundReport.html`, and `RELEASE.txt`, which names the practicum release. It also holds each of these files that exists: `results/backtest.jld2`, `results/stress.jld2`, `results/Report.md`, and the files of `logs/paper`: `books.csv`, `fills.csv`, `ledger.csv`, `sent.csv`, `state.toml`, and each ticket. The command stops when `results/FundReport.html` is missing, or when the practicum folder holds a file named `apidata.toml`. The command copies the files as they are, so run the checker and the report first.

3. Upload `dist/practicum-submission.zip` to the practicum assignment on Canvas.
