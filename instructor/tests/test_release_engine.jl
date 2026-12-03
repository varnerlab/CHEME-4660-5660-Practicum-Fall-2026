# Tests of the engine changes of practicum release 2026.2: the copy of the Expert settings that decide gets (item 11),
# the monthly expirations of the tickers without weekly options (item 12), the wheel after a put assigned the day
# after its sale (item 13), the leg rules of option orders (item 19), the check of an Expert fund's state (item 20),
# the debit spreads sized at the prices of the fill (item 21), and the purchases of a leverage-1.0 fund that the cash
# pays for (item 22). The menu cases run in a sandbox with the supplied code and the Advanced references. The Expert
# cases run in a sandbox with the supplied code and a test decide, so Main keeps the track file that Include.jl loaded.

# The supplied files the engine uses, in the order of Include.jl -
const RELEASE_ENGINE_FILES = ["Config.jl", "Pricing.jl", "Data.jl", "Types.jl", "Book.jl", "Estimates.jl",
    "Generator.jl", "Paper.jl", "Menu.jl", "Engine.jl", "Backtest.jl", "Stress.jl"];

# A sandbox module with the supplied code, the test helpers, and one track file -
function release_sandbox(name::Symbol, track_file::String)::Module
    sandbox = Module(name);
    Core.eval(sandbox, :(using Test, Dates, DataFrames));
    Core.eval(sandbox, :(const _ROOT = $(_ROOT)));
    for file ∈ RELEASE_ENGINE_FILES
        Base.include(sandbox, joinpath(_ROOT, "src", file));
    end
    Base.include(sandbox, joinpath(_ROOT, "instructor", "tests", "helpers.jl"));
    Base.include(sandbox, track_file);
    return sandbox;
end

# The message of the error that a call stops with, or "" when the call returns -
function release_error_message(f::Function, args...; kwargs...)::String
    try
        f(args...; kwargs...);
    catch err
        return sprint(showerror, err);
    end
    return "";
end

# The menu sandbox, with the Advanced references -
RM = release_sandbox(:ReleaseMenu, joinpath(_ROOT, "instructor", "reference", "Advanced.jl"));
rs = RM.load_config(joinpath(_ROOT, "config", "defaults.toml"));

# A fund built directly, without load_funds: a fund that holds only cash, with the given settings changed -
function release_fund(; settings...)::NamedTuple
    base = (name = "test_fund", design = "menu", equity = "none", equity_weight = 0.0, tickers = String[],
        basket_per_sector = 3, estimates = "fixed", options = "none", option_tickers = String[], put_kind = "each_stock",
        moneyness = 0.05, width = 0.05, spread = "bull_put", days_to_expiration = 30, fixed_income = "SGOV",
        fixed_income_weight = 0.0, leverage = 1.0, expert_settings = Dict{String,Any}());
    return merge(base, (; settings...));
end

# A market view of the menu sandbox with the listed expirations of the next 120 days -
function release_view(tickers::Vector{String}, closes::Vector{Float64}; date::Date = Date(2026, 12, 1))
    base = RM.test_view(tickers, closes; date = date);
    expirations = RM.listed_expirations(date, RM.trading_days(date, date + Day(120)));
    n = length(tickers);
    return RM.MarketView(date, base.tickers, base.close, base.history, base.sector, base.tbill, expirations, zeros(n),
        ones(n), fill(0.2, n), 0.0, 0.0);
end

# The expiration of each leg of the option trades of a run on one ticker. The legs text ends with the expiration -
function release_trade_expirations(trades::DataFrame, ticker::String)::Vector{Date}
    found = Date[];
    for i ∈ 1:nrow(trades)
        if trades.asset[i] == "option" && trades.symbol[i] == ticker
            words = split(trades.legs[i]);
            push!(found, Date(words[end]));
        end
    end
    return found;
end

# The views of the first quarter of 2025, from the stored prices -
release_data = RM.load_market_data();
release_quarter = RM.real_views(release_data.prices, release_data.universe, release_data.estimates, release_data.tbill,
    rs; start = Date(2025, 1, 2), stop = Date(2025, 3, 31), estimates_mode = "fixed");

# ---------------------------------------------------------------------------------------------------------
# Item 12: the monthly expirations of the tickers without weekly options.
# ---------------------------------------------------------------------------------------------------------

@testset "monthly expirations: the week of the third Friday" begin
    # The 2025 expirations keep one in each month, the third Friday, or the Thursday before Good Friday -
    weekly_2025 = RM.listed_expirations(Date(2025, 1, 1), RM.trading_days(Date(2025, 1, 1), Date(2025, 12, 31)));
    monthly_2025 = RM.monthly_expirations(weekly_2025);
    @test monthly_2025 == [Date(2025, 1, 17), Date(2025, 2, 21), Date(2025, 3, 21), Date(2025, 4, 17),
        Date(2025, 5, 16), Date(2025, 6, 20), Date(2025, 7, 18), Date(2025, 8, 15), Date(2025, 9, 19),
        Date(2025, 10, 17), Date(2025, 11, 21), Date(2025, 12, 19)]

    # Juneteenth 2026 is the third Friday of June, so the June 2026 expiration is the Thursday before it -
    weekly_2026 = RM.listed_expirations(Date(2026, 6, 1), RM.trading_days(Date(2026, 6, 1), Date(2026, 6, 30)));
    @test RM.monthly_expirations(weekly_2026) == [Date(2026, 6, 18)]

    # The flags of data/universe.csv: APH, FTV, and CBRE list monthly options, and KMI, KO, and SPY weekly options. A
    # ticker the file does not list counts as a ticker with weekly options -
    @test !RM.has_weekly_options("APH") && !RM.has_weekly_options("FTV") && !RM.has_weekly_options("CBRE")
    @test RM.has_weekly_options("KMI") && RM.has_weekly_options("KO") && RM.has_weekly_options("SPY")
    @test RM.has_weekly_options("NOT_A_TICKER")

    # The expirations of each ticker in a view -
    v = release_view(["APH", "KO", "SPY"], [130.0, 60.0, 600.0]);
    @test RM.ticker_expirations(v, "KO") == v.expirations
    @test RM.ticker_expirations(v, "APH") == [Date(2026, 12, 18), Date(2027, 1, 15), Date(2027, 2, 19),
        Date(2027, 3, 19)]

    # Each ticker's expiration nearest to 30 days from December 1, 2026, which is December 31: that day for weekly
    # options (January 1 is a holiday), and December 18 for monthly options, 13 days before it -
    @test RM.option_expiration(v, "KO", 30) == Date(2026, 12, 31)
    @test RM.option_expiration(v, "SPY", 30) == Date(2026, 12, 31)
    @test RM.option_expiration(v, "APH", 30) == Date(2026, 12, 18)

    # A ticker with no expiration after today stops with a message that names it -
    late = RM.MarketView(Date(2027, 3, 22), v.tickers, v.close, v.history, v.sector, v.tbill, v.expirations, v.α, v.β,
        v.σ_ε, v.g̃_M, v.ξ);
    message = release_error_message(RM.option_expiration, late, "APH", 30);
    @test occursin("no expiration of APH options after today", message)
end

@testset "monthly expirations: a fund that mixes weekly and monthly tickers" begin
    v = release_view(["APH", "KO", "SPY", "SGOV"], [130.0, 60.0, 600.0, 100.0]);

    # Covered calls on a monthly ticker and on a weekly ticker. Each ticker gets its own expiration -
    fund = release_fund(options = "covered_calls", option_tickers = ["APH", "KO"]);
    plan = RM.new_book(10_000.0);
    plan.shares["APH"] = 200.0;
    plan.shares["KO"] = 200.0;
    orders = RM.covered_call_sleeve(fund, v, plan);
    @test length(orders) == 2
    @test orders[1].symbol == "APH" && orders[1].legs[1].expiration == Date(2026, 12, 18)
    @test orders[2].symbol == "KO" && orders[2].legs[1].expiration == Date(2026, 12, 31)

    # Cash-secured puts -
    fund = release_fund(options = "cash_secured_puts", option_tickers = ["APH", "KO"]);
    orders = RM.cash_secured_put_sleeve(fund, v, RM.new_book(100_000.0), fund.option_tickers, 100_000.0, "test");
    @test length(orders) == 2
    @test orders[1].legs[1].expiration == Date(2026, 12, 18) && orders[2].legs[1].expiration == Date(2026, 12, 31)

    # Vertical spreads: both legs on the ticker's expiration -
    fund = release_fund(options = "vertical_spreads", option_tickers = ["APH"], spread = "bull_put");
    orders = RM.vertical_spread_sleeve(fund, v, RM.new_book(100_000.0), 100_000.0, rs);
    @test length(orders) == 1
    @test orders[1].legs[1].expiration == Date(2026, 12, 18) && orders[1].legs[2].expiration == Date(2026, 12, 18)

    # Protective puts on each stock use the stock's expirations, and SPY puts use SPY's expirations -
    plan = RM.new_book(100_000.0);
    plan.shares["APH"] = 300.0;
    fund = release_fund(options = "protective_puts", put_kind = "each_stock", option_tickers = ["APH"]);
    orders = RM.protective_put_sleeve(fund, v, plan, 100_000.0, rs);
    @test length(orders) == 1 && orders[1].legs[1].expiration == Date(2026, 12, 18)
    fund = release_fund(options = "protective_puts", put_kind = "spy");
    orders = RM.protective_put_sleeve(fund, v, plan, 100_000.0, rs);
    @test length(orders) == 1 && orders[1].symbol == "SPY" && orders[1].legs[1].expiration == Date(2026, 12, 31)
end

@testset "monthly expirations: the example funds in the first quarter of 2025" begin
    funds = RM.load_funds(joinpath(_ROOT, "config", "funds.toml"), "standard").funds;
    monthly = RM.monthly_expirations(release_quarter[1].expirations);

    # Fund A writes calls on APH and FTV, which list only monthly options -
    run_a = RM.run_fund(funds[1], release_quarter, rs);
    for ticker ∈ ("APH", "FTV")
        expirations = release_trade_expirations(run_a.trades, ticker);
        @test !isempty(expirations)
        for k ∈ 1:length(expirations)
            @test expirations[k] in monthly
        end
    end

    # Fund B sells puts on KMI, which lists weekly options, and on CBRE, which lists only monthly options -
    run_b = RM.run_fund(funds[2], release_quarter, rs);
    cbre = release_trade_expirations(run_b.trades, "CBRE");
    @test !isempty(cbre)
    for k ∈ 1:length(cbre)
        @test cbre[k] in monthly
    end
    kmi = release_trade_expirations(run_b.trades, "KMI");
    weekly_only = 0;
    for k ∈ 1:length(kmi)
        if !(kmi[k] in monthly)
            weekly_only = weekly_only + 1;
        end
    end
    @test weekly_only > 0

    # No order was dropped and no day stopped -
    for result ∈ (run_a, run_b)
        for note ∈ result.notes
            @test !occursin("dropped", note) && !startswith(note, "error")
        end
    end
end

# ---------------------------------------------------------------------------------------------------------
# Item 13: the wheel after a put assigned the day after its sale.
# ---------------------------------------------------------------------------------------------------------

@testset "the wheel sells calls after a put assigned before the stage was hold put" begin
    v = release_view(["KO", "SGOV"], [60.0, 100.0]);
    fund = release_fund(options = "wheel", option_tickers = ["KO"], days_to_expiration = 1);

    # The put sold yesterday was assigned today: the stage is still "sell put", no option is open, and the books hold
    # the 100 shares -
    plan = RM.new_book(50_000.0);
    plan.shares["KO"] = 100.0;
    state = Dict{String,Any}("wheel_stage" => Dict{String,String}("KO" => "sell put"));
    notes = String[];
    orders = RM.wheel_sleeve(fund, v, plan, 50_000.0, state, notes);
    @test state["wheel_stage"]["KO"] == "sell call"
    @test length(orders) == 1 && orders[1].reason == "wheel: covered call" && orders[1].legs[1].kind == :call

    # A ticker in "sell put" without shares still sells a put -
    plan = RM.new_book(50_000.0);
    state = Dict{String,Any}("wheel_stage" => Dict{String,String}("KO" => "sell put"));
    orders = RM.wheel_sleeve(fund, v, plan, 50_000.0, state, notes);
    @test state["wheel_stage"]["KO"] == "sell put"
    @test length(orders) == 1 && orders[1].reason == "wheel: cash-secured put"
end

# ---------------------------------------------------------------------------------------------------------
# Item 19: the legs of an option order.
# ---------------------------------------------------------------------------------------------------------

@testset "check_orders drops an option order whose legs break the listed options" begin
    v = release_view(["KO", "PEP", "APH", "SGOV"], [60.0, 150.0, 130.0, 100.0]);
    fund = release_fund();
    book = RM.new_book(100_000.0);
    listed = Date(2026, 12, 31);
    start = "2026-12-01: dropped the order to ";

    # Legs on two tickers -
    two = RM.Order(:option, "KO", :buy, 1.0, [RM.Leg("KO", :call, 60.0, listed, :buy, 1),
        RM.Leg("PEP", :call, 150.0, listed, :sell, 1)], "", "test");
    notes = String[];
    @test isempty(RM.check_orders([two], v, book, fund, rs; notes = notes))
    @test notes == [start * RM.order_label(two) * ", because the order has legs on KO and PEP, and all the legs of an option order must be on one ticker."]

    # A leg that expires on a day the view does not list, a Saturday -
    unlisted = RM.Order(:option, "KO", :buy, 1.0, [RM.Leg("KO", :call, 60.0, Date(2027, 1, 2), :buy, 1)], "", "test");
    notes = String[];
    @test isempty(RM.check_orders([unlisted], v, book, fund, rs; notes = notes))
    @test notes == [start * RM.order_label(unlisted) * ", because a leg expires on 2027-01-02, and every leg must expire on one of the listed expirations in view.expirations."]

    # A leg that expired last week -
    expired = RM.Order(:option, "KO", :buy, 1.0, [RM.Leg("KO", :call, 60.0, Date(2026, 11, 27), :buy, 1)], "", "test");
    notes = String[];
    @test isempty(RM.check_orders([expired], v, book, fund, rs; notes = notes))
    @test notes == [start * RM.order_label(expired) * ", because a leg expires on 2026-11-27, and every leg must expire after today."]

    # A long call on a listed expiration passes. The check reads view.expirations, so a weekly expiration of APH, a
    # ticker with monthly options, also passes: an Expert decide that uses view.expirations keeps its orders -
    good = RM.Order(:option, "KO", :buy, 1.0, [RM.Leg("KO", :call, 60.0, listed, :buy, 1)], "", "test");
    weekly_aph = RM.Order(:option, "APH", :buy, 1.0, [RM.Leg("APH", :call, 130.0, listed, :buy, 1)], "", "test");
    notes = String[];
    @test length(RM.check_orders([good, weekly_aph], v, book, fund, rs; notes = notes)) == 2
    @test isempty(notes)
end

# ---------------------------------------------------------------------------------------------------------
# Item 21: debit spreads sized at the prices of the fill.
# ---------------------------------------------------------------------------------------------------------

@testset "option fill prices, and debit spreads sized at them" begin
    # The fill price adds the half-spread, 3% of the value with a floor of USD 0.01, and a sale never fills below 0 -
    @test RM.option_fill_price(2.0, :buy, rs) ≈ 2.06
    @test RM.option_fill_price(2.0, :sell, rs) ≈ 1.94
    @test RM.option_fill_price(0.2, :buy, rs) ≈ 0.21
    @test RM.option_fill_price(0.005, :sell, rs) == 0.0
    @test occursin(":buy or :sell", release_error_message(RM.option_fill_price, 1.0, :hold, rs))

    # A filled leg costs 100 times the fill price per contract -
    v = release_view(["KO", "SGOV"], [60.0, 100.0]);
    expiration = RM.option_expiration(v, "KO", 30);
    value = RM.view_option_value("KO", :call, 60.0, expiration, v, rs);
    book = RM.new_book(10_000.0);
    RM.fill_order!(book, RM.Order(:option, "KO", :buy, 2.0, [RM.Leg("KO", :call, 60.0, expiration, :buy, 1)], "", "test"), v, rs);
    @test book.cash ≈ 10_000.0 - 2.0 * 100.0 * RM.option_fill_price(value, :buy, rs)

    # A bull call spread is a debit spread. A budget of 10 debits at the model values pays for fewer spreads at the
    # prices of the fill, which add the half-spreads of both legs -
    fund = release_fund(options = "vertical_spreads", option_tickers = ["KO"], spread = "bull_call");
    result = RM.vertical_spread_order(60.0, fund.width, fund.spread, RM.strike_step(60.0));
    buy_value = RM.view_option_value("KO", :call, result.buy_strike, expiration, v, rs);
    sell_value = RM.view_option_value("KO", :call, result.sell_strike, expiration, v, rs);
    model_debit = 100.0 * (buy_value - sell_value);
    fill_debit = 100.0 * (RM.option_fill_price(buy_value, :buy, rs) - RM.option_fill_price(sell_value, :sell, rs));
    @test model_debit > 0.0 && fill_debit > model_debit
    budget = 10.0 * model_debit + 0.01;
    plan = RM.new_book(budget);
    orders = RM.vertical_spread_sleeve(fund, v, plan, budget, rs);
    @test length(orders) == 1 && orders[1].side == :buy
    @test orders[1].quantity == floor(budget / fill_debit) && orders[1].quantity < 10.0

    # The fill of the spreads leaves cash, so the sleeve does not borrow -
    RM.fill_order!(plan, orders[1], v, rs);
    @test plan.cash >= 0.0
end

# ---------------------------------------------------------------------------------------------------------
# Item 22: a leverage-1.0 fund buys only what its cash pays for.
# ---------------------------------------------------------------------------------------------------------

@testset "cash_capped_purchase cuts a purchase to the cash" begin
    v = release_view(["KO", "USDG", "SGOV"], [50.0, 1.0, 100.0]);
    plan = RM.new_book(10_000.0);

    # A purchase the cash pays for stays as it is -
    small = RM.Order(:stock, "KO", :buy, 100.0, RM.Leg[], "", "test");
    @test RM.cash_capped_purchase(small, v, plan, rs).quantity == 100.0

    # A larger purchase buys the shares the cash pays for at the close plus the half-spread -
    large = RM.Order(:stock, "KO", :buy, 300.0, RM.Leg[], "", "test");
    capped = RM.cash_capped_purchase(large, v, plan, rs);
    @test capped.quantity ≈ 10_000.0 / (50.0 * (1.0 + rs.stock_half_spread))
    @test capped.symbol == "KO" && capped.side == :buy && capped.reason == "test"
    RM.fill_order!(plan, capped, v, rs);
    @test abs(plan.cash) < 1e-6

    # USDG fills at its own half-spread -
    plan = RM.new_book(10_000.0);
    usdg = RM.Order(:crypto, "USDG/USD", :buy, 20_000.0, RM.Leg[], "", "test");
    @test RM.cash_capped_purchase(usdg, v, plan, rs).quantity ≈ 10_000.0 / (1.0 + rs.usdg_half_spread)

    # Cash below the smallest trade buys nothing -
    plan = RM.new_book(0.5);
    @test RM.cash_capped_purchase(large, v, plan, rs).quantity == 0.0
end

@testset "a leverage-1.0 menu fund never borrows to buy, and a leveraged fund still borrows" begin
    v = release_view(["SPY", "SGOV"], [600.0, 100.0]);

    # A fund fully invested in SPY and SGOV: the half-spreads would take the cash below zero -
    fund = release_fund(equity = "minimum_variance", equity_weight = 0.5, tickers = ["SPY"], fixed_income = "SGOV",
        fixed_income_weight = 0.5);
    book = RM.new_book(100_000.0);
    orders = RM.menu_orders(fund, v, book, Dict{String,Any}(), rs);
    @test length(orders) == 2
    for k ∈ 1:length(orders)
        RM.fill_order!(book, orders[k], v, rs);
    end
    @test book.cash >= -1e-6 && book.cash < 1.0
    @test book.shares["SPY"] ≈ 50_000.0 / 600.0

    # A fund with a leverage of 1.5 borrows for its purchases -
    fund = merge(fund, (leverage = 1.5,));
    book = RM.new_book(100_000.0);
    orders = RM.menu_orders(fund, v, book, Dict{String,Any}(), rs);
    for k ∈ 1:length(orders)
        RM.fill_order!(book, orders[k], v, rs);
    end
    @test book.cash < -25_000.0

    # Through a quarter of real prices, the leverage-1.0 fund holds no loan at any close -
    fund = release_fund(equity = "minimum_variance", equity_weight = 0.5, tickers = ["SPY"], fixed_income = "SGOV",
        fixed_income_weight = 0.5);
    result = RM.run_fund(fund, release_quarter, rs);
    largest = 0.0;
    for t ∈ 1:length(result.records)
        largest = max(largest, result.records[t].loan);
    end
    @test largest < 1e-6
end

# ---------------------------------------------------------------------------------------------------------
# Items 11 and 20: the Expert settings and the Expert state.
# ---------------------------------------------------------------------------------------------------------

# A test decide. It records the SPY weight it sees and then writes into its settings. With keep_a_set = true in its
# settings, it keeps a Set in its state, which the paper test cannot save -
release_decide_path = joinpath(mktempdir(), "Expert.jl");
write(release_decide_path, """
function decide(view::MarketView, book::Book, settings::Dict, state::Dict{String,Any})::Vector{Order}
    state["spy_weight_seen"] = settings["spy_weight"];
    state["last_date"] = view.date;
    state["weights"] = Dict{String,Float64}("SPY" => settings["spy_weight"]);
    if get(settings, "keep_a_set", false) == true
        state["tickers"] = Set(view.tickers);
    end
    settings["spy_weight"] = 0.0;
    settings["added"] = 1;
    return Order[];
end
""");
RX = release_sandbox(:ReleaseExpert, release_decide_path);

# The first of two Expert funds, from the text of its expert_settings table -
function release_expert_fund(settings_text::String)::NamedTuple
    path = joinpath(mktempdir(), "funds.toml");
    text = "deploy = \"fund_a\"\n\n[fund_a]\ndesign = \"expert\"\n\n[fund_a.expert_settings]\n" * settings_text *
        "\n[fund_b]\ndesign = \"expert\"\n\n[fund_b.expert_settings]\nspy_weight = 0.8\n";
    write(path, text);
    return RX.load_funds(path, "expert").funds[1];
end

@testset "decide gets a copy of the Expert settings" begin
    fund = release_expert_fund("spy_weight = 0.6\n");
    view = RX.test_view(["SPY", "TLT", "SGOV"], [600.0, 90.0, 100.0]);
    state = Dict{String,Any}();

    # Each call sees the settings of the fund, though the call before wrote into its copy -
    for day ∈ 1:2
        @test isempty(RX.fund_orders(fund, view, RX.new_book(100_000.0), state, rs))
        @test state["spy_weight_seen"] == 0.6
    end
    @test fund.expert_settings == Dict{String,Any}("spy_weight" => 0.6)
end

@testset "an Expert state that the paper test cannot save stops the backtest and the stress test" begin
    # A state of a date, a number, and a table of numbers fits the state file, so the run goes on -
    fund = release_expert_fund("spy_weight = 0.6\n");
    views = RX.real_views(release_data.prices, release_data.universe, release_data.estimates, release_data.tbill, rs;
        start = Date(2025, 1, 2), stop = Date(2025, 1, 31), estimates_mode = "fixed");
    result = RX.run_fund(fund, views, rs);
    @test length(result.records) == length(views)

    # A Set does not fit, so the backtest stops on its first day with a message that names the entry and the file -
    fund = release_expert_fund("spy_weight = 0.6\nkeep_a_set = true\n");
    message = release_error_message(RX.backtest, fund, rs);
    @test startswith(message, "ArgumentError: On 2025-01-02, the decide(...) function of the fund fund_a left the entry \"tickers\", a Set{String}, in its state.")
    @test occursin("logs/paper/state.toml", message)
    @test occursin("src/Expert.jl", message)
    @test occursin("julia --project=. --startup-file=no run.jl backtest", message)

    # The stress test stops the same way -
    message = release_error_message(RX.stress, fund, rs; paths = 1);
    @test occursin("left the entry \"tickers\", a Set{String}, in its state", message)
end

@testset "Main keeps its track file" begin
    @test parentmodule(RM.wheel_next) === RM
    @test parentmodule(RX.decide) === RX
    @test isdefined(Main, :wheel_next) == (_TRACK == "advanced")
end
