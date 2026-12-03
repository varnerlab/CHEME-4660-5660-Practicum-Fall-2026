# Tests of the Expert track: the example decide of instructor/reference/Expert.jl, the starter src/Expert.jl, the
# Expert rules of load_funds, and the checks of the orders that a decide returns. Each decide runs inside its own
# sandbox module with the supplied code, so Main keeps the track file that Include.jl loaded.

# The supplied files the engine uses, in the order of Include.jl. The engine checks an Expert fund's state with
# check_state of Paper.jl -
const EXPERT_ENGINE_FILES = ["Config.jl", "Pricing.jl", "Data.jl", "Types.jl", "Book.jl", "Estimates.jl",
    "Generator.jl", "Paper.jl", "Menu.jl", "Engine.jl", "Backtest.jl", "Stress.jl"];

# A sandbox module with the supplied code, the test helpers, and one track file ("" for none) -
function expert_sandbox(name::Symbol, track_file::String)::Module
    sandbox = Module(name);
    Core.eval(sandbox, :(using Test, Dates, DataFrames));
    Core.eval(sandbox, :(const _ROOT = $(_ROOT)));
    for file ∈ EXPERT_ENGINE_FILES
        Base.include(sandbox, joinpath(_ROOT, "src", file));
    end
    Base.include(sandbox, joinpath(_ROOT, "instructor", "tests", "helpers.jl"));
    if track_file != ""
        Base.include(sandbox, track_file);
    end
    return sandbox;
end

# The message of the error that a call stops with, or "" when the call returns -
function expert_error_message(f::Function, args...)::String
    try
        f(args...);
    catch err
        return sprint(showerror, err);
    end
    return "";
end

# The Expert block of the shipped config/funds.toml as a fund settings file: the deploy line, then each example line
# of the block, from the commented [fund_a] line on, without its "# " -
function expert_funds_text()::String
    lines = readlines(joinpath(_ROOT, "config", "funds.toml"));
    start = 0;
    for k ∈ 1:length(lines)
        if start == 0 && lines[k] == "# [fund_a]"
            start = k;
        end
    end
    text = "deploy = \"fund_a\"\n";
    if start == 0
        return text;
    end
    for k ∈ start:length(lines)
        if startswith(lines[k], "# [") || occursin(r"^# [a-z_]+ = ", lines[k])
            text = text * lines[k][3:end] * "\n";
        end
    end
    return text;
end

# Load a fund settings file from its text, on a track -
function expert_load(text::String, track::String)::NamedTuple
    path = joinpath(mktempdir(), "funds.toml");
    write(path, text);
    return load_funds(path, track);
end

# The message of the ArgumentError that load_funds stops with, or "" when the file loads -
function expert_load_message(text::String, track::String)::String
    message = "";
    try
        expert_load(text, track);
    catch err
        if !(err isa ArgumentError)
            rethrow();
        end
        message = err.msg;
    end
    return message;
end

# The notes that start with "error" -
function expert_error_notes(notes::Vector{String})::Vector{String}
    found = String[];
    for k ∈ 1:length(notes)
        if startswith(notes[k], "error")
            push!(found, notes[k]);
        end
    end
    return found;
end

expert_settings_file = load_config(joinpath(_ROOT, "config", "defaults.toml"));
reference_expert = expert_sandbox(:ExpertReference, joinpath(_ROOT, "instructor", "reference", "Expert.jl"));
starter_expert = expert_sandbox(:ExpertStarter, joinpath(_ROOT, "src", "Expert.jl"));

# ---------------------------------------------------------------------------------------------------------
# The Expert funds of config/funds.toml, and the Expert rules of load_funds.
# ---------------------------------------------------------------------------------------------------------

@testset "the Expert block of config/funds.toml" begin
    funds = expert_load(expert_funds_text(), "expert");
    @test funds.deploy == "fund_a"
    @test length(funds.funds) == 2
    @test funds.funds[1].name == "fund_a" && funds.funds[2].name == "fund_b"
    @test funds.funds[1].design == "expert" && funds.funds[2].design == "expert"
    @test funds.funds[1].estimates == "fixed" && funds.funds[2].estimates == "fixed"
    @test funds.funds[1].expert_settings == Dict{String,Any}("spy_weight" => 0.60)
    @test funds.funds[2].expert_settings == Dict{String,Any}("spy_weight" => 0.80)

    # The example funds of the shipped file stay Standard funds -
    shipped = load_funds(joinpath(_ROOT, "config", "funds.toml"), "standard");
    @test shipped.funds[1].design == "menu" && shipped.funds[2].design == "menu"
    @test isempty(shipped.funds[1].listed_tickers) && !isempty(shipped.funds[1].tickers)
    @test shipped.funds[2].listed_tickers == shipped.funds[2].tickers
end

@testset "load_funds Expert rules" begin
    text = expert_funds_text();

    # Two Expert funds with the same expert_settings -
    same = replace(text, "spy_weight = 0.80" => "spy_weight = 0.60"; count = 1);
    @test same != text
    message = expert_load_message(same, "expert");
    @test occursin("the two funds must differ in at least one setting", message)
    @test occursin("fund_a", message) && occursin("fund_b", message)

    # TOML permits NaN as a value. Two identical settings tables still describe the same fund -
    same_nan = replace(same, "spy_weight = 0.60" => "value = nan");
    @test occursin("the two funds must differ in at least one setting", expert_load_message(same_nan, "expert"))

    # Two Expert funds without expert_settings are the same fund twice -
    bare = "deploy = \"fund_a\"\n[fund_a]\ndesign = \"expert\"\n[fund_b]\ndesign = \"expert\"\n";
    @test occursin("the two funds must differ in at least one setting", expert_load_message(bare, "expert"))

    # The Expert track has no update of the estimates, so an Expert fund uses the fixed estimates -
    updated = replace(text, "[fund_b]\ndesign = \"expert\"\n" => "[fund_b]\ndesign = \"expert\"\nestimates = \"updated\"\n"; count = 1);
    @test updated != text
    message = expert_load_message(updated, "expert");
    @test occursin("fund_b", message) && occursin("updated", message) && occursin("fixed", message)

    # An Expert fund needs the Expert track -
    @test occursin("Expert track", expert_load_message(text, "standard"))
    @test occursin("Expert track", expert_load_message(text, "advanced"))
end

# ---------------------------------------------------------------------------------------------------------
# The example decide (the reference) and the starter.
# ---------------------------------------------------------------------------------------------------------

@testset "the example decide" begin
    ref = reference_expert;

    # The reference defines decide and names no menu part. The course package exports minimum_variance_weights, so the
    # check reads the text of the files -
    @test isdefined(ref, :decide)
    menu_parts = ["minimum_variance_weights", "utility_weights", "covered_call_order", "cash_secured_put_order",
        "protective_put_order", "vertical_spread_order", "ewls_update", "bab_weights", "wheel_next"];
    for path ∈ (joinpath(_ROOT, "instructor", "reference", "Expert.jl"), joinpath(_ROOT, "src", "Expert.jl"))
        text = read(path, String);
        for name ∈ menu_parts
            @test !occursin(name, text)
        end
    end

    # The first day buys 60% of the equity in whole shares of SPY and the rest in whole shares of TLT -
    settings = Dict{String,Any}("spy_weight" => 0.6);
    state = Dict{String,Any}();
    book = ref.new_book(100_000.0);
    view = ref.test_view(["SPY", "TLT", "SGOV"], [600.0, 90.0, 100.0]; date = Date(2026, 12, 1));
    orders = ref.decide(view, book, settings, state);
    @test length(orders) == 2
    @test orders[1].asset == :stock && orders[1].symbol == "SPY" && orders[1].side == :buy && orders[1].quantity == 100.0
    @test orders[2].asset == :stock && orders[2].symbol == "TLT" && orders[2].side == :buy && orders[2].quantity == 444.0
    @test state["last_rebalance"] == Date(2026, 12, 1)

    # The fund holds the shares. A later day of the same month trades nothing -
    book.shares["SPY"] = 100.0;
    book.shares["TLT"] = 444.0;
    book.cash = 100_000.0 - 60_000.0 - 39_960.0;
    later = ref.test_view(["SPY", "TLT", "SGOV"], [600.0, 90.0, 100.0]; date = Date(2026, 12, 2));
    @test isempty(ref.decide(later, book, settings, state))
    @test state["last_rebalance"] == Date(2026, 12, 1)

    # The first trading day of the next month trades back to the weights. TLT rose, so the sale of TLT comes first -
    january = ref.test_view(["SPY", "TLT", "SGOV"], [600.0, 110.0, 100.0]; date = Date(2027, 1, 4));
    orders = ref.decide(january, book, settings, state);
    @test length(orders) == 2
    @test orders[1].symbol == "TLT" && orders[1].side == :sell && orders[1].quantity == 444.0 - 395.0
    @test orders[2].symbol == "SPY" && orders[2].side == :buy && orders[2].quantity == 108.0 - 100.0
    @test state["last_rebalance"] == Date(2027, 1, 4)

    # The same month of another year is a new month, so the example rebalances again -
    next_december = ref.test_view(["SPY", "TLT", "SGOV"], [600.0, 90.0, 100.0]; date = Date(2027, 12, 1));
    state["last_rebalance"] = Date(2026, 12, 1);
    ref.decide(next_december, book, settings, state);
    @test state["last_rebalance"] == Date(2027, 12, 1)

    # With listed expirations, the first day also sells one TLT call for each 100 TLT shares, after the purchases.
    # TLT closes at USD 90, so the strike is USD 94.50 rounded up to the next USD 1 strike, USD 95. The listed
    # expiration closest to 30 days after December 1 is December 31 -
    base = ref.test_view(["SPY", "TLT", "SGOV"], [600.0, 90.0, 100.0]; date = Date(2026, 12, 1));
    listed = [Date(2026, 12, 18), Date(2026, 12, 31), Date(2027, 1, 15)];
    first_day = ref.MarketView(base.date, base.tickers, base.close, base.history, base.sector, base.tbill, listed,
        base.α, base.β, base.σ_ε, base.g̃_M, base.ξ);
    state = Dict{String,Any}();
    orders = ref.decide(first_day, ref.new_book(100_000.0), settings, state);
    @test length(orders) == 3
    @test orders[2].symbol == "TLT" && orders[2].side == :buy && orders[2].quantity == 444.0
    @test orders[3].asset == :option && orders[3].symbol == "TLT" && orders[3].quantity == 4.0
    @test length(orders[3].legs) == 1
    @test orders[3].legs[1] == ref.Leg("TLT", :call, 95.0, Date(2026, 12, 31), :sell, 1)

    # With four TLT calls open, the January rebalance keeps 400 TLT shares, 100 for each call, in place of the target
    # of 395 shares, and sells no new call -
    book = ref.new_book(100_000.0);
    book.shares["SPY"] = 100.0;
    book.shares["TLT"] = 444.0;
    book.cash = 100_000.0 - 60_000.0 - 39_960.0;
    push!(book.options, ref.OptionPosition("TLT", :call, 95.0, Date(2027, 1, 15), -4));
    base = ref.test_view(["SPY", "TLT", "SGOV"], [600.0, 110.0, 100.0]; date = Date(2027, 1, 4));
    january = ref.MarketView(base.date, base.tickers, base.close, base.history, base.sector, base.tbill,
        [Date(2027, 1, 15), Date(2027, 2, 5)], base.α, base.β, base.σ_ε, base.g̃_M, base.ξ);
    state = Dict{String,Any}("last_rebalance" => Date(2026, 12, 1));
    orders = ref.decide(january, book, settings, state);
    @test length(orders) == 2
    @test orders[1].symbol == "TLT" && orders[1].side == :sell && orders[1].quantity == 444.0 - 400.0
    @test orders[2].symbol == "SPY" && orders[2].side == :buy && orders[2].quantity == 108.0 - 100.0
end

@testset "the example decide through the backtest" begin
    ref = reference_expert;
    s = expert_settings_file;
    funds = expert_load(expert_funds_text(), "expert").funds;
    results = NamedTuple[];
    for k ∈ 1:2
        result = ref.backtest(funds[k], s);
        push!(results, result);

        # The notes record only the expirations and the assignments of the calls. No order was dropped -
        for note ∈ result.notes
            @test occursin("expired worthless", note) || occursin("was called away", note)
        end

        # The fund trades SPY and TLT shares only on the first trading day of each month, and sells TLT calls on
        # any day with no TLT call open -
        first_days = Date[];
        for t ∈ 1:length(result.records)
            if t == 1 || month(result.records[t].date) != month(result.records[t - 1].date)
                push!(first_days, result.records[t].date);
            end
        end
        @test nrow(result.trades) > 0
        calls = 0;
        for i ∈ 1:nrow(result.trades)
            @test result.trades.symbol[i] in ("SPY", "TLT")
            if result.trades.asset[i] == "stock"
                @test result.trades.date[i] in first_days
            else
                @test result.trades.asset[i] == "option" && result.trades.reason[i] == "covered call"
                calls = calls + 1;
            end
        end
        @test calls > 0

        # The example has no margin calls -
        @test result.metrics.margin_calls == 0
    end

    # Fund A holds 60% SPY and 40% TLT, and the calls add a little income, so it ends close to the 60/40 benchmark -
    benchmark = ref.benchmarks_real(funds[1], s)["60/40"];
    @test abs(results[1].metrics.terminal / benchmark[end] - 1.0) < 0.01

    # The two funds differ in their SPY weight, so their wealth differs -
    @test results[1].metrics.terminal != results[2].metrics.terminal
end

@testset "both Expert variants through a 3-path stress test" begin
    funds = expert_load(expert_funds_text(), "expert").funds;
    for fund ∈ funds
        result = reference_expert.stress(fund, expert_settings_file; paths = 3);
        @test length(result.terminal) == 3
        for k ∈ 1:3
            @test isfinite(result.terminal[k])
        end
        @test isempty(result.notes)
        @test result.comparison_terminal == result.benchmarks["60/40"]
    end
end

@testset "decide cannot change the engine's books or prices" begin
    # A decide that changes its books, its closes, and its price history, as in the lint review's proof -
    path = joinpath(mktempdir(), "Expert.jl");
    write(path, """
    function decide(view::MarketView, book::Book, settings::Dict, state::Dict{String,Any})::Vector{Order}
        book.shares["SPY"] = get(book.shares, "SPY", 0.0) + 1000.0;
        book.cash = 1.0e9;
        push!(book.options, OptionPosition("SPY", :put, 1.0, Date(2027, 1, 15), 1));
        view.close[1] = 0.01;
        try
            view.history[1, 1] = -1.0;
        catch err
            state["assignment"] = err;
        end
        try
            view.history .= 0.0;
        catch err
            state["broadcast"] = err;
        end
        state["copy"] = copy(view.history);
        state["copy"][1, 1] = -1.0;
        return Order[];
    end
    """);
    sandbox = expert_sandbox(:ExpertMutation, path);
    fund = expert_load(expert_funds_text(), "expert").funds[1];
    view = sandbox.test_view(["SPY", "TLT", "SGOV"], [600.0, 90.0, 100.0]);
    book = sandbox.new_book(100_000.0);
    history_before = copy(view.history);
    state = Dict{String,Any}();
    @test isempty(sandbox.fund_orders(fund, view, book, state, expert_settings_file))

    # The engine's books and view are unchanged -
    @test book.cash == 100_000.0 && isempty(book.shares) && isempty(book.options)
    @test view.close == [600.0, 90.0, 100.0]
    @test view.history == history_before

    # An assignment to the history stops with an ArgumentError, and a copy of the history can change -
    @test state["assignment"] isa ArgumentError && occursin("view.history", state["assignment"].msg)
    @test state["broadcast"] isa ArgumentError
    @test state["copy"] isa Matrix{Float64} && state["copy"][1, 1] == -1.0
end

@testset "the starter stops with Complete decide (starters score 0)" begin
    st = starter_expert;

    # The starter's body is one error line of code, after the copy-ready example -
    lines = readlines(joinpath(_ROOT, "src", "Expert.jl"));
    error_lines = 0;
    for k ∈ 1:length(lines)
        if startswith(Base.strip(lines[k]), "error(\"Complete decide: ")
            error_lines = error_lines + 1;
        end
    end
    @test error_lines == 1

    # A call of the starter stops with "Complete decide" -
    view = st.test_view(["SPY", "TLT"], [600.0, 90.0]);
    message = expert_error_message(st.decide, view, st.new_book(100_000.0), Dict{String,Any}("spy_weight" => 0.6),
        Dict{String,Any}());
    @test occursin("Complete decide", message)

    # So does the backtest of an Expert fund -
    funds = expert_load(expert_funds_text(), "expert").funds;
    @test occursin("Complete decide", expert_error_message(st.backtest, funds[1], expert_settings_file))
end

@testset "the starter's example is the reference" begin
    # Delete the "#     " of each line of the starter's example, and compare with the lines of the reference -
    starter_lines = readlines(joinpath(_ROOT, "src", "Expert.jl"));
    first_line = 0;
    last_line = 0;
    for k ∈ 1:length(starter_lines)
        if occursin("# Replace the error line below with these", starter_lines[k])
            first_line = k + 1;
        end
        if occursin("error(\"Complete decide", starter_lines[k])
            last_line = k - 1;
        end
    end
    @test first_line > 0 && last_line >= first_line
    example = String[];
    for k ∈ first_line:last_line
        line = starter_lines[k];
        if Base.strip(line) == "#"
            push!(example, "");
        else
            position = findfirst("#     ", line);
            push!(example, line[1:(first(position) - 1)] * line[(last(position) + 1):end]);
        end
    end
    reference_text = read(joinpath(_ROOT, "instructor", "reference", "Expert.jl"), String);
    @test occursin(join(example, "\n"), reference_text)
end

# ---------------------------------------------------------------------------------------------------------
# The checks of the orders that an Expert decide returns (a test-only decide, in its own sandbox).
# ---------------------------------------------------------------------------------------------------------

expert_rule_breaker = expert_sandbox(:ExpertRuleBreaker, "");
Core.eval(expert_rule_breaker, quote
    # Five option legs, a crypto other than USDG, and ten shares of SPY -
    function decide(view::MarketView, book::Book, settings::Dict, state::Dict{String,Any})::Vector{Order}
        legs = Leg[];
        for k ∈ 1:5
            push!(legs, Leg("SPY", :call, 600.0 + 5.0 * k, Date(2026, 12, 18), :buy, 1));
        end
        five_legs = Order(:option, "SPY", :buy, 1.0, legs, "", "five legs");
        bitcoin = Order(:crypto, "BTC/USD", :buy, 1.0, Leg[], "", "bitcoin");
        spy = Order(:stock, "SPY", :buy, 10.0, Leg[], "", "ten shares of SPY");
        return [five_legs, bitcoin, spy];
    end
end);

@testset "check_orders drops an Expert fund's 5-leg option order and BTC/USD order" begin
    rb = expert_rule_breaker;
    fund = expert_load(expert_funds_text(), "expert").funds[1];
    view = rb.test_view(["SPY", "TLT", "USDG"], [600.0, 90.0, 1.0]);
    book = rb.new_book(100_000.0);
    notes = String[];
    trades = rb.trade_table();
    rb.step!(book, fund, view, Dict{String,Any}(), 0, expert_settings_file; notes = notes, trades = trades);

    # Two orders are dropped, each with a note that says why, and the third order fills -
    @test length(notes) == 2
    @test occursin("dropped", notes[1]) && occursin("at most 4 legs", notes[1])
    @test occursin("dropped", notes[2]) && occursin("BTC/USD", notes[2]) && occursin("the only crypto", notes[2])
    @test isempty(expert_error_notes(notes))
    @test nrow(trades) == 1 && trades.symbol[1] == "SPY"
    @test book.shares["SPY"] == 10.0 && book.usdg == 0.0 && isempty(book.options)
end

# ---------------------------------------------------------------------------------------------------------
# Include.jl on the Expert track, and Main.
# ---------------------------------------------------------------------------------------------------------

@testset "Include.jl loads src/Expert.jl on the Expert track, and the reference with --solution" begin
    # A copy of Include.jl in a folder whose TRACK.txt says expert, with links to the folders of the practicum -
    folder = mktempdir();
    cp(joinpath(_ROOT, "Include.jl"), joinpath(folder, "Include.jl"));
    write(joinpath(folder, "TRACK.txt"), "expert\n");
    for name ∈ ("src", "config", "data", "instructor")
        symlink(joinpath(_ROOT, name), joinpath(folder, name));
    end

    # A fresh Julia process loads the copy and calls decide on the first day -
    probe = "include(\"Include.jl\"); include(joinpath(\"instructor\", \"tests\", \"helpers.jl\")); " *
        "v = test_view([\"SPY\", \"TLT\"], [600.0, 90.0]); " *
        "println(length(decide(v, new_book(100_000.0), Dict{String,Any}(\"spy_weight\" => 0.6), Dict{String,Any}())))";
    julia = Base.julia_cmd();
    project = "--project=$(_ROOT)";
    messages = IOBuffer();
    starter_command = Cmd(`$julia $project --startup-file=no -e $probe`; dir = folder, ignorestatus = true);
    starter_run = run(pipeline(starter_command; stdout = devnull, stderr = messages));
    @test starter_run.exitcode != 0
    @test occursin("Complete decide", String(take!(messages)))
    solution_command = Cmd(`$julia $project --startup-file=no -e $probe -- --solution`; dir = folder);
    @test Base.strip(read(solution_command, String)) == "2"
end

@testset "Main keeps its track file" begin
    @test isdefined(Main, :decide) == (_TRACK == "expert")
    if _TRACK == "expert"
        @test abspath(String(functionloc(decide, (MarketView, Book, Dict, Dict{String,Any}))[1])) == abspath(_TRACK_PATH)
    end
    @test parentmodule(reference_expert.decide) === reference_expert
    @test parentmodule(starter_expert.decide) === starter_expert
    @test parentmodule(expert_rule_breaker.decide) === expert_rule_breaker
end
