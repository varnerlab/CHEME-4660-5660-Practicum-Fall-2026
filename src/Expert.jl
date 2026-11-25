# Practicum Expert: write the decide function below.
# The engine calls decide once each trading day of the backtest, the stress test, and the paper test. decide reads
# today's market view, the fund's books, and the fund's expert_settings from config/funds.toml, and returns the fund's
# orders for today. The engine drops each order that breaks a rule of the broker, with a note that says why, and
# fills the others. check_orders in src/Menu.jl lists the rules.
#
# The functions, in the order of this file:
#   1. decide   the orders of an Expert fund for today
#
# Names used in this file, with their units:
#   view            MarketView        what the fund can see today: the closes, the price history, the T-bill rate, the
#                                     listed expirations, and the estimates of each ticker (see src/Types.jl)
#   book            Book              the fund's books: the cash (USD), the shares of each ticker, the USDG tokens, and
#                                     the option positions (see src/Types.jl)
#   settings        Dict              the fund's expert_settings table from config/funds.toml
#   state           Dict{String,Any}  what decide keeps from one day to the next
#   last_rebalance  Date              the date of the example's last rebalance, kept in state
#   stocks          NamedTuple        the value of the long and of the short stock and ETF positions (USD)
#   equity          Float64           the fund's equity at today's closes (USD)
#   spy_weight      Float64           share of the equity in SPY; TLT holds the rest (fraction)
#   tickers         Vector{String}    the ETFs of the example, "SPY" and "TLT"
#   weights         Vector{Float64}   the target weight of SPY and of TLT (fraction)
#   price           Float64           today's close of an ETF (USD per share)
#   target          Float64           the whole shares of an ETF that the fund holds after the rebalance
#   change          Float64           the shares to buy; a negative change is the shares to sell
#   sales           Vector{Order}     the orders that sell
#   purchases       Vector{Order}     the orders that buy
#
# Julia notes for this file:
#   haskey(table, key)          is true when the Dict table has an entry named key
#   state["key"]                the entry key of a Dict; state["key"] = x sets it
#   year(date), month(date)     the year and the month of a date (the Dates package)
#   a && b                      is true when both a and b are true
#   Order[]                     an empty list of orders; return Order[] trades nothing today
#   stock_values(book, view)    the value of the long and of the short stock and ETF positions, from src/Book.jl
#   ticker_close(view, ticker)  today's close of a ticker, from src/Book.jl
#   Float64(x)                  turns a whole number, such as 1, into the number 1.0
#   floor(x)                    rounds x down to a whole number
#   get(table, key, default)    the entry key of a Dict, or default when the Dict has no such entry
#   Order(:stock, "SPY", :buy, 10.0, Leg[], "", "reason")   an order that buys 10 shares of SPY (see src/Types.jl)
#   push!(list, x)              adds x at the end of list
#   vcat(a, b)                  joins two lists into one
#
# How to start: the TODO comment in decide gives the code of an example design. Replace the
# error("Complete decide: ...") line with that code, without the # in front, to run the example. Then change the
# code of decide to your own design. Keep the function name, the arguments, and the return type.
#
# Save your code, then run from the practicum folder:
# julia --project=. --startup-file=no check_submission.jl

"""
    decide(view::MarketView, book::Book, settings::Dict, state::Dict{String,Any}) -> Vector{Order}

Build the orders of an Expert fund for today. The example design holds `spy_weight` of the fund's equity in SPY and
the rest in TLT, and trades back to those weights on the first trading day of each month.

### Arguments

- `view`: Today's market view: the closes, the price history up to today, the T-bill rate, the listed expirations,
  and the estimates of each ticker (see `MarketView` in `src/Types.jl`).
- `book`: The fund's books after today's settlement and any margin call: the cash, the shares, the USDG tokens, and
  the option positions (see `Book` in `src/Types.jl`).
- `settings`: The fund's `expert_settings` table from `config/funds.toml`. The example reads `settings["spy_weight"]`,
  the share of the equity in SPY, from `0.0` to `1.0`.
- `state`: What the function keeps from one day to the next. It starts empty on the first day of each run, and the
  engine keeps its own entry `"margin_shortfall"` there. Each entry must be text, a whole number, a number, `true` or
  `false`, or a date, or a list or a table of these, so that the paper test can keep the entry between runs. The
  example keeps `state["last_rebalance"]`, the date of its last rebalance.

### Returns

- Today's orders, as a list of `Order` objects (see `src/Types.jl`), in the order the engine fills them. `Order[]`
  trades nothing.

### Method

The example trades on the first trading day of each calendar month in the run. It values the fund's equity at
today's closes. The target of SPY is `floor(spy_weight × equity / price)`
whole shares, and the target of TLT is `floor((1 - spy_weight) × equity / price)` whole shares. Each order trades the
difference between the target and the shares in the books, and the sales come first, so that they bring in the cash
the purchases use. The half-spreads on the fills can leave a small debit.

### Course references

None. The example trades to fixed weights and uses no method from the lectures.
"""
function decide(view::MarketView, book::Book, settings::Dict, state::Dict{String,Any})::Vector{Order}

    # TODO: Rebalance to spy_weight of the equity in SPY and the rest in TLT on the first trading day of each month.
    # Replace the error line below with these 35 lines:
    #     # Trade on the first day of the run, and on the first trading day of each new month -
    #     if haskey(state, "last_rebalance")
    #         last_rebalance = state["last_rebalance"];
    #         if year(view.date) == year(last_rebalance) && month(view.date) == month(last_rebalance)
    #             return Order[];
    #         end
    #     end
    #
    #     # The fund's equity at today's closes: the cash, plus the long shares, less the short shares -
    #     stocks = stock_values(book, view);
    #     equity = book.cash + stocks.long - stocks.short;
    #
    #     # The target weight of each ETF: spy_weight in SPY, and the rest in TLT -
    #     spy_weight = Float64(settings["spy_weight"]);
    #     tickers = ["SPY", "TLT"];
    #     weights = [spy_weight, 1.0 - spy_weight];
    #
    #     # Trade each ETF to its target in whole shares. The sales come first, so that they bring in the cash the
    #     # purchases use -
    #     sales = Order[];
    #     purchases = Order[];
    #     for k ∈ 1:length(tickers)
    #         price = ticker_close(view, tickers[k]);
    #         target = floor(weights[k] * equity / price);
    #         change = target - get(book.shares, tickers[k], 0.0);
    #         if change < 0.0
    #             push!(sales, Order(:stock, tickers[k], :sell, -change, Leg[], "", "monthly rebalance"));
    #         elseif change > 0.0
    #             push!(purchases, Order(:stock, tickers[k], :buy, change, Leg[], "", "monthly rebalance"));
    #         end
    #     end
    #
    #     # Keep the date of today's rebalance, and return the sales, then the purchases -
    #     state["last_rebalance"] = view.date;
    #     return vcat(sales, purchases);
    error("Complete decide: rebalance to spy_weight of the equity in SPY and the rest in TLT on the first trading day of each month.");
end
