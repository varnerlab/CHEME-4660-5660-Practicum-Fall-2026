s = load_config(joinpath(_ROOT, "config", "defaults.toml"));
@test s.start_capital == 100_000.0
@test s.margin_rate == 0.065 && s.maintenance == 0.30 && s.max_leverage == 2.0
@test s.usdg_rate == 0.07 && s.depeg_chance == 0.02 && s.depeg_depth == 0.12 && s.depeg_days == 5
@test s.gate_sharpe == 0.3 && s.gate_drawdown == 0.25 && s.gate_failure == 0.10
@test s.gate_cvar == 0.20 && s.gate_cvar_level == 0.95
@test s.vol_window == 63 && s.vol_floor == 0.10 && s.lr_steps == 101
@test s.stock_half_spread == 0.0005 && s.option_half_spread == 0.03 && s.usdg_half_spread == 0.0001
@test s.fit_start == Date(2016, 1, 4) && s.fit_stop == Date(2024, 12, 31) && s.backtest_start == Date(2025, 1, 2)
@test s.stress_days == 252 && s.stress_paths == 200 && s.check_paths == 10 && s.seed == 5660
@test s.repick_interval == 21 && s.half_life == 63.0 && s.prior_weight == 63.0 && s.β_floor == 0.1

# Bad settings: each case changes one line of config/defaults.toml and expects an ArgumentError that names the setting.
text = read(joinpath(_ROOT, "config", "defaults.toml"), String);
folder = mktempdir();
cases = [
    ("missing key", "seed = 5660\n", "", "seed"),
    ("whole number given as a float", "seed = 5660", "seed = 5660.0", "seed"),
    ("whole number given as true", "depeg_days = 5", "depeg_days = true", "depeg_days"),
    ("number given as text", "margin_rate = 0.065", "margin_rate = \"0.065\"", "margin_rate"),
    ("number given as true", "usdg_rate = 0.07", "usdg_rate = true", "usdg_rate"),
    ("date given as text", "fit_start = 2016-01-04", "fit_start = \"2016-01-04\"", "fit_start"),
    ("fit window out of order", "fit_stop = 2024-12-31", "fit_stop = 2015-12-31", "fit_start"),
    ("backtest before the fit window ends", "backtest_start = 2025-01-02", "backtest_start = 2024-06-03", "backtest_start"),
    ("negative capital", "start_capital = 100000.0", "start_capital = -1.0", "start_capital"),
    ("leverage above 2", "max_leverage = 2.0", "max_leverage = 2.5", "max_leverage"),
    ("leverage below 1", "max_leverage = 2.0", "max_leverage = 0.5", "max_leverage"),
    ("maintenance of 1", "maintenance = 0.30", "maintenance = 1.0", "maintenance"),
    ("negative spread", "stock_half_spread = 0.0005", "stock_half_spread = -0.1", "stock_half_spread"),
    ("depeg chance above 1", "depeg_chance = 0.02", "depeg_chance = 1.5", "depeg_chance"),
    ("volatility window of 1", "vol_window = 63", "vol_window = 1", "vol_window"),
    ("gate failure above 1", "gate_failure = 0.10", "gate_failure = 2.0", "gate_failure"),
    ("CVaR gate of 0", "gate_cvar = 0.20", "gate_cvar = 0.0", "gate_cvar"),
    ("CVaR level of 1", "gate_cvar_level = 0.95", "gate_cvar_level = 1.0", "gate_cvar_level"),
    ("missing CVaR level", "gate_cvar_level = 0.95\n", "", "gate_cvar_level"),
    ("no stress paths", "stress_paths = 200", "stress_paths = 0", "stress_paths"),
    ("half-life of 0", "half_life = 63.0", "half_life = 0.0", "half_life"),
];
for (name, old, new, setting) ∈ cases
    path = joinpath(folder, "bad.toml");
    write(path, replace(text, old => new; count = 1));
    @testset "$(name)" begin
        err = nothing;
        try
            load_config(path);
        catch e
            err = e;
        end
        @test err isa ArgumentError
        @test err isa ArgumentError && occursin(setting, err.msg)
    end
end

# A file that is not valid TOML gives one plain message -
path = joinpath(folder, "broken.toml");
write(path, "seed 5660\n");
@test_throws ArgumentError load_config(path)

# fund_setting returns the type it reads, or the default -
@testset "fund_setting" begin
    table = Dict{String,Any}("days" => 30, "weight" => 1, "name" => "spy", "tickers" => ["KO", "PEP"]);
    @test fund_setting(table, "fund_a", "days", Int, 7) === 30
    @test fund_setting(table, "fund_a", "weight", Float64, 0.5) === 1.0
    @test fund_setting(table, "fund_a", "name", String, "each_stock") == "spy"
    @test fund_setting(table, "fund_a", "tickers", Vector{String}, String[]) == ["KO", "PEP"]
    @test fund_setting(table, "fund_a", "leverage", Float64, 1.0) === 1.0
    @test_throws ArgumentError fund_setting(table, "fund_a", "options", String, nothing)
    @test_throws ArgumentError fund_setting(Dict{String,Any}("days" => 30.0), "fund_a", "days", Int, 7)
    @test_throws ArgumentError fund_setting(Dict{String,Any}("weight" => true), "fund_a", "weight", Float64, 0.5)
end

import SHA;

@testset "the checker's SHA-256 of config/defaults.toml matches the file" begin
    # check_submission.jl warns that config/defaults.toml differs when the hash in test/Rubric.jl does not match the
    # supplied file, so a change to config/defaults.toml needs a new hash -
    rubric = read(joinpath(_ROOT, "test", "Rubric.jl"), String);
    found = match(r"PRACTICUM_DEFAULTS_SHA256_NEW = \"([0-9a-f]{64})\"", rubric);
    @test !isnothing(found)
    @test found.captures[1] == bytes2hex(open(SHA.sha256, joinpath(_ROOT, "config", "defaults.toml")))

    # The checker also accepts the file of release 2026.1, which a student who keeps the old file still has -
    @test occursin("PRACTICUM_DEFAULTS_SHA256 = \"1046cd514180127e4f00be0e9d79177b61cc785b840f65b9eed04f1da42d9e45\"", rubric)
end
