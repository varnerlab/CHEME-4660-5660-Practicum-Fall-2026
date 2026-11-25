# Tests of the daily engine (src/Engine.jl), the backtest and the benchmarks (src/Backtest.jl), and the updated
# estimates (src/Estimates.jl). The engine calls the student functions through the menu composer, so the cases in
# engine_cases.jl run inside a sandbox module that holds the supplied code and the Advanced references (ruling R42).
# A second sandbox holds the Advanced starter, to show that a starter run stops with its "Complete <name>" message.

# The supplied files the engine uses, in the order of Include.jl -
engine_files = ("Config.jl", "Pricing.jl", "Data.jl", "Types.jl", "Book.jl", "Estimates.jl", "Menu.jl", "Engine.jl",
    "Backtest.jl");

# A sandbox module with the supplied code, the Advanced references, and the test helpers -
engine_sandbox = Module(:EngineSandbox);
Core.eval(engine_sandbox, :(using Test, Dates, DataFrames, Random, Statistics));
Core.eval(engine_sandbox, :(const _ROOT = $(_ROOT)));
for file ∈ engine_files
    Base.include(engine_sandbox, joinpath(_ROOT, "src", file));
end
Base.include(engine_sandbox, joinpath(_ROOT, "instructor", "reference", "Advanced.jl"));
Base.include(engine_sandbox, joinpath(_ROOT, "instructor", "tests", "helpers.jl"));

# The cases, run inside the sandbox -
Base.include(engine_sandbox, joinpath(_ROOT, "instructor", "tests", "engine_cases.jl"));

# A sandbox module with the supplied code and the Advanced starter -
engine_starter = Module(:EngineStarterSandbox);
Core.eval(engine_starter, :(using Test, Dates, DataFrames));
Core.eval(engine_starter, :(const _ROOT = $(_ROOT)));
for file ∈ engine_files
    Base.include(engine_starter, joinpath(_ROOT, "src", file));
end
Base.include(engine_starter, joinpath(_ROOT, "src", "Advanced.jl"));

# The message of the error that a backtest in the starter sandbox stops with, or "" when it runs -
function starter_backtest_message(fund_index::Int, estimates_mode::String)::String
    message = "";
    try
        Core.eval(engine_starter, quote
            settings = load_config(joinpath(_ROOT, "config", "defaults.toml"));
            fund = load_funds(joinpath(_ROOT, "config", "funds.toml"), "standard").funds[$(fund_index)];
            fund = merge(fund, (estimates = $(estimates_mode),));
            backtest(fund, settings);
        end);
    catch err
        message = sprint(showerror, err);
    end
    return message;
end

@testset "starters stop the backtest with their Complete message (starters score 0)" begin
    # An updated fund stops in the views, at the first call of ewls_update -
    @test occursin("Complete ewls_update", starter_backtest_message(2, "updated"))
    # The example funds stop at the first weight function they call -
    @test occursin("Complete utility_weights", starter_backtest_message(1, "fixed"))
    @test occursin("Complete minimum_variance_weights", starter_backtest_message(2, "fixed"))
end

@testset "Main keeps its track file" begin
    # The engine sandbox holds its own copy of the references, and the starter sandbox its own starter -
    @test parentmodule(engine_sandbox.ewls_update) === engine_sandbox
    @test parentmodule(engine_starter.ewls_update) === engine_starter
    @test isdefined(Main, :ewls_update) == (_TRACK == "advanced")
end
