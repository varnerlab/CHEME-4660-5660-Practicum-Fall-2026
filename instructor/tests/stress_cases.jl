# The cases of test_stress.jl: the synthetic views, the stress test, and the gates (src/Stress.jl). test_stress.jl runs
# this file inside a sandbox module that holds the supplied code and the Advanced references, so every name here is a
# name of the sandbox, and Main keeps its track file. The file name does not start with test_, so
# runtests.jl does not run it on its own.

s = load_config(joinpath(_ROOT, "config", "defaults.toml"));
example_funds = load_funds(joinpath(_ROOT, "config", "funds.toml"), "standard").funds;
fund_a = example_funds[1];
fund_b = example_funds[2];
generator = load_generator(joinpath(_ROOT, "data", "generator.jld2"));
prices = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
universe = load_universe(joinpath(_ROOT, "data", "universe.csv"));
estimates = load_estimates(joinpath(_ROOT, "data", "estimates.csv"));
tbill = load_tbill(joinpath(_ROOT, "data", "tbill.csv"));

# The synthetic days come after the last stored day, so every one takes the last stored T-bill rate -
last_rate = tbill_rate(tbill, prices.dates[end]);
number_of_real_days = length(prices.dates);
number_of_stored = length(prices.tickers);

# ---------------------------------------------------------------------------------------------------------
# Helpers of this file.
# ---------------------------------------------------------------------------------------------------------

# A fund built directly, without load_funds: a fund that holds only cash, with the given settings changed -
function stress_fund(; settings...)::NamedTuple
    base = (name = "test_fund", design = "menu", equity = "none", equity_weight = 0.0, tickers = String[],
        basket_per_sector = 3, estimates = "fixed", options = "none", option_tickers = String[], put_kind = "each_stock",
        moneyness = 0.05, width = 0.05, spread = "bull_put", days_to_expiration = 30, fixed_income = "SGOV",
        fixed_income_weight = 0.0, leverage = 1.0, expert_settings = Dict{String,Any}());
    return merge(base, (; settings...));
end

# The column of a ticker in the views -
function view_column(view::MarketView, ticker::String)::Int
    for k ∈ 1:length(view.tickers)
        if view.tickers[k] == ticker
            return k;
        end
    end
    return 0;
end

# A hand-built stress result: three paths, with hand-picked terminals, drawdowns, and Sharpe ratios -
hand = (terminal = [110_000.0, 95_000.0, 120_000.0], drawdown = [0.1, 0.3, 0.2], sharpe = [0.5, 0.1, 0.4],
    npv = [5_000.0, -10_000.0, 15_000.0], margin_calls = [0, 0, 0], comparison_terminal = [105_000.0, 100_000.0, 108_000.0],
    benchmarks = Dict{String,Vector{Float64}}(), percentiles = zeros(0, 5), comparison = "60/40", notes = String[]);

gate_names = ["Median Sharpe", "Median maximum drawdown", "Failure rate", "Median terminal wealth versus 60/40",
    "CVaR of the loss"];

# ---------------------------------------------------------------------------------------------------------
# The gates.
# ---------------------------------------------------------------------------------------------------------

@testset "gates on a hand-built result" begin
    table = gates(hand, s);
    @test names(table) == ["gate", "value", "limit", "passed"]
    @test table.gate == gate_names
    # Median Sharpe 0.4 ≥ 0.3, median drawdown 0.2 ≤ 0.25, failure 1/3 > 0.10 (one negative NPV), median terminal
    # 110,000 ≥ 105,000, and CVaR 0.10 ≤ 0.20. The losses are 5,000 below 0, 10,000, and 15,000 below 0. Their 0.95
    # quantile is 8,500, so only the loss of 10,000 is in the tail, and the CVaR is 10,000 / 100,000 = 0.10 -
    @test table.passed == [true, true, false, true, true]
    @test table.value ≈ [0.4, 0.2, 1 / 3, 110_000.0, 0.10]
    @test table.limit ≈ [0.3, 0.25, 0.10, 105_000.0, 0.20]
    @test eltype(table.passed) == Bool

    # A comparison fund with a higher median, and a loss of 30,000 on the worst path, fail the last two gates -
    worse = merge(hand, (comparison_terminal = [111_000.0, 100_000.0, 130_000.0], npv = [-1.0, -30_000.0, 15_000.0]));
    @test gates(worse, s).passed == [true, true, false, false, false]
    @test gates(worse, s).value[5] ≈ 0.30

    # The level of the CVaR comes from the settings. At the level 0.5, the VaR is the median loss, 5,000 below 0, so
    # the tail holds the losses of 5,000 below 0 and 10,000, and the CVaR is 2,500 / 100,000 = 0.025 -
    @test gates(hand, merge(s, (gate_cvar_level = 0.5,))).value[5] ≈ 0.025
end

@testset "a gate passes at its limit" begin
    # Ten paths: one has a negative NPV, so the failure rate is 0.10. Its loss of 20,000 is the only loss at or above
    # the 0.95 quantile, so the CVaR is 20,000 / 100,000 = 0.20 -
    at_limit = (terminal = vcat([99_999.0], fill(105_000.0, 9)), drawdown = fill(0.25, 10), sharpe = fill(0.3, 10),
        npv = vcat([-20_000.0], fill(0.0, 9)), margin_calls = zeros(Int, 10), comparison_terminal = fill(105_000.0, 10),
        benchmarks = Dict{String,Vector{Float64}}(), percentiles = zeros(0, 5), comparison = "60/40", notes = String[]);
    @test gates(at_limit, s).passed == [true, true, true, true, true]
    @test gates(at_limit, s).value[3] == 0.10
    @test gates(at_limit, s).value[5] == 0.20
end

@testset "a path that ends above the starting capital, but below cash at the T-bill rate, is a failure" begin
    # Path 1 ends at 103,000, above the starting capital of 100,000, with an NPV of 1,000 below 0 -
    above_start = merge(hand, (terminal = [103_000.0, 110_000.0, 120_000.0], npv = [-1_000.0, 5_000.0, 15_000.0]));
    @test gates(above_start, s).value[3] ≈ 1 / 3
    @test !gates(above_start, s).passed[3]
end

@testset "a NaN Sharpe ratio counts as the lowest Sharpe ratio, so it counts against the gate" begin
    # Sorted, the Sharpe ratios are NaN (lowest), 0.4, and 0.5, so the median is 0.4. Skipping the NaN would give 0.45 -
    one_nan = merge(hand, (sharpe = [0.5, NaN, 0.4],));
    @test gates(one_nan, s).value[1] == 0.4
    @test gates(one_nan, s).passed[1]
    # Two NaN paths of three put the median at the lowest value, so the gate fails -
    two_nan = merge(hand, (sharpe = [0.5, NaN, NaN],));
    @test gates(two_nan, s).value[1] == -Inf
    @test !gates(two_nan, s).passed[1]
    all_nan = merge(hand, (sharpe = [NaN, NaN, NaN],));
    @test !gates(all_nan, s).passed[1]
end

@testset "gates check the result" begin
    @test_throws ArgumentError gates(merge(hand, (terminal = Float64[], drawdown = Float64[], sharpe = Float64[],
        npv = Float64[], comparison_terminal = Float64[])), s)
    @test_throws ArgumentError gates(merge(hand, (comparison_terminal = [105_000.0],)), s)
    @test_throws ArgumentError gates(merge(hand, (npv = [5_000.0, NaN, 15_000.0],)), s)
end

# ---------------------------------------------------------------------------------------------------------
# The synthetic views.
# ---------------------------------------------------------------------------------------------------------

short_days = 21;
calm_settings = merge(s, (depeg_chance = 0.0,));
views = synthetic_views(generator, prices, calm_settings; path = 1, days = short_days, seed = s.seed,
    estimates_mode = "fixed");

@testset "synthetic views: the dates, the tickers, and the history" begin
    @test length(views) == short_days
    # The business days after the last stored day, from the holiday calendar -
    calendar = trading_days(prices.dates[end] + Day(1), prices.dates[end] + Day(60));
    for t ∈ 1:short_days
        @test views[t].date == calendar[t]
    end
    # The stored tickers, then USDG -
    @test views[1].tickers == vcat(prices.tickers, ["USDG"])
    # The history holds the stored closes, then the synthetic days through today -
    for t ∈ (1, short_days)
        @test size(views[t].history) == (number_of_real_days + t, number_of_stored + 1)
        @test isequal(views[t].history[1:number_of_real_days, 1:number_of_stored], prices.close)
        @test isequal(views[t].history[end, :], views[t].close)
    end
    @test views[1].history isa SubArray
    # The views use the fixed estimates and the market signals of the SPY closes up to today -
    fixed = fixed_estimates(views[1].tickers, estimates);
    @test views[5].α == fixed.α && views[5].β == fixed.β && views[5].σ_ε == fixed.σ_ε
    k_spy = view_column(views[1], "SPY");
    signals = market_signals(collect(views[5].history[:, k_spy]), market_estimates(estimates).G);
    @test views[5].g̃_M == signals.g̃_M && views[5].ξ == signals.ξ
    # The T-bill rate, and the expirations from today on -
    @test all(t -> views[t].tbill == last_rate, 1:short_days)
    @test !isempty(views[1].expirations) && views[1].expirations[1] >= views[1].date
    @test views[end].expirations[end] > views[end].date + Day(300)
end

@testset "synthetic views: each generator ticker grows at the generator's growth rate, from seed + path" begin
    # The growth rates of the generator, from the seed of path 1 -
    G = synthetic_growth(generator, short_days, s.seed + 1);
    largest_gap = 0.0;
    for i ∈ 1:length(generator.tickers)
        k = view_column(views[1], generator.tickers[i]);
        for t ∈ 1:short_days
            previous = prices.close[end, k];
            if t > 1
                previous = views[t - 1].close[k];
            end
            g = (1.0 / s.Δt) * log(views[t].close[k] / previous);
            largest_gap = max(largest_gap, abs(g - G[t, i]));
        end
    end
    @test largest_gap < 1e-8
    # SGOV is not in the generator: it grows at the T-bill rate -
    k_sgov = view_column(views[1], "SGOV");
    @test views[1].close[k_sgov] ≈ prices.close[end, k_sgov] * exp(last_rate * s.Δt) rtol = 1e-14
    @test views[short_days].close[k_sgov] ≈ prices.close[end, k_sgov] * exp(last_rate * s.Δt * short_days) rtol = 1e-12
    # Without a depeg, USDG closes at 1.00 on every day -
    k_usdg = view_column(views[1], "USDG");
    @test all(t -> views[t].close[k_usdg] == 1.0, 1:short_days)
    # Another path draws another market -
    other = synthetic_views(generator, prices, calm_settings; path = 2, days = short_days, seed = s.seed,
        estimates_mode = "fixed");
    @test other[end].close[view_column(other[1], "AAPL")] != views[end].close[view_column(views[1], "AAPL")]
end

@testset "the depeg uses its own random numbers, so adding the depeg does not change the stock paths" begin
    depeg_settings = merge(s, (depeg_chance = 1.0,));
    calm = synthetic_views(generator, prices, calm_settings; path = 2, days = s.stress_days, seed = s.seed,
        estimates_mode = "fixed");
    shocked = synthetic_views(generator, prices, depeg_settings; path = 2, days = s.stress_days, seed = s.seed,
        estimates_mode = "fixed");
    k_usdg = view_column(calm[1], "USDG");
    same_stocks = true;
    for t ∈ 1:s.stress_days
        if !isequal(calm[t].close[1:(k_usdg - 1)], shocked[t].close[1:(k_usdg - 1)])
            same_stocks = false;
        end
    end
    @test same_stocks
    @test calm[end].ξ == shocked[end].ξ
    # The depeg holds USDG at 1 − depeg_depth for depeg_days trading days in a row, or until the path ends -
    usdg = [shocked[t].close[k_usdg] for t ∈ 1:s.stress_days];
    depeg_rows = findall(x -> x != 1.0, usdg);
    @test !isempty(depeg_rows)
    @test all(x -> x == 1.0 - s.depeg_depth, usdg[depeg_rows])
    @test depeg_rows == collect(depeg_rows[1]:depeg_rows[end])
    @test length(depeg_rows) == min(s.depeg_days, s.stress_days - depeg_rows[1] + 1)
    @test all(t -> calm[t].close[k_usdg] == 1.0, 1:s.stress_days)
    # The USDG closes of the path are those of usdg_closes -
    @test usdg == usdg_closes(depeg_settings; path = 2, days = s.stress_days, seed = s.seed)
end

@testset "the chance of a depeg on a path is depeg_chance times the length of the path in years" begin
    # With the chance in config/defaults.toml, 0.02 a year, about 2 of 100 one-year paths hold a depeg -
    with_depeg = 0;
    for path ∈ 1:1000
        if minimum(usdg_closes(s; path = path, days = s.stress_days, seed = s.seed)) < 1.0
            with_depeg = with_depeg + 1;
        end
    end
    @test 5 <= with_depeg <= 40
    # A chance of 1.0 a year puts a depeg on every one-year path, and a chance of 0 on none -
    @test all(p -> minimum(usdg_closes(merge(s, (depeg_chance = 1.0,)); path = p, days = 252, seed = s.seed)) < 1.0, 1:50)
    @test all(p -> minimum(usdg_closes(calm_settings; path = p, days = 252, seed = s.seed)) == 1.0, 1:50)
end

@testset "synthetic views check their inputs" begin
    @test_throws ArgumentError synthetic_views(generator, prices, s; path = 1, days = 5, seed = s.seed,
        estimates_mode = "frozen")
    @test_throws ArgumentError synthetic_views(generator, prices, s; path = 1, days = 0, seed = s.seed,
        estimates_mode = "fixed")
    # A generator that starts on another day than the stored prices -
    moved = merge(generator, (start_date = prices.dates[end - 1],));
    @test_throws ArgumentError synthetic_views(moved, prices, s; path = 1, days = 5, seed = s.seed,
        estimates_mode = "fixed")
end

@testset "updated estimates continue from the last stored day into the synthetic days" begin
    updated_views = synthetic_views(generator, prices, calm_settings; path = 1, days = short_days, seed = s.seed,
        estimates_mode = "updated");
    # The same market as the fixed views -
    @test isequal(updated_views[end].close, views[end].close)
    # The six sums start at fit_stop and take one ewls_update a day through the stored days, then the synthetic days -
    tickers = updated_views[1].tickers;
    sums = seed_estimates(tickers, estimates, s);
    fixed = fixed_estimates(tickers, estimates);
    k_spy = view_column(updated_views[1], "SPY");
    panel = updated_views[end].history;
    for t ∈ 2:size(panel, 1)
        if t <= number_of_real_days && prices.dates[t] <= s.fit_stop
            continue;
        end
        g = fill(NaN, length(tickers));
        for k ∈ 1:length(tickers)
            if isfinite(panel[t, k]) && isfinite(panel[t - 1, k]) && panel[t, k] > 0.0 && panel[t - 1, k] > 0.0
                g[k] = (1.0 / s.Δt) * log(panel[t, k] / panel[t - 1, k]);
            end
        end
        sums = update_estimates(sums, g, g[k_spy], s);
        if t == number_of_real_days + 1
            day_one = read_estimates(sums, fixed);
            @test updated_views[1].β == day_one.β && updated_views[1].α == day_one.α
        end
    end
    last_day = read_estimates(sums, fixed);
    @test updated_views[end].α == last_day.α && updated_views[end].β == last_day.β &&
          updated_views[end].σ_ε == last_day.σ_ε
    @test updated_views[end].β != views[end].β
end

# ---------------------------------------------------------------------------------------------------------
# The stress test.
# ---------------------------------------------------------------------------------------------------------

first_run = stress(fund_a, s; paths = 2);
second_run = stress(fund_a, s; paths = 2);

@testset "two stress runs with the same seed give identical terminals" begin
    @test first_run.terminal == second_run.terminal
    @test first_run.comparison_terminal == second_run.comparison_terminal
    @test first_run.percentiles == second_run.percentiles
    # The two paths differ, and another seed draws other paths -
    @test first_run.terminal[1] != first_run.terminal[2]
    other_seed = stress(fund_a, merge(s, (seed = s.seed + 100,)); paths = 2);
    @test other_seed.terminal != first_run.terminal
    # The example fund runs without an error note -
    @test isempty(first_run.notes)
end

@testset "the shapes of stress, as the report reads them" begin
    days = s.stress_days;
    @test length(first_run.terminal) == 2 && length(first_run.drawdown) == 2 && length(first_run.sharpe) == 2
    @test length(first_run.npv) == 2
    @test first_run.margin_calls isa Vector{Int} && length(first_run.margin_calls) == 2
    # The benchmarks: one ending wealth per path for each of the four -
    @test first_run.benchmarks isa Dict{String,Vector{Float64}}
    @test sort(collect(keys(first_run.benchmarks))) == ["60/40", "Equal weight", "SPY", "T-bills"]
    @test all(name -> length(first_run.benchmarks[name]) == 2, collect(keys(first_run.benchmarks)))
    # Cash at the T-bill rate grows over the same horizon as the NPV discount -
    @test first_run.benchmarks["T-bills"] ≈ fill(s.start_capital * exp(last_rate * s.Δt * days), 2) rtol = 1e-12
    @test net_present_value(first_run.benchmarks["T-bills"][1], fill(last_rate, days), s) ≈ 0.0 atol = 1e-8
    # The stress test's cash is the backtest's tbill_wealth on the views of the path, with the same day count -
    path_views = synthetic_views(generator, prices, s; path = 1, days = days, seed = s.seed, estimates_mode = "fixed");
    @test first_run.benchmarks["T-bills"][1] == tbill_wealth(path_views, s)[days]
    # The comparison fund of a Standard fund is the 60/40 benchmark, on the same paths, and it is never empty -
    @test first_run.comparison == "60/40"
    @test first_run.comparison_terminal == first_run.benchmarks["60/40"]
    # The percentiles: (days + 1) × 5, row 1 the start, each row in increasing order, and the median of the last row -
    @test size(first_run.percentiles) == (days + 1, 5)
    @test all(first_run.percentiles[1, :] .== s.start_capital)
    @test all(t -> issorted(first_run.percentiles[t, :]), 1:(days + 1))
    @test first_run.percentiles[end, 3] ≈ median(first_run.terminal) rtol = 1e-12
    # The discount: 1 on day 0, one entry per day, and the median wealth on the last day discounts to the median NPV -
    @test length(first_run.discount) == days + 1 && first_run.discount[1] == 1.0
    @test first_run.percentiles[end, 3] * first_run.discount[end] - s.start_capital ≈ median(first_run.npv) rtol = 1e-9
    # SPY on the same paths: (days + 1) × 5, row 1 the start, and the median of the last row is the median of the SPY
    # benchmark at the end of the paths -
    @test size(first_run.spy_percentiles) == (days + 1, 5)
    @test all(first_run.spy_percentiles[1, :] .== s.start_capital)
    @test first_run.spy_percentiles[end, 3] ≈ median(first_run.benchmarks["SPY"]) rtol = 1e-12
    # The NPV discounts the terminal wealth at the T-bill rate over the length of the path, then subtracts the start -
    @test first_run.npv ≈ first_run.terminal .* exp(-last_rate * days * s.Δt) .- s.start_capital rtol = 1e-12
    # The gates of the result -
    table = gates(first_run, s);
    @test table.gate == gate_names
    @test table.limit[4] == median(first_run.comparison_terminal)
    @test_throws ArgumentError stress(fund_a, s; paths = 0)
end

# A leverage-2.0 SPY fund gets no margin call on 200 synthetic paths: its sleeve
# trades back to 2.0 times its equity on each pick day, and a market turn starts a pick, so a margin call needs a fall of
# about 28.6% between two pick days, and the largest 21-day fall of SPY on 200 paths is 25.6%. A volatile stock falls
# that far between pick days on many paths, so the margin calls are tested with MRNA, and the SPY pair tests what
# leverage does to SPY on these paths: a larger drawdown.
@testset "a leverage-2.0 fund has more margin calls than the leverage-1.0 fund over 50 paths" begin
    volatile_fund = stress_fund(equity = "minimum_variance", equity_weight = 1.0, tickers = ["MRNA"]);
    volatile_calls = stress(volatile_fund, s; paths = 50).margin_calls;
    lever_calls = stress(merge(volatile_fund, (leverage = 2.0,)), s; paths = 50).margin_calls;
    @test sum(lever_calls) > sum(volatile_calls)
    @test count(c -> c > 0, lever_calls) >= 5
    # A fund without a loan never has a margin call -
    @test sum(volatile_calls) == 0
end

@testset "a leverage-2.0 SPY fund has a larger drawdown than the leverage-1.0 SPY fund" begin
    spy_fund = stress_fund(equity = "minimum_variance", equity_weight = 1.0, tickers = ["SPY"]);
    spy_run = stress(spy_fund, s; paths = 20);
    lever_run = stress(merge(spy_fund, (leverage = 2.0,)), s; paths = 20);
    @test median(lever_run.drawdown) > median(spy_run.drawdown)
    @test sum(spy_run.margin_calls) == 0
    @test isempty(spy_run.notes) && isempty(lever_run.notes)
end

@testset "a USDG-only fund loses 12% when a depeg follows its first purchase" begin
    # The reward is 0 here, so that the reward credited before the depeg does not lift the fund's value -
    usdg_fund = stress_fund(fixed_income = "USDG", fixed_income_weight = 1.0);
    depeg_settings = merge(s, (depeg_chance = 1.0, usdg_rate = 0.0));
    for path ∈ 1:3
        path_views = synthetic_views(generator, prices, depeg_settings; path = path, days = s.stress_days,
            seed = s.seed, estimates_mode = "fixed");
        run = run_fund(usdg_fund, path_views, depeg_settings);
        lowest = minimum([run.records[t].equity for t ∈ 1:length(run.records)]);
        @test lowest <= (1.0 - s.depeg_depth) * s.start_capital
        @test isempty(filter(n -> startswith(n, "error"), run.notes))
    end
    # The same fund without the depeg never falls below its start by more than the half-spread -
    calm_run = stress(usdg_fund, merge(calm_settings, (usdg_rate = 0.0,)); paths = 2);
    @test minimum(calm_run.percentiles) >= s.start_capital * (1.0 - 2 * s.usdg_half_spread)

    # If a depeg starts on day one, the fund buys at the lower close -
    @test usdg_closes(depeg_settings; path = 1, days = s.stress_days, seed = 126)[1] == 1.0 - s.depeg_depth
    first_day = synthetic_views(generator, prices, depeg_settings; path = 1, days = s.stress_days, seed = 126,
        estimates_mode = "fixed");
    first_day_run = run_fund(usdg_fund, first_day, depeg_settings);
    @test first_day_run.records[1].equity >= s.start_capital * (1.0 - 2 * s.usdg_half_spread)
end

updated_a = merge(fund_a, (estimates = "updated",));
updated_run = stress(updated_a, s; paths = 2);

@testset "an Advanced fund with updated estimates is compared with the same fund on fixed estimates" begin
    @test updated_run.comparison == "the same fund with fixed estimates"
    # The comparison fund runs on the same paths: its terminals are those of fund A with fixed estimates -
    @test updated_run.comparison_terminal == first_run.terminal
    # The benchmarks do not depend on the estimates -
    @test updated_run.benchmarks == first_run.benchmarks
    @test gates(updated_run, s).gate[4] == "Median terminal wealth versus the same fund with fixed estimates"
    @test gates(updated_run, s).limit[4] == median(first_run.terminal)
    @test isempty(updated_run.notes)
    # An Expert fund compares with 60/40, even with updated estimates -
    @test comparison_name(merge(updated_a, (design = "expert",))) == "60/40"
    @test comparison_name(fund_a) == "60/40"
    @test comparison_name(updated_a) == "the same fund with fixed estimates"
end
