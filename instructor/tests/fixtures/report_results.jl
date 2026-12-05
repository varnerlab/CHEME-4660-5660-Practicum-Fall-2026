# Hand-built results for the fund report tests and the preview render. The file name does not start with test_, so
# runtests.jl does not run it as a test file; test_report.jl includes it.
#
# The shapes follow what the engine, the stress test, and the paper mode return:
#   backtest(fund, settings)        → (records::Vector{DayRecord}, trades::DataFrame, notes::Vector{String}, metrics)
#   benchmarks_real(fund, settings) → Dict("SPY", "T-bills", "Equal weight", "60/40" => wealth on each backtest day)
#   stress(fund, settings; paths)   → (terminal, drawdown, sharpe, npv, margin_calls, comparison_terminal, benchmarks,
#                                      percentiles, discount, spy_percentiles)
#   gates(result, settings)         → DataFrame(gate, value, limit, passed), five rows
#   the paper log                   → books.csv, fills.csv, ledger.csv, and ticket TOML files, as src/Paper.jl writes them
# The numbers come from seeded random draws, so every run builds the same results.
using DataFrames, Dates, Random, Statistics, TOML

# A wealth path that starts at 100,000 and grows with the daily shocks z: g = drift + volatility × z / sqrt(Δt) -
function report_path(z::Vector{Float64}, drift::Float64, volatility::Float64)::Vector{Float64}
    Δt = 1.0 / 252.0
    wealth = zeros(length(z))
    wealth[1] = 100_000.0
    for t in 2:length(z)
        g = drift + volatility * z[t] / sqrt(Δt)
        wealth[t] = wealth[t - 1] * exp(g * Δt)
    end
    return wealth
end

# The largest fall of a wealth path from its peak, as a fraction of the peak -
function report_drawdown(wealth::Vector{Float64})::Float64
    peak = wealth[1]
    worst = 0.0
    for x in wealth
        peak = max(peak, x)
        worst = max(worst, 1.0 - x / peak)
    end
    return worst
end

# The backtest result of one fund, in the shape of backtest(fund, settings) -
function report_backtest(dates::Vector{Date}, wealth::Vector{Float64}, option_tickers::Vector{String},
    option_kind::String, fixed_income::String; margin_days::Vector{Int} = Int[])
    records = DayRecord[]
    for t in eachindex(dates)
        loan = t in margin_days ? 18_000.0 : 0.0
        push!(records, DayRecord(dates[t], wealth[t], 0.58 * wealth[t], 0.0, -350.0, loan, 9.5 * t, 0.0,
            t in margin_days))
    end

    # One stock order on each pick day, and one option order on each underlying every 21 trading days -
    trades = DataFrame(date = Date[], asset = String[], symbol = String[], side = String[], quantity = Float64[],
        legs = String[], cash = Float64[], reason = String[])
    for t in 1:21:length(dates)
        push!(trades, (dates[t], "stock", fixed_income, "buy", 40.0, "", -4_020.0, "fixed income sleeve"))
        for (i, ticker) in enumerate(option_tickers)
            price = 100.0 + 60.0 * i
            strike = round(price * (option_kind == "call" ? 1.05 : 0.95))
            expiration = dates[min(t + 20, length(dates))]
            side = "sell"
            premium = 210.0 + 35.0 * i + 4.0 * (t % 7)
            reason = option_kind == "call" ? "covered call" : "cash-secured put"
            legs = "$(side) 1 $(ticker) $(option_kind) $(round(strike; digits = 2)) $(expiration)"
            push!(trades, (dates[t], "option", ticker, side, 1.0, legs, premium, reason))
        end
    end

    notes = ["$(dates[130]): the equity sleeve picked no stock, so the sleeve stays in cash."]
    if option_kind == "call"
        pushfirst!(notes, "$(dates[44]): dropped the order \"covered call\" on $(option_tickers[1]): 2 short calls " *
            "need 200 shares & the fund holds 150 (< 200).")
    else
        pushfirst!(notes, "$(dates[44]): dropped the order \"cash-secured put\" on $(option_tickers[1]): 2 short puts " *
            "need USD 30,400 of collateral & the fund holds USD 21,950 (< 30,400).")
    end

    terminal = wealth[end]
    years = (length(wealth) - 1) / 252
    metrics = (sharpe = 0.84, max_drawdown = report_drawdown(wealth), terminal = terminal,
        growth_rate = log(terminal / wealth[1]) / years, turnover = 2.6, margin_calls = length(margin_days))
    return (records = records, trades = trades, notes = notes, metrics = metrics)
end

# The stress result of one fund, in the shape of stress(fund, settings; paths), and its gates table -
function report_stress(seed::Int, drift::Float64, volatility::Float64, leverage_calls::Bool, settings::NamedTuple)
    rng = MersenneTwister(seed)
    paths = 200
    days = 252
    panel = zeros(days + 1, paths)
    terminal = zeros(paths)
    drawdown = zeros(paths)
    sharpe = zeros(paths)
    for p in 1:paths
        wealth = report_path(randn(rng, days + 1), drift, volatility)
        panel[:, p] = wealth
        terminal[p] = wealth[end]
        drawdown[p] = report_drawdown(wealth)
        sharpe[p] = (log(wealth[end] / wealth[1]) - 0.04) / volatility
    end
    npv = terminal ./ 1.04 .- 100_000.0
    margin_calls = leverage_calls ? [rand(rng) < 0.18 ? rand(rng, 1:3) : 0 for p in 1:paths] : zeros(Int, paths)
    comparison_terminal = [100_000.0 * exp(0.055 + 0.11 * randn(rng)) for p in 1:paths]
    benchmarks = Dict{String,Vector{Float64}}(
        "SPY" => [100_000.0 * exp(0.08 + 0.18 * randn(rng)) for p in 1:paths],
        "T-bills" => fill(104_000.0, paths),
        "Equal weight" => [100_000.0 * exp(0.07 + 0.16 * randn(rng)) for p in 1:paths],
        "60/40" => 0.995 .* comparison_terminal)
    percentiles = zeros(days + 1, 5)
    for t in 1:(days + 1)
        percentiles[t, :] = quantile(panel[t, :], [0.05, 0.25, 0.50, 0.75, 0.95])
    end
    # The T-bill discount of each day: T-bills ends at 104,000, so the discount of the last day is 1/1.04 -
    discount = [1.04^(-(t - 1) / days) for t in 1:(days + 1)]
    # The percentiles of SPY: a drift of 8% and a volatility of 18% a year, at the 5 levels on each day -
    z = [-1.645, -0.674, 0.0, 0.674, 1.645]
    spy_percentiles = [100_000.0 * exp(0.08 * (t - 1) / days + 0.18 * sqrt((t - 1) / days) * z[j])
        for t in 1:(days + 1), j in 1:5]
    result = (terminal = terminal, drawdown = drawdown, sharpe = sharpe, npv = npv, margin_calls = margin_calls,
        comparison_terminal = comparison_terminal, benchmarks = benchmarks, percentiles = percentiles,
        discount = discount, spy_percentiles = spy_percentiles)

    # The five gates, as gates(result, settings) returns them. The CVaR averages the losses, minus the NPV, at or above
    # their gate_cvar_level quantile, as a fraction of the starting capital -
    losses = -npv
    tail = losses[losses .>= quantile(losses, settings.gate_cvar_level)]
    values = [median(sharpe), median(drawdown), count(x -> x < 0.0, npv) / paths, median(terminal),
        sum(tail) / length(tail) / settings.start_capital]
    limits = [settings.gate_sharpe, settings.gate_drawdown, settings.gate_failure, median(comparison_terminal),
        settings.gate_cvar]
    passed = [values[1] >= limits[1], values[2] <= limits[2], values[3] <= limits[3], values[4] >= limits[4],
        values[5] <= limits[5]]
    table = DataFrame(gate = ["Median Sharpe", "Median maximum drawdown", "Failure rate",
        "Median terminal wealth versus 60/40", "CVaR of the loss"], value = values, limit = limits, passed = passed)
    return (result, table)
end

# A paper log of six runs of fund_a in dir, as paper_run writes it, read back with read_paper_log -
function report_paper(dir::String)
    mkpath(dir)
    run_days = [Date(2026, 11, 30), Date(2026, 12, 1), Date(2026, 12, 2), Date(2026, 12, 3), Date(2026, 12, 4),
        Date(2026, 12, 7)]
    equity = [100_000.0, 99_912.4, 100_241.8, 100_108.3, 100_655.0, 100_871.2]
    income = [0.0, 0.0, 0.0, 14.62, 14.62, 14.62]
    append_log(joinpath(dir, "books.csv"), DataFrame(date = run_days, alpaca_equity = equity, income = income,
        interest = zeros(6), fund_value = equity .+ income))

    # The ticket of the first day, in the format write_ticket writes -
    stock(tag, symbol, side, qty, price) = Dict{String,Any}("tag" => tag, "asset" => "stock", "symbol" => symbol,
        "side" => side, "qty" => qty, "type" => "limit", "limit_price" => price, "time_in_force" => "day",
        "tool" => "submit_order", "reason" => "equity sleeve")
    call = Dict{String,Any}("tag" => "prac-20261130-04", "asset" => "option", "symbol" => "AAPL", "side" => "sell",
        "qty" => 1, "type" => "limit", "limit_price" => 4.35, "time_in_force" => "day", "tool" => "submit_option_order",
        "reason" => "covered call", "intent" => "open",
        "legs" => [Dict{String,Any}("symbol" => "AAPL261231C00360000", "side" => "sell", "ratio" => 1)])
    usdg = Dict{String,Any}("tag" => "prac-20261130-06", "asset" => "crypto", "symbol" => "USDG/USD", "side" => "buy",
        "qty" => 1500.25, "type" => "limit", "limit_price" => 0.9998, "time_in_force" => "gtc", "tool" => "submit_order",
        "reason" => "USDG sleeve")
    orders = [stock("prac-20261130-01", "SGOV", "buy", 398, 100.52), stock("prac-20261130-02", "AAPL", "buy", 100, 342.10),
        stock("prac-20261130-03", "APH", "buy", 120, 141.06), call, stock("prac-20261130-05", "XLU", "buy", 30, 84.20),
        usdg, stock("prac-20261130-07", "TLT", "buy", 40, 86.15), stock("prac-20261130-08", "XOM", "buy", 25, 109.40)]
    ticket = Dict{String,Any}("date" => run_days[1], "number" => 1, "notes" => String[], "orders" => orders)
    open(joinpath(dir, "ticket-2026-11-30.toml"), "w") do io
        TOML.print(io, ticket; sorted = true)
    end

    # The fills: three matched orders filled in full, two partly filled (one a fractional USDG buy), one expired and one
    # canceled with no fill, one ticket order never placed, and one order outside the ticket -
    d1 = run_days[1]
    append_log(joinpath(dir, "fills.csv"), DataFrame(
        date = [d1, d1, d1, d1, d1, d1, d1, d1, run_days[2]],
        tag = ["prac-20261130-01", "prac-20261130-02", "prac-20261130-03", "prac-20261130-04", "prac-20261130-05",
            "prac-20261130-06", "prac-20261130-07", "prac-20261130-08", ""],
        symbol = ["SGOV", "AAPL", "APH", "AAPL261231C00360000", "XLU", "USDG/USD", "TLT", "XOM", "KO"],
        side = ["buy", "buy", "buy", "sell", "buy", "buy", "buy", "buy", "buy"],
        ordered = [398.0, 100.0, 120.0, 1.0, 30.0, 1500.25, 40.0, 25.0, 10.0],
        filled = [398.0, 100.0, 80.0, 1.0, 0.0, 812.5, 0.0, 0.0, 10.0],
        average_price = [100.51, 342.02, 141.06, 4.41, 0.0, 0.9997, 0.0, 0.0, 70.12],
        status = ["filled", "filled", "partially_filled", "filled", "not placed", "partially_filled", "expired",
            "canceled", "filled"],
        matched = [true, true, true, true, false, true, true, true, false]))

    # The income the paper account does not pay: one SGOV distribution -
    append_log(joinpath(dir, "ledger.csv"), DataFrame(date = [Date(2026, 12, 3)], kind = ["distribution"],
        symbol = ["SGOV"], amount = [14.62]))
    return read_paper_log(dir)
end

"""
    report_results(paper_dir::String; partial::Bool = false) -> NamedTuple

Build the results of two funds for `write_report`. With `partial = true`, fund_b has no stress results and there is no
paper log, as after `run.jl backtest` alone.
"""
function report_results(paper_dir::String; partial::Bool = false)
    settings = _SETTINGS
    dates = trading_days(Date(2025, 1, 2), Date(2026, 11, 24))
    rng = MersenneTwister(9)
    z_market = randn(rng, length(dates))
    z_a = 0.7 .* z_market .+ 0.3 .* randn(rng, length(dates))
    z_b = 0.8 .* z_market .+ 0.2 .* randn(rng, length(dates))

    wealth_a = report_path(z_a, 0.085, 0.095)
    wealth_b = report_path(z_b, 0.062, 0.13)
    benchmarks_a = Dict{String,Vector{Float64}}("SPY" => report_path(z_market, 0.10, 0.16),
        "T-bills" => [100_000.0 * exp(0.041 * (t - 1) / 252) for t in eachindex(dates)],
        "Equal weight" => report_path(0.9 .* z_market .+ 0.1 .* randn(rng, length(dates)), 0.09, 0.16),
        "60/40" => report_path(0.85 .* z_market, 0.075, 0.11))
    benchmarks_b = copy(benchmarks_a)
    benchmarks_b["Equal weight"] = report_path(0.9 .* z_market .+ 0.1 .* randn(rng, length(dates)), 0.07, 0.15)

    fund_a = (name = "fund_a", design = "menu", equity = "utility_basket", equity_weight = 0.4, tickers = String[],
        listed_tickers = String[], basket_per_sector = 3, estimates = "fixed", options = "covered_calls",
        option_tickers = ["AAPL", "APH"], put_kind = "each_stock", moneyness = 0.05, width = 0.05, spread = "bull_put",
        days_to_expiration = 30, fixed_income = "SGOV", fixed_income_weight = 0.4, leverage = 1.0,
        expert_settings = Dict{String,Any}())
    fund_b = (name = "fund_b", design = "menu", equity = "minimum_variance", equity_weight = 0.5,
        tickers = ["KO", "PEP", "WMT"], listed_tickers = ["KO", "PEP", "WMT"], basket_per_sector = 3,
        estimates = "fixed", options = "cash_secured_puts", option_tickers = ["KMI", "SPY"], put_kind = "each_stock",
        moneyness = 0.05, width = 0.05, spread = "bull_put", days_to_expiration = 30, fixed_income = "TLT",
        fixed_income_weight = 0.3, leverage = 1.5, expert_settings = Dict{String,Any}())

    backtest_a = report_backtest(dates, wealth_a, ["AAPL", "APH"], "call", "SGOV")
    backtest_b = report_backtest(dates, wealth_b, ["KMI", "SPY"], "put", "TLT"; margin_days = [77, 78, 301])
    (stress_a, gates_a) = report_stress(1, 0.07, 0.10, false, settings)
    (stress_b, gates_b) = report_stress(2, 0.04, 0.15, true, settings)

    paper = nothing
    if !partial
        paper = report_paper(paper_dir)
    end
    if partial
        stress_b = nothing
        gates_b = nothing
    end

    funds = [(fund = fund_a, backtest = backtest_a, benchmarks = benchmarks_a, stress = stress_a, gates = gates_a),
        (fund = fund_b, backtest = backtest_b, benchmarks = benchmarks_b, stress = stress_b, gates = gates_b)]
    return (track = "standard", deploy = "fund_a", settings = settings, funds = funds, paper = paper)
end
