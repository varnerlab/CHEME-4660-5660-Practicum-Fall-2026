# Advanced practicum

> **Does the fund you design hold up from the backtest to the stress test to a live market?**

You will build and compare two funds from the Advanced menu. You can test how a change in portfolio design, updated estimates, or the wheel affects the decision to paper trade a fund.

## Logistics

- The practicum opens **Tuesday, December 1, 2026**. Upload your ZIP to Canvas by **Saturday, December 19, 2026 at 11:59 PM ET**.
- You may submit early and revise with **New Attempt** on Canvas until the deadline. The teaching team runs the checker each evening and posts feedback.
- Your score comes from the checks and your interpretation of the results. A fund can lose money or miss a gate and earn full credit. The three tracks earn the same credit and the practicum has no Magic Points. [Grading rubric](../RUBRIC.md)

## Getting started

1. Install the packages and open a terminal in the practicum folder. [Setup instructions](../README.md#getting-started)
2. Set `TRACK.txt` to `advanced`. [Track file](../TRACK.txt)
3. Sketch the two funds you will compare and answer Question 1 before writing code. [Response file](../responses/Advanced.md)
4. Complete the nine functions in `src/Advanced.jl`, including the six Standard functions, `ewls_update`, `bab_weights`, and `wheel_next`. Replace each `error("Complete ...")` line with the code in the comment above it. Keep the function names and arguments. [Advanced starter](../src/Advanced.jl)
5. Edit the two example funds. Set `estimates` to `"updated"` for any fund that uses updated estimates. [Fund settings](../config/funds.toml)

## The Advanced menu

SPY is the exchange-traded fund that tracks the S&P 500.

| Sleeve | Choices |
|:--|:--|
| Equity | **Minimum variance** uses your list of tickers. The **utility basket** holds the stocks with the highest preference weights in each sector. **Betting against beta** buys low-beta stocks and sells short high-beta stocks. |
| Options | Use **covered calls**, **cash-secured puts**, **protective puts**, or **vertical spreads** from the Standard menu. The **wheel** sells a cash-secured put, writes covered calls on the shares bought at assignment, and returns to selling puts after the shares are called away. |
| Fixed income | **TLT** holds long-term US Treasury bonds. **SGOV** holds short-term Treasury bills. **USDG** is a stablecoin that the fund's books credit with a daily reward. |

- Choose fixed estimates fitted on the 2016–2024 prices or updated estimates of the single-index model. Updated estimates use exponentially weighted least squares to give recent trading days more weight.
- Betting against beta uses stocks that Alpaca marks shortable and easy to borrow.
- For a paper wheel, choose tickers that list weekly options.
- The `leverage` setting ranges from `1.0` to `2.0`.

[Available tickers](../data/universe.csv) · [Standard option choices](../4660/README.md#the-standard-menu)

## Step 1. Backtest both funds

Run both funds from January 2, 2025 through the last trading day in the supplied prices. Each fund starts with USD 100,000.

```text
julia --project=. --startup-file=no run.jl backtest
```

## Step 2. Stress test both funds

Run both funds on the same synthetic price paths. Each path is one year of trading days. The synthetic market model links the stocks through the market factor and correlated sector factors.

```text
julia --project=. --startup-file=no run.jl stress
julia --project=. --startup-file=no run.jl report
```

Open `results/FundReport.html`. The report compares the funds with SPY, cash earning the 3-month Treasury bill rate, each fund's equity tickers in equal weights, and a fund that rebalances to 60% SPY and 40% TLT each month.

Use the five **deployment gates** when you choose a fund for the paper test.

| Measure across the synthetic paths | Gate |
|:--|:--|
| Median Sharpe ratio | At least 0.30 |
| Median maximum drawdown, the largest fall from a prior peak on a path | At most 25% |
| Failure rate, the share of paths with a negative net present value, the value of terminal wealth discounted at the Treasury bill rate less the starting capital | At most 10% |
| Median terminal wealth, the median value at the end of the paths | At least the comparison fund's median terminal wealth |
| Conditional value at risk, the average loss on the worst 5% of paths, where a path's loss is minus its net present value | At most 20% of the starting capital |

When your fund uses updated estimates, the comparison fund runs the same design with fixed estimates. When your fund uses fixed estimates, the comparison fund is the 60% SPY and 40% TLT benchmark.

You can deploy a fund that fails a gate and explain that choice in Question 3.

## Step 3. Paper test one fund

Set `deploy` to the name of your chosen fund in `config/funds.toml`. Run on at least five distinct trading days, after 10:00 AM ET, in a fresh Alpaca paper account. Start early enough to see fills by Friday, December 18, the last trading day before the deadline. Your paper log needs a matched fill in each of the equity, fixed income, and options sleeves. [Paper-trading guide](../PAPER-TRADING.md)

Each run writes a ticket, the day's orders. You can place the orders from the terminal, without an AI assistant. This command writes the ticket and asks `y` or `n` before it sends each order.

```text
julia --project=. --startup-file=no run.jl paper --send
```

To place the orders with an AI assistant instead, write the ticket with this command. Then start Claude Code or Codex in the practicum folder and ask the assistant to place the orders in the ticket path that the command prints.

```text
julia --project=. --startup-file=no run.jl paper
```

A later paper run reads the fills from Alpaca. Run `report` again after the paper test so the fund report includes the paper results.

## Check and submit your work

1. Finish Questions 2 and 3, and cite numbers from `results/FundReport.html` in both answers. [Response file](../responses/Advanced.md)
2. Run the checker. Open `results/Report.md` to see the checks and any unfinished answer blocks.

   ```text
   julia --project=. --startup-file=no check_submission.jl
   ```

3. Build the submission ZIP.

   ```text
   julia --project=. --startup-file=no submit.jl
   ```

4. Upload `dist/practicum-submission.zip` to the practicum assignment on Canvas.
