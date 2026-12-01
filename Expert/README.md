# Expert practicum

> **How does the fund you design perform in a backtest, a stress test, and a live market?**

An angel investor has put USD 100,000 into your new proprietary trading firm. Before the firm trades the USD 100,000, the investor wants to know how your fund would have done on past prices, how it could do on markets we have not seen, and how it does when its orders fill at live prices. You will design one strategy and run it as two funds with different settings, backtest and stress test both funds, and then choose one fund to trade in an Alpaca paper account. This track is open to both courses.

## Logistics

- The practicum opens **Tuesday, December 1, 2026**. Upload your ZIP to Canvas by **Saturday, December 19, 2026 at 11:59 PM ET**.
- You may submit early and revise with a **New Attempt** on Canvas until the deadline. The teaching team runs the checker each evening and posts feedback.
- Your score comes from the checks and your interpretation of the results. A fund can lose money or miss a gate and earn full credit. The three tracks earn the same credit and the practicum has no Magic Points. See the [grading rubric](../RUBRIC.md) for details.
- **Collaboration and AI:** Work in groups, discuss ideas, and use course materials, documentation, the internet, and AI tools as much as you like. You own what you submit, including any code or text that an AI tool writes for you. Submit your own work, run the paper test in your own Alpaca paper account, and do not share code or solutions.

## Getting started

1. Install the packages and open a terminal in the practicum folder. See the [setup instructions](../README.md#getting-started).
2. Open [`TRACK.txt`](../TRACK.txt), replace `standard` with `expert`, and save the file.

## Design your strategy

Every test calls the `decide(...)` function on each trading day with the market view, the fund's books, the fund's `expert_settings` table, and a `state` dictionary that keeps values from one trading day to the next. The market view holds today's prices, the price history, the T-bill rate, the listed option expirations, and the single-index estimates of each ticker. The fund's books are its record of cash, shares, USDG tokens, and option positions. Return a list of orders for that day. Set each fund's values in its `expert_settings` table in `config/funds.toml`, so both funds run the same function. See the `MarketView`, `Book`, and `Order` types in [`src/Types.jl`](../src/Types.jl).

The `decide(...)` function can use any picking rule, which chooses the stocks to hold, and any weighting rule, which splits the money among them. Two supplied functions build on the single-index estimates in the market view. The `gamma_scores(...)` function gives the preference weight of each ticker, and the `gamma_basket(...)` function picks the stocks with the highest preference weights in each sector. The `gamma_scores(...)` function also takes `β_floor`, the lower bound on the magnitude of the market sensitivity β in the preference weight, and `config/defaults.toml` sets `β_floor` to `0.1`. See both functions in [`src/Menu.jl`](../src/Menu.jl).

The fund you deploy to the paper test must trade all three sleeves, because the paper test needs a fill in each sleeve. The supplied example trades all three: it holds SPY, the exchange-traded fund that tracks the S&P 500, and TLT, which holds long-term US Treasury bonds, and it sells covered calls on its TLT shares.

| Sleeve | What your strategy can trade |
|:--|:--|
| Equity | Stocks or exchange-traded funds from the list of available tickers. Sell short only stocks with `true` in the `shortable` and `easy_to_borrow` columns of that list. |
| Options | An option order of up to four legs on one ticker from the list, with a listed expiration. Cover each short call and secure each short put. A long option of the same kind and expiration can cover a short option, as in a spread, and the fund sets aside collateral for the most the spread can lose. |
| Fixed income | TLT, SGOV, or USDG. |

Use only the prices through today. Size positions to fit the fund's cash and collateral, with gross stock value at most `2.0` times the fund's equity. A fund that borrows or sells short follows the [margin rules](../PAPER-TRADING.md#margin-and-fixed-income). The `check_orders(...)` function in [`src/Menu.jl`](../src/Menu.jl) checks each order against these rules and the rules in the table. Each test drops any order that `check_orders(...)` rejects, and the report lists each dropped order with the reason. A dropped order fails the checker's backtest and stress test checks, so `decide` must return only orders that pass. See the list of [available tickers](../data/universe.csv).

1. Sketch the two funds and answer Question 1 before you write code. See the [response file](../responses/Expert.md).
2. Start with the example in [`src/Expert.jl`](../src/Expert.jl). Replace the `error("Complete decide: ...")` line with the example code in the TODO comment above it, and delete the `#` at the start of each line of that code. Then adapt `decide` to your strategy. Keep the function signature.
3. In [`config/funds.toml`](../config/funds.toml), delete fund A and fund B. At the bottom of the file, delete the `#` at the start of each table name and setting line of the two Expert example funds, such as `# [fund_a]` and `# spy_weight = 0.60`. Keep `design = "expert"` and give the two funds different values in their `expert_settings` tables.

## Step 1. Backtest both funds

Now that you have designed your strategy, it's time to backtest both funds. How would each fund have done on the real market? The backtest runs both funds from January 2, 2025 through the last trading day of the supplied prices, one trading day at a time, as if we had traded them. Each fund starts with USD 100,000.

```text
julia --project=. --startup-file=no run.jl backtest
julia --project=. --startup-file=no run.jl report
```

Open `results/FundReport.html` in a web browser and read the **Backtest** section. To open the report, double-click the file in Finder or File Explorer. The report compares each fund with four benchmarks: SPY, cash earning the 3-month Treasury bill rate, the fund's equity tickers in equal weights, and a fund that rebalances to 60% SPY and 40% TLT each month. For the Expert examples, the equal-weight benchmark holds every stock in the universe.

A backtest runs on the one price history we have. With different prices, the same fund could end with more or less wealth. We'll explore that uncertainty with a stress test.

## Step 2. Stress test both funds

How could each fund do on markets we have not seen? The stress test runs both funds on the same 200 synthetic markets. Each synthetic market starts at the last day of the supplied prices and runs for one year of trading days. The synthetic market model links the stocks through the market factor and correlated sector factors. Each synthetic market gives one path of each fund's wealth.

```text
julia --project=. --startup-file=no run.jl stress
julia --project=. --startup-file=no run.jl report
```

The **Stress test** section of the report shows the range of each fund's wealth across the paths. The investor judges that range with five **deployment gates**. The gates test the typical outcome, how often the fund fails, and how much the fund loses on the worst paths. The net present value (NPV) of a path is the wealth at the end of the path, discounted at the Treasury bill rate, less the starting capital of USD 100,000. A negative NPV means the fund ended with less than the same USD 100,000 invested in Treasury bills.

| Measure across the synthetic paths | Gate |
|:--|:--|
| Median Sharpe ratio | At least 0.30 |
| Median maximum drawdown, the largest fall from a prior peak on a path | At most 25% |
| Failure rate, the share of paths with a negative NPV | At most 10% |
| Median terminal wealth, the median value at the end of the paths | At least the median for the 60% SPY and 40% TLT benchmark |
| Conditional value at risk (CVaR), the average loss on the worst 5% of paths, where a path's loss is minus its NPV | At most 20% of the starting capital |

Answer Question 2 with the gate results in the **Stress test** section. You can deploy a fund that fails a gate and make the case to the investor in Question 3.

Both tests use past or synthetic prices. Before the firm trades the USD 100,000, you will trade one fund in a paper account at live market prices.

## Step 3. Paper test one fund

Pick one of your two funds. How does that fund do when its orders fill at live market prices?

An Alpaca paper account fills each order with simulated money. Set `deploy` in `config/funds.toml` to the name of your chosen fund, `"fund_a"` or `"fund_b"`. Run the paper test on at least five distinct trading days, after 10:00 AM ET, in a fresh Alpaca paper account. Start early enough to see fills by Friday, December 18, the last trading day before the deadline. Your paper test needs at least one filled order in each of the equity, fixed income, and options sleeves. See the [paper-trading guide](../PAPER-TRADING.md) for more information.

Each run writes a ticket, the day's orders. You can place the orders from the terminal, without an AI assistant. This command writes the ticket and asks `y` or `n` before it sends each order.

```text
julia --project=. --startup-file=no run.jl paper --send
```

To place the orders with an AI assistant instead, write the ticket with this command. Then start Claude Code or Codex in the practicum folder and ask the assistant to place the orders in the ticket path that the command prints.

```text
julia --project=. --startup-file=no run.jl paper
```

Each paper run reads the fills of the earlier tickets from Alpaca. After the last paper run, run `julia --project=. --startup-file=no run.jl report` again and read the **Paper test** section, which shows the paper fills and the fund's wealth. Answer Question 3 with numbers from the **Stress test** and **Paper test** sections.

## Check and submit your work

1. Run the checker. Open `results/Report.md` to see the checks and any questions you have not answered yet.

   ```text
   julia --project=. --startup-file=no check_submission.jl
   ```

2. Build the submission ZIP.

   ```text
   julia --project=. --startup-file=no submit.jl
   ```

3. Upload `dist/practicum-submission.zip` to the practicum assignment on Canvas.
