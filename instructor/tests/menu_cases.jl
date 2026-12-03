# The cases of test_menu.jl: the fund settings (load_funds and fund_settings in src/Config.jl) and the menu composer
# (src/Menu.jl). test_menu.jl runs this file inside a sandbox module that holds the supplied code and the Advanced
# references, so every name here is a name of the sandbox, and Main keeps its track file. The file name
# does not start with test_, so runtests.jl does not run it on its own.

s = load_config(joinpath(_ROOT, "config", "defaults.toml"));
s0 = merge(s, (stock_half_spread = 0.0, option_half_spread = 0.0, option_min_half_spread = 0.0, usdg_half_spread = 0.0));
universe = load_universe(joinpath(_ROOT, "data", "universe.csv"));

# ---------------------------------------------------------------------------------------------------------
# Helpers of this file.
# ---------------------------------------------------------------------------------------------------------

# Two valid Standard funds. The rejection tests change one line of this text -
menu_funds_text = """
deploy = "fund_a"

[fund_a]
design = "menu"
equity = "utility_basket"
equity_weight = 0.4
tickers = []
basket_per_sector = 3
estimates = "fixed"
options = "covered_calls"
option_tickers = ["KO"]
fixed_income = "SGOV"
fixed_income_weight = 0.4

[fund_b]
equity = "minimum_variance"
equity_weight = 0.4
tickers = ["MSFT", "JPM"]
options = "cash_secured_puts"
option_tickers = ["KMI"]
fixed_income = "TLT"
fixed_income_weight = 0.4
""";

# Write a funds file to a new folder and load it -
function menu_load(text::String, track::String)::NamedTuple
    path = joinpath(mktempdir(), "funds.toml");
    write(path, text);
    return load_funds(path, track);
end

# The message of the ArgumentError that load_funds throws, or "" when the file loads -
function menu_load_error(text::String, track::String)::String
    try
        menu_load(text, track);
    catch err
        if err isa ArgumentError
            return err.msg;
        end
        rethrow();
    end
    return "";
end

# One fund from a table of settings. The table starts with the required settings of a fund that holds only cash -
function menu_fund(track::String; settings...)::NamedTuple
    table = Dict{String,Any}("equity" => "none", "equity_weight" => 0.0, "options" => "none",
        "fixed_income" => "SGOV", "fixed_income_weight" => 0.0);
    for (key, value) ∈ settings
        table[String(key)] = value;
    end
    return fund_settings("test_fund", table, track, universe);
end

# A market view with chosen estimates and the listed expirations of the next 120 days -
function menu_view(tickers::Vector{String}, closes::Vector{Float64}; date::Date = Date(2026, 12, 1),
    α::Vector{Float64} = zeros(length(tickers)), β::Vector{Float64} = ones(length(tickers)),
    σ_ε::Vector{Float64} = fill(0.2, length(tickers)), sector::Vector{String} = fill("Test", length(tickers)),
    g̃_M::Float64 = 0.0, ξ::Float64 = 0.0)::MarketView
    base = test_view(tickers, closes; date = date);
    expirations = listed_expirations(date, trading_days(date, date + Day(120)));
    return MarketView(date, base.tickers, base.close, base.history, sector, base.tbill, expirations, α, β, σ_ε, g̃_M, ξ);
end

# The orders of one asset kind -
function orders_of(orders::Vector{Order}, asset::Symbol)::Vector{Order}
    result = Order[];
    for k ∈ 1:length(orders)
        if orders[k].asset == asset
            push!(result, orders[k]);
        end
    end
    return result;
end

# The order on one symbol, or nothing -
function order_on(orders::Vector{Order}, symbol::String, asset::Symbol)
    for k ∈ 1:length(orders)
        if orders[k].symbol == symbol && orders[k].asset == asset
            return orders[k];
        end
    end
    return nothing;
end

# Fill every order on the books -
function fill_all!(book::Book, orders::Vector{Order}, view::MarketView, settings::NamedTuple)::Nothing
    for k ∈ 1:length(orders)
        fill_order!(book, orders[k], view, settings);
    end
    return nothing;
end

stocks4 = ["AAPL", "MSFT", "SGOV", "SPY"];
closes4 = [100.0, 100.0, 100.0, 600.0];
β4 = [1.0, 1.0, 0.0, 1.0];
σ4 = [0.2, 0.2, 0.01, 0.01];

# ---------------------------------------------------------------------------------------------------------
# The main menu tests.
# ---------------------------------------------------------------------------------------------------------

@testset "wheel on the Standard track is rejected" begin
    text = replace(menu_funds_text, "options = \"cash_secured_puts\"" => "options = \"wheel\"");
    message = menu_load_error(text, "standard");
    @test occursin("Advanced track", message)
    @test occursin("wheel", message)
    @test menu_load_error(text, "advanced") == ""
end

@testset "minimum variance needs two tickers" begin
    text = replace(menu_funds_text, "tickers = [\"MSFT\", \"JPM\"]" => "tickers = []");
    @test occursin("list at least two tickers", menu_load_error(text, "standard"))
    text = replace(menu_funds_text, "tickers = [\"MSFT\", \"JPM\"]" => "tickers = [\"MSFT\"]");
    @test occursin("list at least two tickers", menu_load_error(text, "standard"))
end

@testset "utility sleeve with every γ ≤ 0 holds cash" begin
    fund = menu_fund("standard"; equity = "utility_basket", equity_weight = 0.6, fixed_income_weight = 0.4);
    # α = β = 0 gives γ = tanh(0) = 0 for every stock -
    v = menu_view(["AAPL", "MSFT", "JPM", "SGOV", "SPY"], [100.0, 100.0, 100.0, 100.0, 600.0];
        α = zeros(5), β = zeros(5));
    notes = String[];
    orders = menu_orders(fund, v, new_book(100_000.0), Dict{String,Any}(), s; notes = notes);
    @test length(orders) == 1
    @test orders[1].symbol == "SGOV" && orders[1].side == :buy
    @test orders[1].quantity ≈ 0.4 * 100_000.0 / 100.0
    @test length(notes) == 1 && occursin("holds cash", notes[1])

    # A later pick day with every γ ≤ 0 sells the stocks the sleeve holds -
    v1 = menu_view(["AAPL", "MSFT", "JPM", "SGOV", "SPY"], [100.0, 100.0, 100.0, 100.0, 600.0]; α = fill(0.2, 5));
    book = new_book(100_000.0);
    state = Dict{String,Any}();
    fill_all!(book, check_orders(menu_orders(fund, v1, book, state, s0), v1, book, fund, s0), v1, s0);
    @test haskey(book.shares, "AAPL") && haskey(book.shares, "JPM")
    # ξ > 0 on day 2 is a market turn, and α = -0.5 gives every stock a negative γ -
    v2 = menu_view(["AAPL", "MSFT", "JPM", "SGOV", "SPY"], [100.0, 100.0, 100.0, 100.0, 600.0];
        date = Date(2026, 12, 2), α = fill(-0.5, 5), ξ = 0.5);
    orders = menu_orders(fund, v2, book, state, s0);
    for k ∈ 1:length(orders)
        @test orders[k].side == :sell || orders[k].symbol == "SGOV"
    end
    fill_all!(book, check_orders(orders, v2, book, fund, s0), v2, s0);
    @test !haskey(book.shares, "AAPL") && !haskey(book.shares, "MSFT") && !haskey(book.shares, "JPM")
end

@testset "minimum variance with an empty ticker list holds cash" begin
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.6, tickers = ["AAPL", "MSFT"],
        fixed_income_weight = 0.4);
    empty_fund = merge(fund, (tickers = String[],));
    v = menu_view(stocks4, closes4; β = β4, σ_ε = σ4);
    notes = String[];
    orders = menu_orders(empty_fund, v, new_book(100_000.0), Dict{String,Any}(), s; notes = notes);
    @test length(orders) == 1 && orders[1].symbol == "SGOV"
    @test length(notes) == 1 && occursin("holds cash", notes[1])
end

@testset "covered calls on 250 shares" begin
    # The two sleeves use the whole equity, so the option sleeve buys no lots, and the calls go on the 250 shares of
    # the equity sleeve -
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.5, tickers = ["AAPL", "MSFT"],
        options = "covered_calls", option_tickers = ["AAPL"], fixed_income_weight = 0.5);
    v1 = menu_view(stocks4, closes4; β = β4, σ_ε = σ4);
    book = new_book(100_000.0);
    state = Dict{String,Any}();
    orders = check_orders(menu_orders(fund, v1, book, state, s0), v1, book, fund, s0);

    # Equal β and σ_ε give equal weights: 0.5 × 100,000 / 2 / 100 = 250 shares of each stock -
    @test order_on(orders, "AAPL", :stock).quantity ≈ 250.0
    @test order_on(orders, "MSFT", :stock).quantity ≈ 250.0
    @test order_on(orders, "SGOV", :stock).quantity ≈ 500.0
    calls = orders_of(orders, :option);
    @test length(calls) == 1
    @test calls[1].quantity == 2.0 && calls[1].symbol == "AAPL"
    @test calls[1].legs[1].kind == :call && calls[1].legs[1].side == :sell && calls[1].legs[1].strike == 105.0
    @test calls[1].legs[1].expiration == nearest_expiration(v1.expirations, v1.date, 30)
    fill_all!(book, orders, v1, s0);

    # The next day is not a pick day, and the calls are open, so the fund opens nothing -
    v2 = menu_view(stocks4, closes4; date = Date(2026, 12, 2), β = β4, σ_ε = σ4);
    @test isempty(menu_orders(fund, v2, book, state, s0))

    # A book that holds 250 shares on a day that is not a pick day sells 2 calls. The equity sleeve's target of the
    # last pick day is 250 shares, so the fund trades no shares -
    held = new_book(25_000.0);
    held.shares["AAPL"] = 250.0;
    held.shares["MSFT"] = 250.0;
    held.shares["SGOV"] = 500.0;
    state_held = Dict{String,Any}("ξ_history" => [0.0], "equity_targets" => Dict("AAPL" => 250.0, "MSFT" => 250.0));
    orders = menu_orders(fund, v2, held, state_held, s0);
    @test length(orders) == 1 && orders[1].asset == :option && orders[1].quantity == 2.0
end

@testset "check_orders drops a third short call on 250 shares" begin
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.5, tickers = ["AAPL", "MSFT"],
        options = "covered_calls", option_tickers = ["AAPL"]);
    v = menu_view(stocks4, closes4; β = β4, σ_ε = σ4);
    expiration = nearest_expiration(v.expirations, v.date, 30);
    book = new_book(10_000.0);
    book.shares["AAPL"] = 250.0;
    push!(book.options, OptionPosition("AAPL", :call, 105.0, expiration, -2));
    third = Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :call, 110.0, expiration, :sell, 1)], "", "covered call");
    notes = String[];
    @test isempty(check_orders([third], v, book, fund, s; notes = notes))
    @test length(notes) == 1 && occursin("net short calls", notes[1]) && occursin("300 shares", notes[1]) && occursin("250", notes[1])

    # Two calls on 250 shares pass -
    fresh = new_book(10_000.0);
    fresh.shares["AAPL"] = 250.0;
    two = Order(:option, "AAPL", :sell, 2.0, [Leg("AAPL", :call, 105.0, expiration, :sell, 1)], "", "covered call");
    @test length(check_orders([two], v, fresh, fund, s)) == 1
    three = Order(:option, "AAPL", :sell, 3.0, [Leg("AAPL", :call, 105.0, expiration, :sell, 1)], "", "covered call");
    @test isempty(check_orders([three], v, fresh, fund, s))
end

# ---------------------------------------------------------------------------------------------------------
# The sizing rules.
# ---------------------------------------------------------------------------------------------------------

@testset "equity and fixed income targets" begin
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.6, tickers = ["AAPL", "MSFT"],
        leverage = 1.5, fixed_income = "TLT", fixed_income_weight = 0.3);
    v = menu_view(["AAPL", "MSFT", "TLT", "SPY"], [100.0, 100.0, 90.0, 600.0]; β = β4, σ_ε = σ4);
    orders = menu_orders(fund, v, new_book(100_000.0), Dict{String,Any}(), s0);
    # equity_weight × leverage × equity, split equally, and fixed_income_weight × equity -
    @test order_on(orders, "AAPL", :stock).quantity ≈ 0.5 * 0.6 * 1.5 * 100_000.0 / 100.0
    @test order_on(orders, "MSFT", :stock).quantity ≈ 0.5 * 0.6 * 1.5 * 100_000.0 / 100.0
    @test order_on(orders, "TLT", :stock).quantity ≈ 0.3 * 100_000.0 / 90.0
    @test length(orders) == 3

    # The option sleeve budget, 1 - 0.5 - 0.3 of the equity, stays in cash -
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.5, tickers = ["AAPL", "MSFT"],
        fixed_income = "TLT", fixed_income_weight = 0.3);
    book = new_book(100_000.0);
    fill_all!(book, menu_orders(fund, v, book, Dict{String,Any}(), s0), v, s0);
    @test book.cash ≈ 0.2 * 100_000.0

    # USDG is bought as crypto, in tokens -
    fund = menu_fund("standard"; fixed_income = "USDG", fixed_income_weight = 0.5);
    vu = menu_view(["USDG", "SPY"], [1.0, 600.0]);
    orders = menu_orders(fund, vu, new_book(100_000.0), Dict{String,Any}(), s0);
    @test length(orders) == 1 && orders[1].asset == :crypto && orders[1].symbol == "USDG/USD"
    @test orders[1].quantity ≈ 50_000.0

    # A pick day 21 trading days later trades back to the targets -
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.5, tickers = ["AAPL", "MSFT"],
        fixed_income = "TLT", fixed_income_weight = 0.3);
    book = new_book(100_000.0);
    state = Dict{String,Any}();
    fill_all!(book, menu_orders(fund, v, book, state, s0), v, s0);
    for day ∈ 2:21
        @test isempty(menu_orders(fund, v, book, state, s0))
    end
    up = menu_view(["AAPL", "MSFT", "TLT", "SPY"], [120.0, 100.0, 90.0, 600.0]; β = β4, σ_ε = σ4);
    orders = menu_orders(fund, up, book, state, s0);
    equity = book_equity(book, up, s0);
    @test order_on(orders, "AAPL", :stock).side == :sell
    @test book.shares["AAPL"] - order_on(orders, "AAPL", :stock).quantity ≈ 0.25 * equity / 120.0
    @test orders[1].side == :sell
end

@testset "cash-secured put collateral" begin
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.4, tickers = ["AAPL", "MSFT"],
        options = "cash_secured_puts", option_tickers = ["KMI", "F"], fixed_income_weight = 0.4);
    tickers = ["AAPL", "MSFT", "SGOV", "SPY", "KMI", "F"];
    closes = [100.0, 100.0, 100.0, 600.0, 20.0, 10.0];
    v1 = menu_view(tickers, closes; β = [1.0, 1.0, 0.0, 1.0, 1.0, 1.0], σ_ε = [0.2, 0.2, 0.01, 0.01, 0.2, 0.2]);
    book = new_book(100_000.0);
    state = Dict{String,Any}();
    orders = check_orders(menu_orders(fund, v1, book, state, s0), v1, book, fund, s0);
    # The collateral: 20,000 of option sleeve cash plus 40,000 of SGOV, split between KMI and F -
    kmi = order_on(orders, "KMI", :option);
    f = order_on(orders, "F", :option);
    @test kmi.legs[1].kind == :put && kmi.legs[1].side == :sell && kmi.legs[1].strike == 19.0
    @test kmi.quantity == floor(30_000.0 / 1_900.0)
    @test f.legs[1].strike == 9.5 && f.quantity == floor(30_000.0 / 950.0)
    fill_all!(book, orders, v1, s0);

    # The next day, F's put has expired worthless and KMI's is open: only F opens a put, sized on the collateral
    # that KMI's put does not secure -
    filter!(p -> p.underlying != "F", book.options);
    v2 = menu_view(tickers, closes; date = Date(2026, 12, 2), β = [1.0, 1.0, 0.0, 1.0, 1.0, 1.0],
        σ_ε = [0.2, 0.2, 0.01, 0.01, 0.2, 0.2]);
    orders = menu_orders(fund, v2, book, state, s0);
    @test length(orders) == 1 && orders[1].symbol == "F"
    equity = book_equity(book, v2, s0);
    sleeve_cash = min(book.cash, 0.2 * equity);
    free = sleeve_cash + 400.0 * 100.0 - 100.0 * 19.0 * kmi.quantity;
    @test orders[1].quantity == floor(free / 950.0)
end

@testset "protective puts" begin
    tickers = ["AAPL", "MSFT", "SGOV", "SPY"];
    v = menu_view(tickers, [100.0, 100.0, 100.0, 600.0]; β = [1.2, 1.2, 0.0, 1.0], σ_ε = σ4);

    # One put on each stock, sized on its shares: 300 shares need 3 contracts -
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.6, tickers = ["AAPL", "MSFT"],
        options = "protective_puts", put_kind = "each_stock", fixed_income_weight = 0.2);
    orders = check_orders(menu_orders(fund, v, new_book(100_000.0), Dict{String,Any}(), s0), v,
        new_book(100_000.0), fund, s0);
    puts = orders_of(orders, :option);
    @test length(puts) == 2
    for k ∈ 1:2
        @test puts[k].quantity == 3.0 && puts[k].legs[1].kind == :put && puts[k].legs[1].side == :buy
        @test puts[k].legs[1].strike == 95.0
    end

    # SPY puts sized by the basket β on the equity sleeve: round(1.2 × 60,000 / (100 × 600)) = 1 contract -
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.6, tickers = ["AAPL", "MSFT"],
        options = "protective_puts", put_kind = "spy", fixed_income_weight = 0.2);
    puts = orders_of(menu_orders(fund, v, new_book(100_000.0), Dict{String,Any}(), s0), :option);
    @test length(puts) == 1 && puts[1].symbol == "SPY" && puts[1].quantity == 1.0
    @test puts[1].legs[1].strike == 570.0

    # The premium comes from the option sleeve cash: with no budget, the fund buys no puts -
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.6, tickers = ["AAPL", "MSFT"],
        options = "protective_puts", fixed_income_weight = 0.4);
    @test isempty(orders_of(menu_orders(fund, v, new_book(100_000.0), Dict{String,Any}(), s0), :option))
end

@testset "vertical spreads" begin
    v = menu_view(["KO", "PEP", "SGOV", "SPY"], [50.0, 50.0, 100.0, 600.0]);
    expiration = nearest_expiration(v.expirations, v.date, 30);
    for spread ∈ ("bull_call", "bear_put", "bull_put", "bear_call")
        fund = menu_fund("standard"; options = "vertical_spreads", option_tickers = ["KO", "PEP"], spread = spread);
        orders = check_orders(menu_orders(fund, v, new_book(100_000.0), Dict{String,Any}(), s0), v,
            new_book(100_000.0), fund, s0);
        @test length(orders) == 2
        part = vertical_spread_order(50.0, 0.05, spread, 1.0);
        buy_value = view_option_value("KO", part.kind, part.buy_strike, expiration, v, s0);
        sell_value = view_option_value("KO", part.kind, part.sell_strike, expiration, v, s0);
        credit = 100.0 * (sell_value - buy_value);
        # A credit spread ties up its collateral, the gap between the strikes; a debit spread ties up its debit -
        tied_up = -credit;
        if credit > 0.0
            tied_up = 100.0 * abs(part.sell_strike - part.buy_strike);
        end
        # The budget is the whole equity, split between the two option tickers -
        @test orders[1].quantity == floor(100_000.0 / (2 * tied_up))
        @test length(orders[1].legs) == 2
        @test (spread == "bull_put" || spread == "bear_call") == (credit > 0.0)
    end

    # Open a new spread only on a ticker with none open -
    fund = menu_fund("standard"; options = "vertical_spreads", option_tickers = ["KO", "PEP"]);
    book = new_book(100_000.0);
    state = Dict{String,Any}();
    fill_all!(book, check_orders(menu_orders(fund, v, book, state, s0), v, book, fund, s0), v, s0);
    @test isempty(menu_orders(fund, v, book, state, s0))
end

@testset "the wheel" begin
    fund = menu_fund("advanced"; options = "wheel", option_tickers = ["KO"], days_to_expiration = 7);
    tickers = ["KO", "SGOV", "SPY"];
    book = new_book(100_000.0);
    state = Dict{String,Any}();

    # Day 1: sell a cash-secured put on all the cash -
    v = menu_view(tickers, [50.0, 100.0, 600.0]);
    orders = check_orders(menu_orders(fund, v, book, state, s0), v, book, fund, s0);
    @test length(orders) == 1 && orders[1].legs[1].kind == :put && orders[1].legs[1].strike == 47.0
    @test orders[1].quantity == floor(100_000.0 / 4_700.0)
    put_expiration = orders[1].legs[1].expiration;
    fill_all!(book, orders, v, s0);
    @test state["wheel_stage"]["KO"] == "sell put"

    # Day 2: the put is open -
    v = menu_view(tickers, [50.0, 100.0, 600.0]; date = Date(2026, 12, 2));
    @test isempty(menu_orders(fund, v, book, state, s0))
    @test state["wheel_stage"]["KO"] == "hold put"

    # The expiration day: KO closes at 40, the put is assigned, and the wheel sells a covered call on the shares -
    v = menu_view(tickers, [40.0, 100.0, 600.0]; date = put_expiration);
    settle_expirations!(book, v);
    contracts = Int(floor(100_000.0 / 4_700.0));
    @test book.shares["KO"] == 100.0 * contracts
    orders = check_orders(menu_orders(fund, v, book, state, s0), v, book, fund, s0);
    @test state["wheel_stage"]["KO"] == "sell call"
    @test length(orders) == 1 && orders[1].legs[1].kind == :call && orders[1].quantity == contracts
    @test orders[1].legs[1].strike == 42.0
    call_expiration = orders[1].legs[1].expiration;
    fill_all!(book, orders, v, s0);

    # The next trading day: the call is open -
    v = menu_view(tickers, [40.0, 100.0, 600.0]; date = put_expiration + Day(3));
    @test isempty(menu_orders(fund, v, book, state, s0))
    @test state["wheel_stage"]["KO"] == "hold call"

    # The call expiration: KO closes at 50, the shares are called away, and the wheel sells a put again -
    v = menu_view(tickers, [50.0, 100.0, 600.0]; date = call_expiration);
    settle_expirations!(book, v);
    @test !haskey(book.shares, "KO")
    notes = String[];
    orders = menu_orders(fund, v, book, state, s0; notes = notes);
    @test state["wheel_stage"]["KO"] == "sell put"
    @test length(orders) == 1 && orders[1].legs[1].kind == :put
    @test isempty(notes)
end

@testset "betting against beta" begin
    tickers = ["KO", "NVDA", "PEP", "AMD", "SPY"];
    fund = menu_fund("advanced"; equity = "betting_against_beta", equity_weight = 1.0,
        tickers = ["KO", "NVDA", "PEP", "AMD"]);
    v = menu_view(tickers, [100.0, 100.0, 100.0, 100.0, 600.0]; β = [0.6, 1.4, 0.9, 1.1, 1.0]);
    book = new_book(100_000.0);
    orders = check_orders(menu_orders(fund, v, book, Dict{String,Any}(), s0), v, book, fund, s0);
    @test length(orders) == 4
    fill_all!(book, orders, v, s0);
    # The long and the short sides add up to the sleeve, and their market sensitivities cancel -
    gross = 0.0;
    dollar_β = 0.0;
    for k ∈ 1:4
        value = book.shares[tickers[k]] * 100.0;
        gross = gross + abs(value);
        dollar_β = dollar_β + value * v.β[k];
    end
    @test gross ≈ 100_000.0
    @test abs(dollar_β) < 1e-6
    @test book.shares["KO"] > 0.0 && book.shares["NVDA"] < 0.0
end

# ---------------------------------------------------------------------------------------------------------
# Covered calls bought as a buy-write.
# ---------------------------------------------------------------------------------------------------------

buy_write_tickers = ["AAPL", "MSFT", "SGOV", "SPY", "KO", "PEP"];
buy_write_closes = [100.0, 100.0, 100.0, 600.0, 50.0, 80.0];
buy_write_β = [1.0, 1.0, 0.0, 1.0, 1.0, 1.0];
buy_write_σ = [0.2, 0.2, 0.01, 0.01, 0.2, 0.2];

@testset "covered call lots from the option budget" begin
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.4, tickers = ["AAPL", "MSFT"],
        options = "covered_calls", option_tickers = ["KO", "PEP"], fixed_income_weight = 0.4);
    v1 = menu_view(buy_write_tickers, buy_write_closes; β = buy_write_β, σ_ε = buy_write_σ);
    book = new_book(100_000.0);
    state = Dict{String,Any}();
    orders = check_orders(menu_orders(fund, v1, book, state, s0), v1, book, fund, s0);

    # The budget is 0.2 × 100,000, split between KO and PEP: floor(10,000 / 5,000) = 2 lots of KO, and
    # floor(10,000 / 8,000) = 1 lot of PEP -
    @test order_on(orders, "KO", :stock).quantity ≈ 200.0
    @test order_on(orders, "PEP", :stock).quantity ≈ 100.0
    @test order_on(orders, "AAPL", :stock).quantity ≈ 200.0
    @test order_on(orders, "KO", :option).quantity == 2.0
    @test order_on(orders, "PEP", :option).quantity == 1.0
    @test order_on(orders, "KO", :option).legs[1].kind == :call && order_on(orders, "KO", :option).legs[1].side == :sell
    fill_all!(book, orders, v1, s0);
    # The lots cost USD 18,000 of the USD 20,000 budget, and the calls bring in their premiums -
    @test book.cash > 2_000.0

    # The next day, both calls are open, so the fund trades nothing -
    v2 = menu_view(buy_write_tickers, buy_write_closes; date = Date(2026, 12, 2), β = buy_write_β, σ_ε = buy_write_σ);
    @test isempty(menu_orders(fund, v2, book, state, s0))

    # The test moves PEP's call one week later, so that only KO's calls expire on KO's expiration. On that day, KO
    # closes at 60, and its calls take the 200 shares away. The fund buys new lots from the budget and sells one
    # call for each 100 shares -
    expiration = order_on(orders, "KO", :option).legs[1].expiration;
    for k ∈ 1:length(book.options)
        if book.options[k].underlying == "PEP"
            book.options[k].expiration = expiration + Day(7);
        end
    end
    closes = copy(buy_write_closes);
    closes[5] = 60.0;
    v3 = menu_view(buy_write_tickers, closes; date = expiration, β = buy_write_β, σ_ε = buy_write_σ);
    settle_expirations!(book, v3);
    @test !haskey(book.shares, "KO")
    orders = check_orders(menu_orders(fund, v3, book, state, s0), v3, book, fund, s0);
    budget = 0.2 * book_equity(book, v3, s0);
    lots = floor(budget / (2 * 100.0 * 60.0));
    @test length(orders) == 2
    @test orders[1].asset == :stock && orders[1].symbol == "KO" && orders[1].quantity ≈ 100.0 * lots
    @test orders[2].asset == :option && orders[2].symbol == "KO" && orders[2].quantity == lots
end

@testset "covered call lots merge with the equity sleeve" begin
    # AAPL is in both sleeves: 250 shares of the equity sleeve and floor(20,000 / 10,000) = 2 lots -
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.5, tickers = ["AAPL", "MSFT"],
        options = "covered_calls", option_tickers = ["AAPL"], fixed_income_weight = 0.3);
    v1 = menu_view(buy_write_tickers, buy_write_closes; β = buy_write_β, σ_ε = buy_write_σ);
    book = new_book(100_000.0);
    state = Dict{String,Any}();
    orders = check_orders(menu_orders(fund, v1, book, state, s0), v1, book, fund, s0);
    aapl = Order[];
    for k ∈ 1:length(orders)
        if orders[k].symbol == "AAPL" && orders[k].asset == :stock
            push!(aapl, orders[k]);
        end
    end
    @test length(aapl) == 1 && aapl[1].quantity ≈ 450.0
    @test order_on(orders, "AAPL", :option).quantity == 4.0
    fill_all!(book, orders, v1, s0);

    # A market turn makes the next day a pick day. AAPL has no estimates, so its equity target is 0, but the 4 open
    # calls keep 400 shares: the fund sells only 50 -
    α = zeros(6);
    α[1] = NaN;
    v2 = menu_view(buy_write_tickers, buy_write_closes; date = Date(2026, 12, 2), α = α, β = buy_write_β,
        σ_ε = buy_write_σ, ξ = 0.5);
    orders = check_orders(menu_orders(fund, v2, book, state, s0), v2, book, fund, s0);
    @test order_on(orders, "AAPL", :stock).side == :sell && order_on(orders, "AAPL", :stock).quantity ≈ 50.0
    fill_all!(book, orders, v2, s0);
    @test book.shares["AAPL"] ≈ 400.0
end

@testset "a covered call fund without an equity sleeve" begin
    fund = menu_fund("standard"; options = "covered_calls", option_tickers = ["KO"]);
    v = menu_view(buy_write_tickers, buy_write_closes);
    orders = check_orders(menu_orders(fund, v, new_book(100_000.0), Dict{String,Any}(), s0), v, new_book(100_000.0), fund, s0);
    @test order_on(orders, "KO", :stock).quantity ≈ 2_000.0
    @test order_on(orders, "KO", :option).quantity == 20.0
end

# ---------------------------------------------------------------------------------------------------------
# Spreads cover their short legs.
# ---------------------------------------------------------------------------------------------------------

@testset "credit spreads with the real costs" begin
    # The half-spreads of the fill lower the credit. Each credit spread ties up its collateral, so every spread the
    # sleeve builds keeps its collateral, with no SGOV or TLT to help -
    v = menu_view(["KO", "PEP", "MSFT", "SGOV", "SPY"], [50.0, 50.0, 50.0, 100.0, 600.0]);
    cases = [("bull_put", 0.0), ("bear_call", 0.0), ("bull_put", 0.6)];
    for (spread, equity_weight) ∈ cases
        fund = menu_fund("standard"; options = "vertical_spreads", option_tickers = ["KO", "PEP"], spread = spread);
        if equity_weight > 0.0
            fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = equity_weight,
                tickers = ["MSFT", "SPY"], options = "vertical_spreads", option_tickers = ["KO", "PEP"], spread = spread);
        end
        book = new_book(100_000.0);
        notes = String[];
        orders = menu_orders(fund, v, book, Dict{String,Any}(), s);
        kept = check_orders(orders, v, book, fund, s; notes = notes);
        @test length(orders_of(orders, :option)) == 2
        @test length(orders_of(kept, :option)) == 2
        @test isempty(notes)
        fill_all!(book, kept, v, s);
        @test collateral_shortfall(book, v) == 0.0
    end
end

@testset "call spreads without shares" begin
    v = menu_view(["KO", "SGOV", "SPY"], [50.0, 100.0, 600.0]);
    expiration = nearest_expiration(v.expirations, v.date, 30);
    for spread ∈ ("bull_call", "bear_call")
        # A bull call and a bear call spread keep their short call with no shares -
        fund = menu_fund("standard"; options = "vertical_spreads", option_tickers = ["KO"], spread = spread);
        book = new_book(100_000.0);
        notes = String[];
        orders = check_orders(menu_orders(fund, v, book, Dict{String,Any}(), s0), v, book, fund, s0; notes = notes);
        @test length(orders) == 1 && length(orders[1].legs) == 2
        @test isempty(notes)
        fill_all!(book, orders, v, s0);
        @test net_short_calls(book, "KO") == 0
        @test collateral_shortfall(book, v) == 0.0
    end

    # A naked short call is still dropped, and so is a short call whose long call expires on another day, the next
    # listed expiration -
    fund = menu_fund("standard"; options = "vertical_spreads", option_tickers = ["KO"], spread = "bear_call");
    naked = Order(:option, "KO", :sell, 1.0, [Leg("KO", :call, 52.0, expiration, :sell, 1)], "", "test");
    later = expiration;
    for k ∈ 1:length(v.expirations)
        if later == expiration && v.expirations[k] > expiration
            later = v.expirations[k];
        end
    end
    calendar = Order(:option, "KO", :sell, 1.0, [Leg("KO", :call, 55.0, later, :buy, 1),
        Leg("KO", :call, 52.0, expiration, :sell, 1)], "", "test");
    notes = String[];
    @test isempty(check_orders([naked, calendar], v, new_book(100_000.0), fund, s0; notes = notes))
    @test length(notes) == 2 && occursin("net short calls on KO would need 100 shares", notes[1])
    @test occursin("net short calls on KO would need 100 shares", notes[2])

    # The most a bear call spread can lose needs cash: USD 300 for the strikes 52 and 55 -
    bear = Order(:option, "KO", :sell, 1.0, [Leg("KO", :call, 55.0, expiration, :buy, 1),
        Leg("KO", :call, 52.0, expiration, :sell, 1)], "", "test");
    poor = new_book(10.0);
    notes = String[];
    @test isempty(check_orders([bear], v, poor, fund, s0; notes = notes))
    @test occursin("short options would need USD 300.0", notes[1])
end

@testset "the collateral of the short options" begin
    e = Date(2026, 12, 31);
    book = new_book(0.0);
    push!(book.options, OptionPosition("KO", :call, 52.0, e, -2));
    push!(book.options, OptionPosition("KO", :call, 55.0, e, 2));
    @test collateral_requirement(book) ≈ 600.0
    push!(book.options, OptionPosition("KO", :put, 50.0, e, -3));
    push!(book.options, OptionPosition("KO", :put, 45.0, e, 1));
    # One put spread of width 5, and two short puts that no long put covers -
    @test collateral_requirement(book) ≈ 600.0 + 500.0 + 2 * 5_000.0
    # A long call below the short call: the bull call spread cannot lose more than its debit -
    bull = new_book(0.0);
    push!(bull.options, OptionPosition("KO", :call, 55.0, e, -1));
    push!(bull.options, OptionPosition("KO", :call, 52.0, e, 1));
    @test collateral_requirement(bull) == 0.0 && call_shortage(bull, "KO") == 0.0
end

# ---------------------------------------------------------------------------------------------------------
# The other rules of check_orders.
# ---------------------------------------------------------------------------------------------------------

@testset "check_orders rules" begin
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.5, tickers = ["AAPL", "MSFT"]);
    v = menu_view(["AAPL", "MSFT", "SGOV", "TLT", "USDG", "SPY"], [100.0, 100.0, 100.0, 90.0, 1.0, 600.0]);
    expiration = nearest_expiration(v.expirations, v.date, 30);
    put_leg = Leg("AAPL", :put, 95.0, expiration, :sell, 1);

    # USDG trades only as crypto, and no other crypto -
    notes = String[];
    usdg_stock = Order(:stock, "USDG", :buy, 100.0, Leg[], "", "test");
    bitcoin = Order(:crypto, "BTC/USD", :buy, 1.0, Leg[], "", "test");
    usdg = Order(:crypto, "USDG/USD", :buy, 100.0, Leg[], "", "test");
    kept = check_orders([usdg_stock, bitcoin, usdg], v, new_book(10_000.0), fund, s; notes = notes);
    @test length(kept) == 1 && kept[1].symbol == "USDG/USD"
    @test length(notes) == 2 && occursin("USDG/USD", notes[1]) && occursin("USDG/USD", notes[2])

    # At most 4 legs -
    five = Order(:option, "AAPL", :buy, 1.0, [Leg("AAPL", :call, 100.0 + k, expiration, :buy, 1) for k ∈ 1:5], "", "test");
    notes = String[];
    @test isempty(check_orders([five], v, new_book(100_000.0), fund, s; notes = notes))
    @test occursin("4 legs", notes[1])

    # A short put needs cash, SGOV, and TLT worth 100 × strike × contracts -
    notes = String[];
    put = Order(:option, "AAPL", :sell, 1.0, [put_leg], "", "test");
    @test isempty(check_orders([put], v, new_book(1_000.0), fund, s; notes = notes))
    @test occursin("short options", notes[1])
    secured = new_book(1_000.0);
    secured.shares["TLT"] = 100.0;
    @test length(check_orders([put], v, secured, fund, s)) == 1
    usdg_only = new_book(1_000.0);
    usdg_only.usdg = 10_000.0;
    @test isempty(check_orders([put], v, usdg_only, fund, s))

    # A bull put spread needs only its width -
    spread = Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :put, 90.0, expiration, :buy, 1), put_leg], "", "test");
    @test length(check_orders([spread], v, new_book(1_000.0), fund, s)) == 1

    # A margin loan lowers the collateral, so a purchase that grows the loan is dropped when a short put is open -
    vk = menu_view(["AAPL", "KO", "SGOV", "SPY"], [100.0, 50.0, 100.0, 600.0]);
    loan = new_book(-1_000.0);
    loan.shares["KO"] = 400.0;
    push!(loan.options, OptionPosition("AAPL", :put, 95.0, expiration, -1));
    notes = String[];
    @test isempty(check_orders([Order(:stock, "AAPL", :buy, 50.0, Leg[], "", "test")], vk, loan, fund, s; notes = notes))
    @test occursin("short options", notes[1])
    @test length(check_orders([Order(:stock, "KO", :sell, 100.0, Leg[], "", "test")], vk, loan, fund, s)) == 1

    # A buy of SGOV is not dropped when the puts are already short of collateral -
    short_of = new_book(1_000.0);
    push!(short_of.options, OptionPosition("AAPL", :put, 95.0, expiration, -1));
    sgov = Order(:stock, "SGOV", :buy, 5.0, Leg[], "", "test");
    aapl = Order(:stock, "AAPL", :buy, 5.0, Leg[], "", "test");
    kept = check_orders([sgov, aapl], v, short_of, fund, s);
    @test length(kept) == 1 && kept[1].symbol == "SGOV"

    # Short stock: a minimum variance fund cannot sell short; a betting against beta fund can -
    notes = String[];
    sell_short = Order(:stock, "AAPL", :sell, 10.0, Leg[], "", "test");
    @test isempty(check_orders([sell_short], v, new_book(10_000.0), fund, s; notes = notes))
    @test occursin("short", notes[1])
    bab = menu_fund("advanced"; equity = "betting_against_beta", equity_weight = 1.0, tickers = ["AAPL", "MSFT"]);
    @test length(check_orders([sell_short], v, new_book(10_000.0), bab, s)) == 1
    @test isempty(check_orders([Order(:stock, "SPY", :sell, 1.0, Leg[], "", "test")], v, new_book(10_000.0), fund, s))

    # Gross stock exposure at most max_leverage × equity, but a sale that lowers it is fine -
    notes = String[];
    big = Order(:stock, "AAPL", :buy, 2_500.0, Leg[], "", "test");
    small = Order(:stock, "MSFT", :buy, 100.0, Leg[], "", "test");
    kept = check_orders([big, small], v, new_book(100_000.0), fund, s; notes = notes);
    @test length(kept) == 1 && kept[1].symbol == "MSFT"
    @test occursin("gross stock exposure", notes[1])
    levered = new_book(-150_000.0);
    levered.shares["AAPL"] = 2_400.0;
    sale = Order(:stock, "AAPL", :sell, 100.0, Leg[], "", "test");
    @test length(check_orders([sale, small], v, levered, fund, s)) == 1

    # An order the books cannot fill is dropped with a note, and the orders keep their order -
    notes = String[];
    broken = Order(:option, "AAPL", :buy, 1.5, [Leg("AAPL", :call, 100.0, expiration, :buy, 1)], "", "test");
    kept = check_orders([small, broken, usdg], v, new_book(100_000.0), fund, s; notes = notes);
    @test length(kept) == 2 && kept[1].symbol == "MSFT" && kept[2].symbol == "USDG/USD"
    @test length(notes) == 1 && occursin("whole number", notes[1])
end

# ---------------------------------------------------------------------------------------------------------
# The pick days, the preference weights, and the basket (ported from the course).
# ---------------------------------------------------------------------------------------------------------

@testset "pick days" begin
    picks = pick_days(zeros(50); repick_interval = 21);
    @test picks.day == [1, 22, 43]
    @test picks.reason == ["first", "scheduled", "scheduled"]
    ξ = zeros(40);
    for k ∈ 5:40
        ξ[k] = 0.3;
    end
    picks = pick_days(ξ; repick_interval = 21);
    @test picks.day == [1, 5, 26]
    @test picks.reason == ["first", "market turn", "scheduled"]
    # A turn on a scheduled day counts as a market turn -
    ξ = zeros(30);
    for k ∈ 22:30
        ξ[k] = 0.3;
    end
    @test pick_days(ξ; repick_interval = 21).reason == ["first", "market turn"]
    @test_throws ArgumentError pick_days(Float64[]; repick_interval = 21)
    @test_throws ArgumentError pick_days(zeros(3); repick_interval = 0)
end

@testset "preference weights and the basket" begin
    α = [0.1, -0.2, 0.05];
    β = [1.2, 0.05, -0.8];
    γ = gamma_scores(α, β, 0.15, 0.4, 0.1);
    for i ∈ 1:3
        @test γ[i] ≈ tanh((α[i] + β[i] * 0.15) / max(abs(β[i]), 0.1)^0.4)
    end
    @test gamma_basket([0.1, 0.5, 0.3, -0.2, 0.4], ["A", "A", "A", "B", "B"]; N = 2) == [2, 3, 4, 5]
    @test gamma_basket([0.2, 0.2, 0.1], ["A", "A", "A"]; N = 1) == [1]
    @test gamma_basket([0.2, 0.3], ["A", "B"]; N = 3) == [1, 2]
    @test_throws ArgumentError gamma_basket([0.2], ["A", "B"]; N = 1)
end

@testset "fund_orders" begin
    fund = menu_fund("standard"; equity = "minimum_variance", equity_weight = 0.5, tickers = ["AAPL", "MSFT"]);
    v = menu_view(stocks4, closes4; β = β4, σ_ε = σ4);
    a = fund_orders(fund, v, new_book(100_000.0), Dict{String,Any}(), s0);
    b = menu_orders(fund, v, new_book(100_000.0), Dict{String,Any}(), s0);
    @test length(a) == length(b) && a[1].symbol == b[1].symbol && a[1].quantity == b[1].quantity

    # An Expert fund needs decide from src/Expert.jl. This check runs only when no decide is loaded -
    expert = merge(fund, (design = "expert",));
    if !isdefined(@__MODULE__, :decide)
        message = "";
        try
            fund_orders(expert, v, new_book(100_000.0), Dict{String,Any}(), s0);
        catch err
            message = sprint(showerror, err);
        end
        @test occursin("src/Expert.jl", message)
    end
end

# ---------------------------------------------------------------------------------------------------------
# The fund settings: the other rejections, the defaults, and the shipped file.
# ---------------------------------------------------------------------------------------------------------

@testset "load_funds rejections" begin
    cases = [
        ("betting against beta on Standard", "equity = \"minimum_variance\"", "equity = \"betting_against_beta\"", "standard", "Advanced track"),
        ("updated estimates on Standard", "estimates = \"fixed\"", "estimates = \"updated\"", "standard", "Advanced track"),
        ("weights above 1", "fixed_income_weight = 0.4\n\n[fund_b]", "fixed_income_weight = 0.7\n\n[fund_b]", "standard", "add up to more than 1"),
        ("leverage above 2", "fixed_income = \"TLT\"", "fixed_income = \"TLT\"\nleverage = 2.5", "standard", "leverage"),
        ("leverage below 1", "fixed_income = \"TLT\"", "fixed_income = \"TLT\"\nleverage = 0.5", "standard", "leverage"),
        ("ticker outside the universe", "[\"MSFT\", \"JPM\"]", "[\"MSFT\", \"ZZZZ\"]", "standard", "ZZZZ"),
        ("option ticker outside the universe", "[\"KMI\"]", "[\"QQQQ\"]", "standard", "QQQQ"),
        ("repeated ticker", "[\"MSFT\", \"JPM\"]", "[\"MSFT\", \"MSFT\"]", "standard", "twice"),
        ("misspelled setting", "equity_weight = 0.4", "equity_wieght = 0.4", "standard", "equity_wieght"),
        ("missing setting", "options = \"cash_secured_puts\"\n", "", "standard", "options"),
        ("weight as text", "equity_weight = 0.4", "equity_weight = \"0.4\"", "standard", "equity_weight"),
        ("unknown equity choice", "equity = \"minimum_variance\"", "equity = \"momentum\"", "standard", "momentum"),
        ("deploy names no fund", "deploy = \"fund_a\"", "deploy = \"fund_c\"", "standard", "fund_c"),
        ("puts without option tickers", "option_tickers = [\"KMI\"]", "option_tickers = []", "standard", "option ticker"),
        ("covered calls without option tickers", "option_tickers = [\"KO\"]", "option_tickers = []", "standard", "option ticker"),
        ("fixed income ticker in the equity sleeve", "[\"MSFT\", \"JPM\"]", "[\"MSFT\", \"TLT\"]", "standard", "TLT"),
        ("Expert design on Standard", "[fund_b]\n", "[fund_b]\ndesign = \"expert\"\n", "standard", "Expert track"),
        ("menu fund on Expert", "deploy", "deploy", "expert", "expert"),
        ("not TOML", "deploy = \"fund_a\"", "deploy \"fund_a\"", "standard", "TOML"),
        ("order type not on the list", "deploy = \"fund_a\"", "deploy = \"fund_a\"\norder_type = \"stop\"", "standard", "order_type"),
        ("fund with no sleeve", "equity = \"minimum_variance\"\nequity_weight = 0.4\ntickers = [\"MSFT\", \"JPM\"]\noptions = \"cash_secured_puts\"\noption_tickers = [\"KMI\"]\nfixed_income = \"TLT\"\nfixed_income_weight = 0.4",
            "equity = \"none\"\nequity_weight = 0.0\noptions = \"none\"\nfixed_income = \"TLT\"\nfixed_income_weight = 0.0", "standard", "holds no sleeve"),
        ("equity sleeve with no money", "equity_weight = 0.4\ntickers = [\"MSFT\", \"JPM\"]\noptions = \"cash_secured_puts\"\noption_tickers = [\"KMI\"]\nfixed_income = \"TLT\"\nfixed_income_weight = 0.4",
            "equity_weight = 0.0\ntickers = [\"MSFT\", \"JPM\"]\noptions = \"none\"\nfixed_income = \"TLT\"\nfixed_income_weight = 0.0", "standard", "holds no sleeve"),
    ];
    for (name, old, new, track, expected) ∈ cases
        @testset "$(name)" begin
            message = menu_load_error(replace(menu_funds_text, old => new; count = 1), track);
            @test message != ""
            @test occursin(expected, message)
        end
    end

    # A file with one fund -
    one_fund = String(split(menu_funds_text, "[fund_b]")[1]);
    @test occursin("two funds", menu_load_error(one_fund, "standard"))

    # Two menu funds with the same settings: fund B copies fund A under another name -
    fund_a_text = String(split(split(menu_funds_text, "[fund_a]")[2], "[fund_b]")[1]);
    same_funds = String(split(menu_funds_text, "[fund_b]")[1]) * "[fund_b]" * fund_a_text;
    message = menu_load_error(same_funds, "standard");
    @test occursin("have the same settings", message) && occursin("fund_b", message)

    # A betting against beta fund whose ticker Alpaca does not mark easy to borrow -
    hard = copy(universe);
    for i ∈ 1:nrow(hard)
        if hard.ticker[i] == "MSFT"
            hard.easy_to_borrow[i] = false;
        end
    end
    table = Dict{String,Any}("equity" => "betting_against_beta", "equity_weight" => 1.0, "tickers" => ["MSFT", "JPM"],
        "options" => "none", "fixed_income" => "SGOV", "fixed_income_weight" => 0.0);
    message = "";
    try
        fund_settings("fund_x", table, "advanced", hard);
    catch err
        message = err.msg;
    end
    @test occursin("MSFT", message) && occursin("easy to borrow", message)

    # Betting against beta ranks at least two tickers, as minimum variance does -
    table["tickers"] = ["MSFT"];
    message = "";
    try
        fund_settings("fund_x", table, "advanced", universe);
    catch err
        message = err.msg;
    end
    @test occursin("list at least two tickers", message)
    table["tickers"] = String[];
    @test length(fund_settings("fund_x", table, "advanced", universe).tickers) >= 2
end

@testset "load_funds defaults and ticker lists" begin
    funds = menu_load(menu_funds_text, "standard");
    @test funds.deploy == "fund_a"

    # A file without an order_type line uses limit orders, and the line can choose market orders -
    @test funds.order_type == "limit"
    market_funds = menu_load(replace(menu_funds_text, "deploy = \"fund_a\"" => "deploy = \"fund_a\"\norder_type = \"market\""; count = 1), "standard");
    @test market_funds.order_type == "market"
    @test isequal(market_funds.funds[1], funds.funds[1])
    @test length(funds.funds) == 2
    a = funds.funds[1];
    b = funds.funds[2];
    @test a.name == "fund_a" && b.name == "fund_b"
    @test b.moneyness == 0.05 && b.width == 0.05 && b.spread == "bull_put" && b.days_to_expiration == 30
    @test b.put_kind == "each_stock" && b.leverage == 1.0 && b.design == "menu" && b.estimates == "fixed"
    @test b.tickers == ["MSFT", "JPM"] && b.option_tickers == ["KMI"]
    @test b.expert_settings isa Dict

    # An empty ticker list lets the utility basket pick from every stock of the universe -
    number_of_stocks = 0;
    for i ∈ 1:nrow(universe)
        if universe.kind[i] == "stock"
            number_of_stocks = number_of_stocks + 1;
        end
    end
    @test length(a.tickers) == number_of_stocks
    @test !("SPY" in a.tickers) && ("AAPL" in a.tickers)

    # The wheel's tickers stay out of an equity sleeve that picks from the universe -
    wheel = menu_fund("advanced"; equity = "betting_against_beta", equity_weight = 0.5, options = "wheel",
        option_tickers = ["KO"]);
    @test !("KO" in wheel.tickers) && ("PEP" in wheel.tickers)
    message = "";
    try
        menu_fund("advanced"; equity = "minimum_variance", equity_weight = 0.5, tickers = ["KO", "PEP"],
            options = "wheel", option_tickers = ["KO"]);
    catch err
        message = err.msg;
    end
    @test occursin("KO", message) && occursin("wheel", message)
end

@testset "the shipped funds.toml" begin
    funds = load_funds(joinpath(_ROOT, "config", "funds.toml"), "standard");
    @test funds.deploy in ("fund_a", "fund_b")
    a = funds.funds[1];
    b = funds.funds[2];
    @test a.equity == "utility_basket" && a.basket_per_sector == 3 && a.options == "covered_calls"
    @test a.equity_weight == 0.40 && a.fixed_income == "SGOV" && a.fixed_income_weight == 0.40
    @test a.option_tickers == ["APH", "FTV"]
    @test b.equity == "minimum_variance" && length(b.tickers) == 10 && b.options == "cash_secured_puts"
    @test b.fixed_income == "TLT" && b.fixed_income_weight == 0.40
    for fund ∈ (a, b)
        @test fund.moneyness == 0.05 && fund.width == 0.05 && fund.spread == "bull_put"
        @test fund.days_to_expiration == 30 && fund.put_kind == "each_stock" && fund.leverage == 1.0
    end
    # Fund B holds one stock from each of 10 sectors -
    sectors = String[];
    for k ∈ 1:length(b.tickers)
        for i ∈ 1:nrow(universe)
            if universe.ticker[i] == b.tickers[k]
                push!(sectors, universe.sector[i]);
            end
        end
    end
    @test length(unique(sectors)) == 10
end
