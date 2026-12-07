# Expert practicum

> **How does the fund you design perform in a backtest, a stress test, and a live market?**

An angel investor has put USD 100,000 into your new proprietary trading firm. Before the firm trades the USD 100,000, the investor wants to know how your fund would have done on past prices, how it could do on markets we have not seen, and how it does when its orders fill at live prices. You will write one strategy, the `decide(...)` function, and run it as two funds that differ only in the settings they pass to that function. You will backtest and stress test both funds, and then choose one fund to trade in an Alpaca paper account. This track is open to both courses.

## Logistics

- The practicum opens **Tuesday, December 1, 2026**. Upload your ZIP to Canvas by **Saturday, December 19, 2026 at 11:59 PM ET**.
- You may submit early and revise with a **New Attempt** on Canvas until the deadline. The teaching team runs the checker each evening and posts feedback.
- Your score comes from the checks and your interpretation of the results. A fund can lose money or miss a gate and earn full credit. The three tracks earn the same credit and the practicum has no Magic Points. See the [grading rubric](../RUBRIC.md) for details.
- **Collaboration and AI:** Work in groups, discuss ideas, and use course materials, documentation, the internet, and AI tools as much as you like. You own what you submit, including any code or text that an AI tool writes for you. Submit your own work, run the paper test in your own Alpaca paper account, and do not share code or solutions.

## Getting started

1. Install the packages and open a terminal in the practicum folder. See the [setup instructions](../README.md#getting-started).
2. Open [`TRACK.txt`](../TRACK.txt), replace `standard` with `expert`, and save the file.

## Design your strategy

You will write one function, `decide(...)`, which each test calls to get the fund's orders. Both funds run the same function, each with its own values in its `expert_settings` table in `config/funds.toml`.

| Input | What it holds |
|:--|:--|
| The market view, `view` | Today's prices, the price history through today, the T-bill rate, the listed option expirations, and the single-index estimates of each ticker |
| The fund's books, `book` | The fund's cash, shares, USDG tokens, and option positions |
| The fund's settings, `settings` | A copy of the fund's `expert_settings` table |
| The state, `state` | A dictionary that keeps values from one trading day to the next |

The function returns the day's orders, a list of `Order` objects. See the `MarketView`, `Book`, and `Order` types in [`src/Types.jl`](../src/Types.jl).

The paper test saves `state` in `logs/paper/state.toml`, so each entry of `state` must have a type that the file can hold:
- text (`String`), a whole number (`Int64`), a number (`Float64`), `true` or `false` (`Bool`), or a `Date`;
- a list (`Vector`) or a table (`Dict` with `String` keys) of one of these types, a list of lists, a table of lists, or a table of tables;
- a `Vector{Any}` or a `Dict{String,Any}`.

The backtest and the stress test stop and name an entry of any other type, such as a `Float32` or a `Symbol`. From the second trading day on, the backtest and the stress test also keep the entry `"margin_shortfall"` in `state`: the amount by which the fund's equity fell short of the maintenance requirement at the last close (USD), or `0.0`. The paper test does not set this entry.

A fund can trade one, two, or all three sleeves. The example in `src/Expert.jl` trades all three: it holds SPY, the exchange-traded fund that tracks the S&P 500, and TLT, which holds long-term US Treasury bonds, and it sells covered calls on its TLT shares.

| Sleeve | What your strategy can trade |
|:--|:--|
| Equity | Stocks or exchange-traded funds from the [list of available tickers](../data/universe.csv) |
| Options | Options on the tickers in that list |
| Fixed income | TLT, SGOV, or USDG |

Your strategy can use any picking rule, which chooses the stocks to hold, and any weighting rule, which splits the money among them. Two supplied functions in [`src/Menu.jl`](../src/Menu.jl) build on the market view's single-index estimates. The `gamma_scores(...)` function gives the preference weight of each ticker, and the `gamma_basket(...)` function picks the stocks with the highest preference weights in each sector. Pass `0.1`, the value in `config/defaults.toml`, as the `β_floor` argument of `gamma_scores(...)`.

The `ticker_expirations(view, ticker)` function in [`src/Menu.jl`](../src/Menu.jl) picks a ticker's expirations from `view.expirations` by the `weekly_options` column of the [list of available tickers](../data/universe.csv). For a ticker with `true` in that column, the function returns all the expirations in `view.expirations`. For any other ticker, the function returns the expirations in the week of each month's third Friday, when the ticker's monthly options expire. Choose each option's expiration from this list, so that the backtest trades only the expirations that the ticker lists.

Each test checks every order with the `check_orders(...)` function in [`src/Menu.jl`](../src/Menu.jl) and drops an order that breaks one of the rules below. The report lists each order that the backtest or the stress test drops, with the reason, and a dropped order fails that test's check.

- Sell short only stocks with `true` in the `shortable` and `easy_to_borrow` columns of the [list of available tickers](../data/universe.csv).
- Give an option order at most four legs.
- Cover each short call with 100 shares for each contract, and set aside collateral for each short put. In a spread, a long option of the same kind and expiration covers the short option, and the collateral covers the most the spread can lose.
- Keep the gross stock value, the long plus the short stock value, at most `2.0` times the fund's equity.
- Put all legs of an option order on one ticker, and give each leg an expiration in `view.expirations` after today.

Use only the prices through today. A fund that borrows or sells short follows the [margin rules](../PAPER-TRADING.md#margin-and-fixed-income).

1. Sketch the two funds and answer Question 1 before you write code. See the [response file](../responses/Expert.md).
2. Start with the example in [`src/Expert.jl`](../src/Expert.jl). Replace the `error("Complete decide: ...")` line with the example code in the TODO comment above it, and delete the `#` at the start of each line of that code. Then adapt `decide(...)` to your strategy. Keep the function signature.
3. In [`config/funds.toml`](../config/funds.toml), delete the tables `[fund_a]` and `[fund_b]`. At the bottom of the file, delete the `#` at the start of each table name and setting line of the two Expert example funds, such as `# [fund_a]` and `# spy_weight = 0.60`. Keep `design = "expert"`, and give the two funds different values of a setting that your `decide(...)` function reads, in their `expert_settings` tables.

Each evening, the teaching team runs the checker on your `src/Expert.jl` only after a safety check of the file. The file may hold only docstrings, `function` definitions, constants whose value is a number, text, or a list of these, such as `const CAP = 0.25` or `const TICKERS = ["SPY", "QQQ"]`, and a `using Dates` line. Your functions may call:
- your own functions and constants;
- the Julia operators, functions, types, and constants in the list below, and the dot forms of the operators and functions, such as `.*` and `abs.(x)`; indexing, such as `x[i]`; comprehensions, such as `[x^2 for x ∈ xs]`; and the `@assert` macro;
- the `Dates` functions `Date`, `Day`, `Week`, `Month`, `Year`, `year`, `month`, `day`, `week`, `dayofweek`, `dayofmonth`, `dayofyear`, `firstdayofmonth`, `lastdayofmonth`, and `daysinmonth`, written with or without `Dates.`, and `Dates.value`;
- the statistics functions `mean`, `median`, `std`, `var`, `cov`, `cor`, and `quantile`;
- the supplied `Order`, `Leg`, `Book`, `MarketView`, `ticker_close`, `ticker_index`, `stock_values`, `book_equity`, `usdg_value`, `book_option_value`, `view_option_value`, `option_value`, `gamma_scores`, `gamma_basket`, `strike_step`, `listed_expirations`, `nearest_expiration`, `ticker_expirations`, `realized_volatility`, `path_volatility`, `net_short_calls`, `net_short_contracts`, `collateral_requirement`, and `fixed_income_value`.

<details>
<summary>The Julia operators, functions, types, and constants that the safety check accepts</summary>

Operators: `+`, `-`, `*`, `/`, `\`, `^`, `÷`, `%`, `//`, `==`, `!=`, `≠`, `<`, `<=`, `≤`, `>`, `>=`, `≥`, `===`, `!==`, `≡`, `≢`, `≈`, `!`, `&`, `|`, `⊻`, `:`, `=>`, `∈`, `∉`.

Functions: `ArgumentError`, `DomainError`, `ErrorException`, `abs`, `abs2`, `accumulate`, `acos`, `all`, `any`, `append!`, `argmax`, `argmin`, `asin`, `atan`, `axes`, `binomial`, `cat`, `cbrt`, `ceil`, `chomp`, `chop`, `clamp`, `cld`, `collect`, `copy`, `copysign`, `cos`, `cosh`, `count`, `cumprod`, `cumsum`, `deepcopy`, `delete!`, `deleteat!`, `diff`, `div`, `divrem`, `eachcol`, `eachindex`, `eachrow`, `empty!`, `endswith`, `enumerate`, `eps`, `error`, `exp`, `exp10`, `exp2`, `expm1`, `extrema`, `factorial`, `fill`, `fill!`, `filter`, `filter!`, `findall`, `findfirst`, `findlast`, `findmax`, `findmin`, `findnext`, `findprev`, `first`, `firstindex`, `fld`, `float`, `floatmax`, `floatmin`, `floor`, `foldl`, `foldr`, `foreach`, `get`, `get!`, `haskey`, `hcat`, `hypot`, `identity`, `ifelse`, `in`, `insert!`, `intersect`, `inv`, `isa`, `isapprox`, `isempty`, `isequal`, `iseven`, `isfinite`, `isinf`, `isinteger`, `isless`, `isnan`, `isnothing`, `isodd`, `issubset`, `iszero`, `join`, `keys`, `last`, `lastindex`, `length`, `log`, `log10`, `log1p`, `log2`, `lowercase`, `lpad`, `lstrip`, `map`, `mapreduce`, `max`, `maximum`, `merge`, `min`, `minimum`, `minmax`, `mod`, `muladd`, `ndims`, `occursin`, `one`, `ones`, `pairs`, `parse`, `permutedims`, `pop!`, `popfirst!`, `print`, `println`, `prod`, `push!`, `pushfirst!`, `range`, `reduce`, `rem`, `repeat`, `replace`, `reshape`, `reverse`, `reverse!`, `round`, `rpad`, `rstrip`, `searchsortedfirst`, `searchsortedlast`, `setdiff`, `sign`, `signbit`, `similar`, `sin`, `sinh`, `size`, `something`, `sort`, `sort!`, `sortperm`, `split`, `sqrt`, `startswith`, `string`, `strip`, `sum`, `tan`, `tanh`, `throw`, `titlecase`, `transpose`, `trunc`, `tryparse`, `typemax`, `typemin`, `union`, `unique`, `uppercase`, `values`, `vcat`, `vec`, `xor`, `zero`, `zeros`, `zip`.

Types: `AbstractArray`, `AbstractDict`, `AbstractFloat`, `AbstractMatrix`, `AbstractString`, `AbstractVector`, `Any`, `Array`, `Bool`, `Char`, `Dict`, `Float64`, `Int`, `Int64`, `Integer`, `Matrix`, `NamedTuple`, `Nothing`, `Number`, `Pair`, `Real`, `Set`, `String`, `Symbol`, `Tuple`, `Union`, `UnitRange`, `Vector`.

Constants: `Inf`, `NaN`, `nothing`, `pi`, `undef`, `π`, `ℯ`.

</details>

A file that fails the safety check gets no feedback that evening, and the instructor reviews the file instead.

## Step 1. Backtest both funds

Now that you have designed your strategy, it's time to backtest both funds. How would each fund have done on the real market? The backtest runs both funds from January 2, 2025 through the last trading day of the supplied prices, one trading day at a time, as if we had traded them. Each fund starts with USD 100,000.

```text
julia --project=. --startup-file=no run.jl backtest
julia --project=. --startup-file=no run.jl report
```

Open `results/FundReport.html` in a web browser and read the **Backtest** section. To open the report, double-click the file in Finder or File Explorer. The report compares each fund with four benchmarks: SPY, cash earning the 3-month Treasury bill rate, the fund's equity tickers in equal weights (every stock in the list of available tickers, for a fund with no equity tickers, such as the Expert examples), and a fund that rebalances to 60% SPY and 40% TLT each month.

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
| Median terminal wealth, the median value at the end of the paths | At least the median for the 60% SPY and 40% TLT benchmark |
| Conditional value at risk (CVaR), the average loss on the worst 5% of paths, where a path's loss is minus its NPV | At most 20% of the starting capital |

Answer Question 2 with the gate results in the **Stress test** section. You can deploy a fund that fails a gate and make the case to the investor in Question 3.

The backtest command saves its results in `results/backtest.jld2`, and the stress command saves its results in `results/stress.jld2`. The report command reads both files and writes `results/FundReport.html`. After you change `config/funds.toml` or `src/Expert.jl`, run the backtest and the stress test again before the report. The report stops and names the command to run when a saved result comes from other fund settings.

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

   The ZIP holds `TRACK.txt`, `config/funds.toml`, `src/Expert.jl`, `responses/Expert.md`, `results/FundReport.html`, and `RELEASE.txt`, which names the practicum release. It also holds each of these files that exists: `results/backtest.jld2`, `results/stress.jld2`, `results/Report.md`, and the files of `logs/paper`: `books.csv`, `fills.csv`, `ledger.csv`, `sent.csv`, `state.toml`, and each ticket. The command stops when `results/FundReport.html` is missing, or when the practicum folder holds a file named `apidata.toml`. The command copies the files as they are, so run the checker and the report first.

3. Upload `dist/practicum-submission.zip` to the practicum assignment on Canvas.
