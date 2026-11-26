# The cases of test_engine.jl: the daily engine (src/Engine.jl), the backtest and the benchmarks (src/Backtest.jl), and
# the updated estimates (src/Estimates.jl). test_engine.jl runs this file inside a sandbox module that holds the supplied
# code and the Advanced references, so every name here is a name of the sandbox, and Main keeps its track file (ruling
# R42). The file name does not start with test_, so runtests.jl does not run it on its own.

s = load_config(joinpath(_ROOT, "config", "defaults.toml"));
data = load_market_data();
example_funds = load_funds(joinpath(_ROOT, "config", "funds.toml"), "standard").funds;

# The number of trading days of the backtest, from backtest_start to the last day of the stored prices -
backtest_days = 0;
for t ∈ 1:length(data.prices.dates)
    if data.prices.dates[t] >= s.backtest_start
        global backtest_days = backtest_days + 1;
    end
end

# ---------------------------------------------------------------------------------------------------------
# Helpers of this file.
# ---------------------------------------------------------------------------------------------------------

# A fund built directly, without load_funds: a fund that holds only cash, with the given settings changed -
function engine_fund(; settings...)::NamedTuple
    base = (name = "test_fund", design = "menu", equity = "none", equity_weight = 0.0, tickers = String[],
        basket_per_sector = 3, estimates = "fixed", options = "none", option_tickers = String[], put_kind = "each_stock",
        moneyness = 0.05, width = 0.05, spread = "bull_put", days_to_expiration = 30, fixed_income = "SGOV",
        fixed_income_weight = 0.0, leverage = 1.0, expert_settings = Dict{String,Any}());
    return merge(base, (; settings...));
end

# The notes that start with "error" -
function error_notes(notes::Vector{String})::Vector{String}
    return filter(n -> startswith(n, "error"), notes);
end

# The row of a ticker in a table with a ticker column -
function row_of(table::DataFrame, ticker::String)::Int
    for i ∈ 1:nrow(table)
        if table.ticker[i] == ticker
            return i;
        end
    end
    return 0;
end

# The real views of a stretch of days -
function views_between(start::Date, stop::Date, mode::String)::Vector{MarketView}
    return real_views(data.prices, data.universe, data.estimates, data.tbill, s; start = start, stop = stop,
        estimates_mode = mode);
end

# A book of two stocks on a margin loan, below the maintenance rule at closes of 65 (the spec's worked example) -
function margin_book()::Book
    b = new_book(0.0);
    b.shares["AAA"] = 1000.0;
    b.shares["BBB"] = 1000.0;
    b.cash = -100_000.0;
    return b;
end

# ---------------------------------------------------------------------------------------------------------
# The brief's tests.
# ---------------------------------------------------------------------------------------------------------

spy_fund = engine_fund(equity = "minimum_variance", equity_weight = 1.0, tickers = ["SPY"]);
spy_run = backtest(spy_fund, s);
spy_benchmarks = benchmarks_real(spy_fund, s);

@testset "a 100% SPY fund tracks the SPY benchmark within the half-spread cost" begin
    @test length(spy_run.records) == backtest_days
    @test abs(spy_run.metrics.terminal / spy_benchmarks["SPY"][end] - 1.0) < 0.002
    # The fund holds SPY with its whole equity -
    @test spy_run.records[end].stock_long / spy_run.records[end].equity ≈ 1.0 atol = 0.002
    @test isempty(error_notes(spy_run.notes))
end

@testset "a leverage-2.0 SPY fund pays interest every day on its debit" begin
    lever_fund = engine_fund(equity = "minimum_variance", equity_weight = 1.0, tickers = ["SPY"], leverage = 2.0);
    r = backtest(lever_fund, s).records;
    @test r[1].loan > 90_000.0
    expected = 0.0;
    every_day = true;
    for t ∈ 2:length(r)
        days = Dates.value(r[t].date - r[t - 1].date);
        expected = expected + r[t - 1].loan * 0.065 / 360 * days;
        if !(r[t].interest > r[t - 1].interest)
            every_day = false;
        end
    end
    @test every_day
    @test r[end].interest ≈ expected rtol = 1e-12
end

fund_a = example_funds[1];
fund_b = example_funds[2];
a_first = backtest(fund_a, s);
b_first = backtest(fund_b, s);

@testset "the example funds run start to finish without an error note" begin
    @test fund_a.name == "fund_a" && fund_b.name == "fund_b"
    for result ∈ (a_first, b_first)
        @test length(result.records) == backtest_days
        @test isempty(filter(n -> startswith(n, "error"), result.notes))
    end
    # Each example fund uses its option sleeve: fund A sells covered calls, and fund B sells cash-secured puts -
    @test count(k -> a_first.trades.asset[k] == "option" && a_first.trades.reason[k] == "covered call", 1:nrow(a_first.trades)) > 0
    @test count(k -> b_first.trades.asset[k] == "option" && b_first.trades.reason[k] == "cash-secured put", 1:nrow(b_first.trades)) > 0
end

@testset "the backtest of fund A is identical on two runs" begin
    a_second = backtest(fund_a, s);
    @test round(a_first.metrics.terminal; digits = 2) == round(a_second.metrics.terminal; digits = 2)
    @test [r.equity for r ∈ a_first.records] == [r.equity for r ∈ a_second.records]
    @test a_first.trades == a_second.trades
    @test a_first.notes == a_second.notes
end

# ---------------------------------------------------------------------------------------------------------
# The shapes the fund report reads (Task 13).
# ---------------------------------------------------------------------------------------------------------

@testset "the shapes of run_fund, backtest, and benchmarks_real" begin
    @test propertynames(a_first) == (:records, :trades, :notes, :metrics)
    @test a_first.records isa Vector{DayRecord} && a_first.notes isa Vector{String}
    @test propertynames(a_first.metrics) == (:terminal, :growth_rate, :sharpe, :max_drawdown, :turnover, :margin_calls)
    @test a_first.metrics.margin_calls isa Int
    @test names(a_first.trades) == ["date", "asset", "symbol", "side", "quantity", "legs", "cash", "reason"]
    @test eltype(a_first.trades.date) == Date && eltype(a_first.trades.cash) == Float64
    # An option row describes its legs, and a stock row has none -
    k = findfirst(j -> a_first.trades.asset[j] == "option", 1:nrow(a_first.trades));
    @test occursin(" call ", a_first.trades.legs[k]) && startswith(a_first.trades.legs[k], "sell ")
    k = findfirst(j -> a_first.trades.asset[j] == "stock", 1:nrow(a_first.trades));
    @test a_first.trades.legs[k] == ""
    # The benchmarks: four keys, one value for each record day -
    @test spy_benchmarks isa Dict{String,Vector{Float64}}
    @test sort(collect(keys(spy_benchmarks))) == ["60/40", "Equal weight", "SPY", "T-bills"]
    for key ∈ keys(spy_benchmarks)
        @test length(spy_benchmarks[key]) == length(spy_run.records)
    end
    # run_fund returns the records, the fills, and the notes -
    views = views_between(Date(2025, 1, 2), Date(2025, 1, 10), "fixed");
    result = run_fund(engine_fund(), views, s);
    @test propertynames(result) == (:records, :trades, :notes)
    @test length(result.records) == length(views) && result.records[end].equity == s.start_capital
end

# ---------------------------------------------------------------------------------------------------------
# Decision 1: the margin call guards, once per day, before the fund's orders.
# ---------------------------------------------------------------------------------------------------------

@testset "margin_call_orders places no orders for a cut of one cent or less" begin
    v = test_view(["AAA"], [100.0]);
    for ε ∈ (1e-10, 1e-7, 0.002)
        # A loan just above 70% of the stock value leaves a shortfall of about ε -
        b = new_book(0.0);
        b.shares["AAA"] = 1000.0;
        b.cash = -(70_000.0 + ε);
        @test margin_shortfall(b, v, s) > 0.0
        @test isempty(margin_call_orders(b, v, s))
    end
    # A cut above one cent sells shares -
    b = new_book(0.0);
    b.shares["AAA"] = 1000.0;
    b.cash = -70_000.03;
    orders = margin_call_orders(b, v, s);
    @test length(orders) == 1 && orders[1].side == :sell && orders[1].quantity > 0.0
end

@testset "step! starts a margin call only when the last close left more than one cent" begin
    fund = engine_fund();
    v = test_view(["AAA", "BBB"], [65.0, 65.0]; date = Date(2026, 12, 1));

    # The last close left USD 0.008: no margin call, although today's closes are far below the rule -
    b = margin_book();
    state = Dict{String,Any}("ξ_history" => [0.0], "margin_shortfall" => 0.008);
    notes = String[];
    trades = trade_table();
    record = step!(b, fund, v, state, 1, s; notes = notes, trades = trades);
    @test !record.margin_call && b.margin_calls == 0 && nrow(trades) == 0
    # The close leaves the shortfall for the next day's check -
    @test state["margin_shortfall"] ≈ margin_shortfall(b, v, s)
    @test state["margin_shortfall"] > 9_000.0

    # The next day, the margin call fills one order for each stock and counts one margin call -
    v2 = test_view(["AAA", "BBB"], [65.0, 65.0]; date = Date(2026, 12, 2));
    record = step!(b, fund, v2, state, 1, s; notes = notes, trades = trades);
    @test record.margin_call && b.margin_calls == 1
    @test nrow(trades) == 2 && all(r -> r == "margin call: sell", trades.reason)
    @test any(n -> occursin("margin call", n), notes)
    # The sales leave only the shortfall of the half-spreads -
    @test margin_shortfall(b, v2, s) < 100.0
end

@testset "a margin call runs before the fund's own orders (Review Focus 5)" begin
    # A pick day: the fund holds only cash, so its own orders sell every stock after the margin call -
    b = margin_book();
    state = Dict{String,Any}("margin_shortfall" => 500.0);
    trades = trade_table();
    v = test_view(["AAA", "BBB"], [65.0, 65.0]);
    record = step!(b, engine_fund(), v, state, 1, s; notes = String[], trades = trades);
    @test record.margin_call && b.margin_calls == 1
    @test nrow(trades) == 4
    @test trades.reason[1] == "margin call: sell" && trades.reason[2] == "margin call: sell"
    @test startswith(trades.reason[3], "equity sleeve") && startswith(trades.reason[4], "equity sleeve")
    @test isempty(b.shares)

    # A margin call on a book with covered calls keeps every short call covered -
    b5 = new_book(0.0);
    b5.shares["AAA"] = 300.0;
    b5.cash = -20_000.0;
    push!(b5.options, OptionPosition("AAA", :call, 120.0, Date(2026, 12, 18), -3));
    state5 = Dict{String,Any}("ξ_history" => [0.0], "margin_shortfall" => 1_000.0);
    trades5 = trade_table();
    record5 = step!(b5, engine_fund(), test_view(["AAA"], [70.0]), state5, 1, s; notes = String[], trades = trades5);
    @test record5.margin_call && b5.margin_calls == 1
    @test b5.shares["AAA"] >= 100 * net_short_calls(b5, "AAA")
    @test trades5.reason[1] == "margin call: buy back covered call" && trades5.reason[end] == "margin call: sell"
end

# ---------------------------------------------------------------------------------------------------------
# Decision 2: an option settles on its expiration day, at that day's close.
# ---------------------------------------------------------------------------------------------------------

@testset "an option settles on its expiration day, before the fund's orders" begin
    fund = engine_fund();
    b = new_book(10_000.0);
    push!(b.options, OptionPosition("AAA", :put, 50.0, Date(2026, 12, 4), -1));
    state = Dict{String,Any}("ξ_history" => [0.0]);
    notes = String[];

    # The day before the expiration, the put stays open -
    step!(b, fund, test_view(["AAA"], [45.0]; date = Date(2026, 12, 3)), state, 1, s; notes = notes);
    @test length(b.options) == 1

    # On the expiration day, the put is assigned at that day's close -
    record = step!(b, fund, test_view(["AAA"], [45.0]; date = Date(2026, 12, 4)), state, 1, s; notes = notes);
    @test isempty(b.options) && b.shares["AAA"] == 100.0 && b.cash ≈ 5_000.0
    @test any(n -> occursin("was assigned", n), notes)
    @test record.options == 0.0 && record.equity ≈ 5_000.0 + 100.0 * 45.0
end

@testset "interest is charged on the overnight debit, before a settlement changes the cash (ruling R54)" begin
    fund = engine_fund();
    monday = Date(2026, 12, 7);
    weekend = 3 * 0.065 / 360;

    # A put assigned on a Monday, with no overnight debit: the assignment's debit starts tonight, so no interest -
    b = new_book(0.0);
    b.shares["BBB"] = 1000.0;
    push!(b.options, OptionPosition("AAA", :put, 50.0, monday, -1));
    state = Dict{String,Any}("ξ_history" => [0.0]);
    step!(b, fund, test_view(["AAA", "BBB"], [45.0, 100.0]; date = monday), state, 3, s);
    @test b.interest == 0.0 && b.cash == -5_000.0 && b.shares["AAA"] == 100.0

    # A put assigned on a Monday, with an overnight debit of 10,000: interest on the 10,000 for the weekend only -
    b = new_book(0.0);
    b.shares["BBB"] = 1000.0;
    b.cash = -10_000.0;
    push!(b.options, OptionPosition("AAA", :put, 50.0, monday, -1));
    state = Dict{String,Any}("ξ_history" => [0.0]);
    step!(b, fund, test_view(["AAA", "BBB"], [45.0, 100.0]; date = monday), state, 3, s);
    @test b.interest ≈ 10_000.0 * weekend rtol = 1e-12
    @test b.cash ≈ -10_000.0 - 10_000.0 * weekend - 5_000.0 rtol = 1e-12

    # A covered call called away on a Monday, with an overnight debit of 20,000: the delivery repays the loan tonight,
    # and the weekend's interest is still owed -
    b = new_book(0.0);
    b.shares["AAA"] = 100.0;
    b.cash = -20_000.0;
    push!(b.options, OptionPosition("AAA", :call, 200.0, monday, -1));
    state = Dict{String,Any}("ξ_history" => [0.0]);
    step!(b, fund, test_view(["AAA"], [210.0]; date = monday), state, 3, s);
    @test isempty(b.shares) && isempty(b.options)
    @test b.interest ≈ 20_000.0 * weekend rtol = 1e-12
    @test b.interest ≈ 10.8333 atol = 1e-4
end

@testset "fund B pays interest on each overnight debit, also on the days of an assignment (ruling R54)" begin
    r = b_first.records;
    @test count(k -> occursin("was assigned", k), b_first.notes) > 0 && count(x -> x.loan > 0.0, r) > 0
    expected = 0.0;
    for t ∈ 2:length(r)
        days = Dates.value(r[t].date - r[t - 1].date);
        expected = expected + r[t - 1].loan * 0.065 / 360 * days;
    end
    @test r[end].interest ≈ expected rtol = 1e-12
end

# ---------------------------------------------------------------------------------------------------------
# Decision 3: the fixed estimates, and the estimates updated every trading day from fit_stop on.
# ---------------------------------------------------------------------------------------------------------

@testset "real views: the fixed estimates, USDG, the history, and the expirations" begin
    views = views_between(s.backtest_start, Date(2025, 2, 28), "fixed");
    v = views[1];
    @test v.date == Date(2025, 1, 2) && views[end].date == Date(2025, 2, 28)
    k = ticker_index(v, "AAPL");
    i = row_of(data.estimates, "AAPL");
    @test v.α[k] == data.estimates.α[i] && v.β[k] == data.estimates.β[i] && v.σ_ε[k] == data.estimates.σ_ε[i]
    @test v.sector[k] == data.universe.sector[row_of(data.universe, "AAPL")]
    # USDG closes at 1.0 and has no estimates -
    u = ticker_index(v, "USDG");
    @test v.close[u] == 1.0 && v.sector[u] == "ETF" && v.α[u] == 0.0 && v.β[u] == 0.0
    # The history holds every stored day up to today, and today's row is today's close -
    t = findfirst(d -> d == v.date, data.prices.dates);
    @test size(v.history, 1) == t && v.history[t, k] == v.close[k] && v.history[1, k] == data.prices.close[1, k]
    @test v.tbill == tbill_rate(data.tbill, v.date)
    @test v.expirations[1] == Date(2025, 1, 3) && v.expirations[end] > Date(2025, 12, 31)
    # The market signals of the SPY closes up to today -
    k_spy = ticker_index(v, "SPY");
    signals = market_signals(data.prices.close[1:t, k_spy], market_estimates(data.estimates).G);
    @test v.g̃_M == signals.g̃_M && v.ξ == signals.ξ
    @test_throws ArgumentError views_between(s.backtest_start, Date(2025, 2, 28), "frozen")
end

@testset "updated estimates: one ewls_update a day for each ticker, from the fixed estimates at fit_stop" begin
    fixed = views_between(s.backtest_start, Date(2025, 1, 31), "fixed");
    updated = views_between(s.backtest_start, Date(2025, 1, 31), "updated");
    @test length(updated) == length(fixed)

    # AAPL by hand: seed the six sums at fit_stop, then add one day at a time -
    k = ticker_index(updated[1], "AAPL");
    k_spy = ticker_index(updated[1], "SPY");
    i = row_of(data.estimates, "AAPL");
    market = market_estimates(data.estimates);
    sums = ewls_start(data.estimates.α[i], data.estimates.β[i], data.estimates.σ_ε[i], market.market_mean,
        market.market_variance, s.prior_weight);
    δ = 2.0^(-1.0 / s.half_life);
    t0 = findfirst(d -> d == s.fit_stop, data.prices.dates);
    for j ∈ 1:length(updated)
        t = t0 + j;
        g_i = (1.0 / s.Δt) * log(data.prices.close[t, k] / data.prices.close[t - 1, k]);
        g_m = (1.0 / s.Δt) * log(data.prices.close[t, k_spy] / data.prices.close[t - 1, k_spy]);
        sums = ewls_update(sums, g_i, g_m, δ);
        estimate = ewls_estimates(sums);
        @test updated[j].α[k] ≈ estimate.α rtol = 1e-12
        @test updated[j].β[k] ≈ estimate.β rtol = 1e-12
        @test updated[j].σ_ε[k] ≈ estimate.σ_ε rtol = 1e-12
    end
    @test updated[1].α[k] != fixed[1].α[k]
    # USDG keeps its estimates of 0, and the prices and signals are those of the fixed views -
    u = ticker_index(updated[1], "USDG");
    @test updated[end].α[u] == 0.0 && updated[end].close == fixed[end].close && updated[end].ξ == fixed[end].ξ

    # A start later than the day after fit_stop still updates from fit_stop on -
    late = views_between(Date(2025, 1, 15), Date(2025, 1, 31), "updated");
    @test late[1].date == Date(2025, 1, 15) && late[end].α[k] == updated[end].α[k]
end

@testset "update_estimates matches the course package (ruling R50)" begin
    table = DataFrame(ticker = ["AAA", "_market"], α = [0.05, 0.1], β = [1.1, 0.04], σ_ε = [0.2, 19.0]);
    tickers = ["AAA", "USDG"];
    sums = seed_estimates(tickers, table, s);
    @test isempty(sums[2]) && length(sums[1]) == 6
    package = ewls_init(0.05, 1.1, 0.2; half_life = s.half_life, prior_weight = s.prior_weight, market_mean = 0.1,
        market_variance = 0.04);
    rng = MersenneTwister(2026);
    for t ∈ 1:100
        g_m = 0.1 + 0.2 * randn(rng);
        g_i = 0.03 + 1.3 * g_m + 0.25 * randn(rng);
        ewls_update!(package, g_i, g_m);
        sums = update_estimates(sums, [g_i, 0.0], g_m, s);
    end
    estimates = read_estimates(sums, fixed_estimates(tickers, table));
    @test estimates.α[1] ≈ package.α atol = 1e-10
    @test estimates.β[1] ≈ package.β atol = 1e-10
    @test estimates.σ_ε[1] ≈ package.σ_ε atol = 1e-10
    @test estimates.α[2] == 0.0 && estimates.β[2] == 0.0 && estimates.σ_ε[2] == 0.0
    # A day without a growth rate keeps the sums, and the old list does not change -
    kept = update_estimates(sums, [NaN, 0.0], 0.1, s);
    @test kept[1] == sums[1]
    before = copy(sums[1]);
    update_estimates(sums, [0.2, 0.0], 0.1, s);
    @test sums[1] == before
    # A ticker without a row in the table has no estimates -
    @test isnan(fixed_estimates(["ZZZ"], table).α[1])
end

# ---------------------------------------------------------------------------------------------------------
# Decision 4: a utility basket that picks nothing holds cash, and the run goes on (Review Focus 4).
# ---------------------------------------------------------------------------------------------------------

@testset "a utility basket with every γ ≤ 0 holds cash in an engine run, and the run goes on" begin
    base = views_between(s.backtest_start, Date(2025, 3, 14), "fixed");
    views = MarketView[];
    for t ∈ 1:length(base)
        v = base[t];
        α = copy(v.α);
        if t <= 10
            # A large negative α makes every γ score negative -
            α = fill(-10.0, length(v.α));
        end
        push!(views, MarketView(v.date, v.tickers, v.close, v.history, v.sector, v.tbill, v.expirations, α, v.β, v.σ_ε,
            v.g̃_M, v.ξ));
    end
    fund = engine_fund(equity = "utility_basket", equity_weight = 0.6, fixed_income_weight = 0.4,
        tickers = ["AAPL", "MSFT", "JPM", "XOM", "KO", "PG", "JNJ", "HD", "CAT", "LIN"]);
    result = run_fund(fund, views, s);
    @test length(result.records) == length(views)
    @test any(n -> occursin("no stock in the utility basket has a positive γ score", n), result.notes)
    @test isempty(error_notes(result.notes))
    # On the first day, the fund buys only SGOV, and the equity sleeve stays in cash -
    first_day = filter(row -> row.date == views[1].date, result.trades);
    @test nrow(first_day) == 1 && first_day.symbol[1] == "SGOV"
    @test result.records[10].stock_long ≈ 0.4 * s.start_capital rtol = 0.05
    # A later pick day buys the basket -
    later = filter(row -> row.date > views[10].date && startswith(row.reason, "equity sleeve") && row.side == "buy",
        result.trades);
    @test nrow(later) > 0
end

@testset "minimum variance with an empty ticker list holds SGOV and cash in an engine run (Review Focus 4)" begin
    views = views_between(s.backtest_start, Date(2025, 3, 14), "fixed");
    fund = engine_fund(equity = "minimum_variance", equity_weight = 0.6, fixed_income_weight = 0.4, tickers = String[]);
    result = run_fund(fund, views, s);
    @test length(result.records) == length(views)
    @test isempty(error_notes(result.notes))
    @test any(n -> occursin("the minimum variance sleeve has no ticker with a price and estimates today", n), result.notes)
    # Every fill buys or sells SGOV, so the fund holds only SGOV and cash -
    @test nrow(result.trades) > 0 && all(x -> x == "SGOV", result.trades.symbol)
    last_record = result.records[end];
    @test last_record.stock_long ≈ 0.4 * last_record.equity rtol = 0.01
    @test last_record.stock_short == 0.0 && last_record.options == 0.0 && last_record.loan == 0.0
end

# ---------------------------------------------------------------------------------------------------------
# The measures and the benchmarks.
# ---------------------------------------------------------------------------------------------------------

@testset "the measures match the course package" begin
    wealth = [101_000.0, 99_000.0, 104_000.0, 102_500.0, 108_000.0];
    rates = fill(0.04, 5);
    package = realized_scorecard(vcat(100_000.0, wealth); g_f = 0.04, Δt = s.Δt);
    @test sharpe_ratio(wealth, 100_000.0, rates, s.Δt) ≈ package.realized_sharpe
    @test max_drawdown(wealth, 100_000.0) ≈ package.max_drawdown
    records = DayRecord[];
    for t ∈ 1:5
        push!(records, DayRecord(Date(2025, 1, 1) + Day(t), wealth[t], 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, t == 3));
    end
    trades = trade_table();
    push!(trades, (Date(2025, 1, 2), "stock", "SPY", "buy", 10.0, "", -50_000.0, "test"));
    push!(trades, (Date(2025, 1, 3), "option", "SPY", "sell", 1.0, "sell 1 SPY call 600.0 2025-01-17", 300.0, "test"));
    m = fund_metrics(records, trades, rates, s);
    @test m.terminal == 108_000.0
    @test m.growth_rate ≈ package.realized_growth
    @test m.sharpe ≈ package.realized_sharpe && m.max_drawdown ≈ package.max_drawdown
    @test m.turnover ≈ 50_300.0 / (5 * s.Δt) / mean(wealth)
    @test m.margin_calls == 1
    # A fund whose wealth does not move has no Sharpe ratio, also at a constant T-bill rate that is not 0 (ruling R55) -
    @test isnan(sharpe_ratio(fill(100_000.0, 5), 100_000.0, zeros(5), s.Δt))
    for rate ∈ (0.0431, 0.0523, 0.037)
        @test isnan(sharpe_ratio(fill(100_000.0, 252), 100_000.0, fill(rate, 252), s.Δt))
    end
    # Cash that grows at the T-bill rate has no excess growth rate, so it has no Sharpe ratio either -
    views = views_between(s.backtest_start, Date(2025, 6, 30), "fixed");
    cash = tbill_wealth(views, s);
    rates = [v.tbill for v ∈ views];
    @test isnan(sharpe_ratio(cash[2:end], cash[1], rates[2:end], s.Δt))
    # A wealth that does move keeps its Sharpe ratio -
    @test isfinite(sharpe_ratio(wealth, 100_000.0, fill(0.0431, 5), s.Δt))
end

@testset "a wealth at or below zero: the drawdown stops at 1.0, and the turnover is NaN (ruling R55)" begin
    # A wealth that falls below zero has lost the whole peak, so the drawdown is 1.0 -
    @test max_drawdown([110_000.0, -5_000.0, 20_000.0], 100_000.0) == 1.0
    @test max_drawdown([110_000.0, 0.0], 100_000.0) == 1.0
    # A mean equity at or below zero gives the turnover no meaning, so it is NaN, and the growth rate is -Inf -
    records = DayRecord[];
    equity = [50_000.0, -60_000.0, -70_000.0];
    for t ∈ 1:3
        push!(records, DayRecord(Date(2025, 1, 1) + Day(t), equity[t], 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, false));
    end
    trades = trade_table();
    push!(trades, (Date(2025, 1, 2), "stock", "SPY", "buy", 10.0, "", -50_000.0, "test"));
    m = fund_metrics(records, trades, fill(0.04, 3), s);
    @test isnan(m.turnover) && m.max_drawdown == 1.0 && m.growth_rate == -Inf && isnan(m.sharpe)
end

@testset "the benchmarks start from the starting capital and pay the half-spread" begin
    hs = s.stock_half_spread;
    bench = benchmarks_real(fund_b, s);
    views = views_between(s.backtest_start, data.prices.dates[end], "fixed");
    for key ∈ ("SPY", "Equal weight", "60/40")
        @test bench[key][1] ≈ s.start_capital / (1.0 + hs) rtol = 1e-12
    end
    # SPY is bought on the first day and held -
    k_spy = ticker_index(views[1], "SPY");
    @test bench["SPY"][end] ≈ s.start_capital / (1.0 + hs) * views[end].close[k_spy] / views[1].close[k_spy] rtol = 1e-12
    # Cash grows at the T-bill rate of each day of the run, the first day included, as in the stress test. So cash has
    # an NPV of zero over the horizon of the run -
    growth = 0.0;
    for t ∈ 1:length(views)
        growth = growth + views[t].tbill * s.Δt;
    end
    @test bench["T-bills"][1] ≈ s.start_capital * exp(views[1].tbill * s.Δt) rtol = 1e-12
    @test bench["T-bills"][end] ≈ s.start_capital * exp(growth) rtol = 1e-12
    @test bench["T-bills"][end] * exp(-growth) - s.start_capital ≈ 0.0 atol = 1e-8
    # The equal weight benchmark holds the fund's 10 tickers, and the other benchmarks rebalance on the first trading
    # day of each month -
    @test equal_weight_tickers(fund_b, views[1]) == fund_b.tickers
    @test length(equal_weight_tickers(engine_fund(), views[1])) == count(x -> x != "ETF", views[1].sector)
    monthly = rebalance_days(views);
    @test monthly[1] && count(monthly) == 12 * (year(views[end].date) - 2025) + month(views[end].date)
    # A buy-and-hold weight of 1.0 never trades after the first day, and monthly rebalancing changes the wealth -
    once = fill(false, length(views));
    once[1] = true;
    held = rebalanced_wealth(views, ["SPY", "TLT"], [0.6, 0.4], once, s);
    @test held[1] ≈ bench["60/40"][1] && held[end] != bench["60/40"][end]
end
