# Expert practicum

> **Does the fund you design hold up from the backtest to the stress test to a live market?**

This track is open to both courses. You will design one strategy and compare two funds that use the strategy. Change at least one setting so you can see what the change does to both tests.

## Logistics

- The practicum opens **Tuesday, December 1, 2026**. Upload your ZIP to Canvas by **Saturday, December 19, 2026 at 11:59 PM ET**.
- You may submit early and revise with **New Attempt** on Canvas until the deadline. The teaching team runs the checker each evening and posts feedback.
- Your score comes from the checks and your interpretation of the results. A fund can lose money or miss a gate and earn full credit. The three tracks earn the same credit and the practicum has no Magic Points. [Grading rubric](../RUBRIC.md)

## Getting started

1. Install the packages and open a terminal in the practicum folder. [Setup instructions](../README.md#getting-started)
2. Set `TRACK.txt` to `expert`. [Track file](../TRACK.txt)
3. Sketch the two funds you will compare and answer Question 1 before writing code. [Response file](../responses/Expert.md)
4. Start with the example in `src/Expert.jl`. Replace `error("Complete decide: ...")` with the example block, then adapt `decide` to your strategy. Keep the function signature. [Expert starter](../src/Expert.jl)
5. Replace the two menu funds with the two Expert examples at the bottom of `config/funds.toml`. Keep `design = "expert"` and give the two funds different values in their `expert_settings` tables. [Fund settings](../config/funds.toml)

## Design your strategy

Every test calls `decide` on each trading day with the market view, the fund's books, the fund's `expert_settings` table, and a state table that can keep values between trading days. Return a list of orders for that day. Set each fund's values in its `expert_settings` table, so both funds run the same function. [Order, book, and market view types](../src/Types.jl)

The fund you deploy must trade all three sleeves, because the paper test needs a matched fill in each sleeve. The supplied example holds only SPY, which tracks the S&P 500, and TLT, which holds long-term US Treasury bonds, so add an option position to the fund you deploy.

| Sleeve | What your strategy can trade |
|:--|:--|
| Equity | Stocks or exchange-traded funds from the supplied universe. Short stock positions use stocks that Alpaca marks shortable and easy to borrow. |
| Options | Up to four legs in a structure on a ticker in the universe, with a listed expiration. Cover each short call and secure each short put. A long leg can cover a short leg of a spread, subject to the collateral check. |
| Fixed income | TLT, SGOV, or USDG. |

Use today's view and the history through today. Size positions to fit the fund's cash and collateral, with gross stock value at most `2.0` times the fund's equity. A dropped order fails the checker's backtest and quick stress test checks, so `decide` must return only orders that pass the order checks. The report records each dropped order and its reason. [Available tickers](../data/universe.csv) · [Order checks](../src/Menu.jl)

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

Open `results/FundReport.html`. The report compares the funds with SPY, cash earning the 3-month Treasury bill rate, each fund's equity tickers in equal weights, and a fund that rebalances to 60% SPY and 40% TLT each month. For the Expert examples, the equal-weight benchmark holds every stock in the universe.

Use the five **deployment gates** when you choose a fund for the paper test.

| Measure across the synthetic paths | Gate |
|:--|:--|
| Median Sharpe ratio | At least 0.30 |
| Median maximum drawdown, the largest fall from a prior peak on a path | At most 25% |
| Failure rate, the share of paths with a negative net present value, the value of terminal wealth discounted at the Treasury bill rate less the starting capital | At most 10% |
| Median terminal wealth, the median value at the end of the paths | At least the median for the 60% SPY and 40% TLT benchmark |
| Conditional value at risk, the average loss on the worst 5% of paths, where a path's loss is minus its net present value | At most 20% of the starting capital |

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

1. Finish Questions 2 and 3, and cite numbers from `results/FundReport.html` in both answers. [Response file](../responses/Expert.md)
2. Run the checker. Open `results/Report.md` to see the checks and any unfinished answer blocks.

   ```text
   julia --project=. --startup-file=no check_submission.jl
   ```

3. Build the submission ZIP.

   ```text
   julia --project=. --startup-file=no submit.jl
   ```

4. Upload `dist/practicum-submission.zip` to the practicum assignment on Canvas.
