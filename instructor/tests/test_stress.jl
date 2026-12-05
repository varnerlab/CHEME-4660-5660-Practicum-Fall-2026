# Tests of the stress test and the gates (src/Stress.jl). The stress test runs the funds through the menu composer, which
# calls the student functions, so the cases in stress_cases.jl run inside a sandbox module that holds the supplied code
# and the Advanced references. A second sandbox holds the Advanced starter, to show that a stress test with a starter
# stops with its "Complete <name>" message.

# The supplied files the stress test uses, in the order of Include.jl -
stress_files = ("Config.jl", "Pricing.jl", "Data.jl", "Types.jl", "Book.jl", "Estimates.jl", "Generator.jl", "Menu.jl",
    "Engine.jl", "Backtest.jl", "Stress.jl");

# A sandbox module with the supplied code, the Advanced references, and the test helpers -
stress_sandbox = Module(:StressSandbox);
Core.eval(stress_sandbox, :(using Test, Dates, DataFrames, Random, Statistics));
Core.eval(stress_sandbox, :(const _ROOT = $(_ROOT)));
for file ∈ stress_files
    Base.include(stress_sandbox, joinpath(_ROOT, "src", file));
end
Base.include(stress_sandbox, joinpath(_ROOT, "instructor", "reference", "Advanced.jl"));
Base.include(stress_sandbox, joinpath(_ROOT, "instructor", "tests", "helpers.jl"));

# The cases, run inside the sandbox -
Base.include(stress_sandbox, joinpath(_ROOT, "instructor", "tests", "stress_cases.jl"));

# A sandbox module with the supplied code and the Advanced starter -
stress_starter = Module(:StressStarterSandbox);
Core.eval(stress_starter, :(using Test, Dates, DataFrames));
Core.eval(stress_starter, :(const _ROOT = $(_ROOT)));
for file ∈ stress_files
    Base.include(stress_starter, joinpath(_ROOT, "src", file));
end
Base.include(stress_starter, joinpath(_ROOT, "src", "Advanced.jl"));

# The message of the error that a one-path stress test in the starter sandbox stops with, or "" when it runs -
function starter_stress_message(fund_index::Int, estimates_mode::String)::String
    message = "";
    try
        Core.eval(stress_starter, quote
            settings = load_config(joinpath(_ROOT, "config", "defaults.toml"));
            fund = load_funds(joinpath(_ROOT, "config", "funds.toml"), "standard").funds[$(fund_index)];
            fund = merge(fund, (estimates = $(estimates_mode),));
            stress(fund, settings; paths = 1);
        end);
    catch err
        message = sprint(showerror, err);
    end
    return message;
end

@testset "starters stop the stress test with their Complete message (starters score 0)" begin
    # An updated fund stops in the views, at the first call of ewls_update -
    @test occursin("Complete ewls_update", starter_stress_message(2, "updated"))
    # The example funds stop at the first weight function they call -
    @test occursin("Complete utility_weights", starter_stress_message(1, "fixed"))
    @test occursin("Complete minimum_variance_weights", starter_stress_message(2, "fixed"))
end

@testset "the report reads the shapes of stress and gates" begin
    # The stress result of fund A from the sandbox, with its gates, in the entry that the report reads -
    entry = (fund = stress_sandbox.fund_a, backtest = nothing, benchmarks = nothing, stress = stress_sandbox.first_run,
        gates = stress_sandbox.gates(stress_sandbox.first_run, stress_sandbox.s));
    html = stress_html((settings = _SETTINGS, funds = [entry]));
    @test occursin("<svg", html)
    @test occursin("Median terminal wealth versus 60/40", html)
    @test occursin("NPV of 60/40 on the last day (the comparison fund of the fourth gate)", html)
    @test occursin("CVaR of the loss", html)

    # The comparison fund of an updated fund keeps its name after "versus ", and its row names it -
    updated_entry = merge(entry, (stress = stress_sandbox.updated_run,
        gates = stress_sandbox.gates(stress_sandbox.updated_run, stress_sandbox.s)));
    @test comparison_label(updated_entry.gates) == "the same fund with fixed estimates"
    html = stress_html((settings = _SETTINGS, funds = [updated_entry]));
    @test occursin("NPV of the comparison fund of the fourth gate on the last day", html)
    @test occursin("(the same fund with fixed estimates)", html)

    # Two funds with different comparison funds share one gate row, and each cell holds its own limit -
    html = stress_html((settings = _SETTINGS, funds = [entry, updated_entry]));
    @test occursin("Median terminal wealth versus the comparison fund", html)
    @test count("(at least USD ", html) == 2
end

@testset "a stress result without a median Sharpe ratio, and a wealth that is not a number" begin
    # When half or more of the paths have no Sharpe ratio, the median is -Inf, the gate fails, and the report says so
    # in words -
    no_sharpe = merge(stress_sandbox.first_run, (sharpe = fill(NaN, 2),));
    table = stress_sandbox.gates(no_sharpe, stress_sandbox.s);
    @test table.value[1] == -Inf && !table.passed[1]
    @test gate_value_text("Median Sharpe", -Inf) == "no Sharpe ratio on half or more of the paths"
    @test gate_value_text("Median Sharpe", 0.4321) == "0.43"
    entry = (fund = stress_sandbox.fund_a, backtest = nothing, benchmarks = nothing, stress = no_sharpe, gates = table);
    html = stress_html((settings = _SETTINGS, funds = [entry]));
    @test occursin("no Sharpe ratio on half or more of the paths", html) && !occursin("-Inf", html)

    # A wealth that is not a number stops the percentiles with a message that names the fund, the path, and the day -
    wealth = [100_000.0 100_000.0; 101_000.0 NaN; 102_000.0 99_000.0];
    message = "";
    try
        stress_sandbox.path_percentiles(wealth, "fund_a");
    catch err
        message = sprint(showerror, err);
    end
    @test occursin("fund_a", message) && occursin("path 2", message) && occursin("day 1", message)
    @test stress_sandbox.path_percentiles(wealth[:, 1:1], "fund_a")[:, 3] == wealth[:, 1]
end

@testset "Include.jl loads the stress test after the backtest and before the charts" begin
    include_text = read(joinpath(_ROOT, "Include.jl"), String);
    backtest_at = findfirst("\"Backtest.jl\"", include_text);
    stress_at = findfirst("\"Stress.jl\"", include_text);
    svg_at = findfirst("\"Svg.jl\"", include_text);
    @test !isnothing(stress_at)
    @test first(backtest_at) < first(stress_at) < first(svg_at)
    @test isdefined(Main, :stress) && isdefined(Main, :gates) && isdefined(Main, :synthetic_views)
end
