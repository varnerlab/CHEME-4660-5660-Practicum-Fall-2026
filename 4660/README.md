# Standard practicum

> **How does the fund you design perform in a backtest, a stress test, and a live market?**

An angel investor has put USD 100,000 into your new proprietary trading firm. Before the firm trades the USD 100,000, the investor wants to know how your fund would have done on past prices, how it could do on markets we have not seen, and how it does when its orders fill at live prices. You will design two funds from the Standard menu, backtest and stress test both funds, and then choose one fund to trade in an Alpaca paper account.

## Logistics

- The practicum opens **Tuesday, December 1, 2026**. Upload your ZIP to Canvas by **Saturday, December 19, 2026 at 11:59 PM ET**.
- You may submit early and revise with a **New Attempt** on Canvas until the deadline. The teaching team runs the checker each evening and posts feedback.
- Your score comes from the checks and your interpretation of the results. A fund can lose money or miss a gate and earn full credit. The three tracks earn the same credit and the practicum has no Magic Points. See the [grading rubric](../RUBRIC.md) for details.
- **Collaboration and AI:** Work in groups, discuss ideas, and use course materials, documentation, the internet, and AI tools as much as you like. You own what you submit, including any code or text that an AI tool writes for you. Submit your own work, run the paper test in your own Alpaca paper account, and do not share code or solutions.

## Getting started

1. Install the packages and open a terminal in the practicum folder. See the [setup instructions](../README.md#getting-started).
2. Check that [`TRACK.txt`](../TRACK.txt) holds `standard`.

## Design two funds

A fund can hold one, two, or three **sleeves**: an equity sleeve, an options sleeve, and a fixed income sleeve. You choose each sleeve from the Standard menu. To leave out a sleeve, change its lines in that fund's table in `config/funds.toml`: for the equity sleeve, set `equity = "none"`, `equity_weight = 0.0`, and `tickers = []`; for the options sleeve, set `options = "none"`; and for the fixed income sleeve, set `fixed_income_weight = 0.0`.

| Sleeve | Choices |
|:--|:--|
| Equity | **Minimum variance** weights your list of tickers to give the sleeve the lowest variance. The **utility basket** holds the stocks with the highest preference weights in each sector. |
| Options | **Covered calls** use shares to cover the calls the fund sells. **Cash-secured puts** set aside collateral for shares the fund may have to buy. **Protective puts** hedge individual stock positions, or hedge the whole equity sleeve with SPY puts sized to the sleeve's beta. SPY is the exchange-traded fund that tracks the S&P 500. **Vertical spreads** pair a bought option and a sold option of the same kind and expiration at different strikes. |
| Fixed income | **TLT** holds long-term US Treasury bonds. **SGOV** holds short-term Treasury bills. **USDG** is a stablecoin that earns the fund a daily reward. |

Both funds use fixed estimates of the single-index model fitted on the 2016–2024 prices. The `leverage` setting in each fund's table of `config/funds.toml` ranges from `1.0` to `2.0`. Above `1.0`, the fund borrows to buy more stock for the equity sleeve and follows the [margin rules](../PAPER-TRADING.md#margin-and-fixed-income). See the list of [available tickers](../data/universe.csv).

Choose two funds that differ in the settings you want to test.

1. Sketch the two funds and answer Question 1 before you write code. See the [response file](../responses/Standard.md).
2. Complete the six functions in [`src/Standard.jl`](../src/Standard.jl). Two functions weight the equity sleeve, and four choose the strikes of the option orders. Replace each `error("Complete ...")` line with the code in the comment above it. Keep the function names and arguments.
3. Edit the two example funds in [`config/funds.toml`](../config/funds.toml) to choose the sleeves, the tickers, and each sleeve's share of the fund.

## Step 1. Backtest both funds

Now that you have designed the two funds, it's time to backtest them. How would each fund have done on the real market? The backtest runs both funds from January 2, 2025 through the last trading day of the supplied prices, one trading day at a time, as if we had traded them. Each fund starts with USD 100,000.

```text
julia --project=. --startup-file=no run.jl backtest
julia --project=. --startup-file=no run.jl report
```

Open `results/FundReport.html` in a web browser and read the **Backtest** section. To open the report, double-click the file in Finder or File Explorer. The report compares each fund with four benchmarks: SPY, cash earning the 3-month Treasury bill rate, the fund's equity tickers in equal weights, and a fund that rebalances to 60% SPY and 40% TLT each month.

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

An Alpaca paper account fills each order with simulated money. Set `deploy` in `config/funds.toml` to the name of your chosen fund, `"fund_a"` or `"fund_b"`. Run the paper test on at least five distinct trading days, after 10:00 AM ET, in a fresh Alpaca paper account. Start early enough to see fills by Friday, December 18, the last trading day before the deadline. Your paper test needs at least one filled order, in any sleeve of the fund. See the [paper-trading guide](../PAPER-TRADING.md) for more information.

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
