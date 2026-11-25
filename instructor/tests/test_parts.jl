# The student parts: the references give the right answers, and every starter stops with "Complete <name>".
# The references are loaded from instructor/reference/ into their own modules, so this file does not need --solution.
using LinearAlgebra, Random, VLQuantitativeFinancePackage

reference_standard = load_track_file(joinpath(_ROOT, "instructor", "reference", "Standard.jl"));
reference_advanced = load_track_file(joinpath(_ROOT, "instructor", "reference", "Advanced.jl"));
starter_standard = load_track_file(joinpath(_ROOT, "src", "Standard.jl"));
starter_advanced = load_track_file(joinpath(_ROOT, "src", "Advanced.jl"));

standard_names = [:minimum_variance_weights, :utility_weights, :covered_call_order, :cash_secured_put_order,
    :protective_put_order, :vertical_spread_order];
advanced_names = vcat(standard_names, [:ewls_update, :bab_weights, :wheel_next]);

# Each track defines exactly its own parts -
for name ∈ standard_names
    @test isdefined(reference_standard, name)
    @test isdefined(starter_standard, name)
end
for name ∈ advanced_names
    @test isdefined(reference_advanced, name)
    @test isdefined(starter_advanced, name)
end
for name ∈ [:ewls_update, :bab_weights, :wheel_next]
    @test !isdefined(reference_standard, name)
    @test !isdefined(starter_standard, name)
end

# The references give the right answers, on both tracks -
for ref ∈ (reference_standard, reference_advanced)
    @test ref.utility_weights([0.5, -0.2, 0.3]) ≈ [0.625, 0.0, 0.375]
    @test ref.utility_weights([-0.1, -0.2]) == [0.0, 0.0]
    @test ref.utility_weights(Float64[]) == Float64[]

    w = ref.minimum_variance_weights([0.8, 1.2, 1.0], [0.2, 0.3, 0.25], 0.18);
    @test sum(w) ≈ 1.0
    @test all(w .>= 0.0)
    @test ref.minimum_variance_weights(Float64[], Float64[], 0.18) == Float64[]

    # A stock with a large β and a large residual risk gets a negative raw weight; the clipped weights add to 1 -
    β = [0.2, 1.0, 3.0];
    σ_ε = [0.05, 0.1, 0.4];
    Σ = 0.18^2 * (β * transpose(β)) + Diagonal(σ_ε .^ 2);
    raw = Σ \ ones(3);
    raw = raw / sum(raw);
    clipped = max.(raw, 0.0);
    expected = clipped / sum(clipped);
    @test any(raw .< 0.0)
    @test ref.minimum_variance_weights(β, σ_ε, 0.18) ≈ expected atol = 1e-12

    @test ref.covered_call_order(250.0, 101.3, 0.05, 1.0) == (contracts = 2, strike = 107.0)
    @test ref.covered_call_order(250.0, 100.0, 0.10, 1.0) == (contracts = 2, strike = 110.0)
    @test ref.covered_call_order(99.0, 100.0, 0.05, 1.0).contracts == 0
    @test ref.cash_secured_put_order(20_000.0, 101.3, 0.05, 1.0) == (contracts = 2, strike = 96.0)
    @test ref.protective_put_order(200_000.0, 1.0, 500.0, 0.05, 2.5) == (contracts = 4, strike = 475.0)
    @test ref.vertical_spread_order(100.0, 0.05, "bull_call", 1.0) == (kind = :call, buy_strike = 100.0, sell_strike = 105.0)
    @test ref.vertical_spread_order(100.0, 0.05, "bull_put", 1.0) == (kind = :put, buy_strike = 95.0, sell_strike = 100.0)
    @test ref.vertical_spread_order(100.0, 0.05, "bear_put", 1.0) == (kind = :put, buy_strike = 100.0, sell_strike = 95.0)
    @test ref.vertical_spread_order(100.0, 0.05, "bear_call", 1.0) == (kind = :call, buy_strike = 105.0, sell_strike = 100.0)
    # Off the grid: the second strike sits on the strike grid -
    @test ref.vertical_spread_order(101.3, 0.05, "bull_call", 1.0) == (kind = :call, buy_strike = 101.0, sell_strike = 106.0)
    @test ref.vertical_spread_order(101.3, 0.05, "bull_put", 1.0) == (kind = :put, buy_strike = 96.0, sell_strike = 101.0)
    @test ref.vertical_spread_order(100.0, 0.001, "bull_call", 1.0) == (kind = :call, buy_strike = 100.0, sell_strike = 101.0)
    @test ref.vertical_spread_order(100.0, 0.001, "bear_put", 1.0) == (kind = :put, buy_strike = 100.0, sell_strike = 99.0)
    @test ref.vertical_spread_order(101.3, 0.05, "bull_call", 2.5) == (kind = :call, buy_strike = 102.5, sell_strike = 107.5)
    @test ref.vertical_spread_order(101.3, 0.05, "bear_call", 2.5) == (kind = :call, buy_strike = 107.5, sell_strike = 102.5)
    @test_throws ArgumentError ref.vertical_spread_order(100.0, 0.05, "butterfly", 1.0)
end

# The Advanced references -
ref = reference_advanced;
@test ref.bab_weights([0.6, 1.4, 0.9, 1.1]).w_low ≈ [0.75, 0.0, 0.25, 0.0]
@test ref.bab_weights([0.6, 1.4, 0.9, 1.1]).w_high ≈ [0.0, 0.75, 0.0, 0.25]
@test ref.bab_weights([0.3, 0.9, 0.6, 1.2, 1.0]).w_low ≈ [2 / 3, 0.0, 1 / 3, 0.0, 0.0]
@test ref.bab_weights([0.3, 0.9, 0.6, 1.2, 1.0]).w_high ≈ [0.0, 0.0, 0.0, 2 / 3, 1 / 3]
@test ref.bab_weights([1.0]).w_low == [0.0]
@test ref.wheel_next("hold put", true, false, false) == "sell call"
@test ref.wheel_next("hold call", false, true, false) == "sell put"
@test ref.wheel_next("hold put", false, false, false) == "sell put"
@test ref.wheel_next("hold put", false, false, true) == "hold put"
@test ref.wheel_next("sell put", false, false, true) == "hold put"
@test ref.wheel_next("sell put", false, false, false) == "sell put"
@test ref.wheel_next("sell call", false, false, true) == "hold call"
@test ref.wheel_next("sell call", false, false, false) == "sell call"
@test ref.wheel_next("hold call", false, false, true) == "hold call"
@test ref.wheel_next("hold call", false, false, false) == "sell call"
@test_throws ArgumentError ref.wheel_next("dance", false, false, false)

# The EWLS update matches the course package: seed both, apply 100 seeded updates, compare α and β -
package_state = ewls_init(0.05, 1.1, 0.2; market_mean = 0.1, market_variance = 0.04);
student_state = ewls_start(0.05, 1.1, 0.2, 0.1, 0.04, 63.0);
@test ewls_estimates(student_state).α ≈ 0.05 atol = 1e-10
@test ewls_estimates(student_state).β ≈ 1.1 atol = 1e-10
@test ewls_estimates(student_state).σ_ε ≈ 0.2 atol = 1e-10
rng = MersenneTwister(2026);
for t ∈ 1:100
    g_m = 0.1 + 0.2 * randn(rng);
    g_i = 0.03 + 1.3 * g_m + 0.25 * randn(rng);
    ewls_update!(package_state, g_i, g_m);
    global student_state = ref.ewls_update(student_state, g_i, g_m, package_state.δ);
end
estimates = ewls_estimates(student_state);
@test estimates.α ≈ package_state.α atol = 1e-10
@test estimates.β ≈ package_state.β atol = 1e-10
@test estimates.σ_ε ≈ package_state.σ_ε atol = 1e-10
@test length(student_state) == 6

# Every starter stops with "Complete <name>" -
function complete_message(f::Function, args...)::String
    try
        f(args...);
    catch err
        return sprint(showerror, err);
    end
    return "";
end

for sandbox ∈ (starter_standard, starter_advanced)
    @test occursin("Complete minimum_variance_weights", complete_message(sandbox.minimum_variance_weights, [0.8, 1.2], [0.2, 0.3], 0.18))
    @test occursin("Complete utility_weights", complete_message(sandbox.utility_weights, [0.5, 0.3]))
    @test occursin("Complete covered_call_order", complete_message(sandbox.covered_call_order, 250.0, 101.3, 0.05, 1.0))
    @test occursin("Complete cash_secured_put_order", complete_message(sandbox.cash_secured_put_order, 20_000.0, 101.3, 0.05, 1.0))
    @test occursin("Complete protective_put_order", complete_message(sandbox.protective_put_order, 200_000.0, 1.0, 500.0, 0.05, 2.5))
    for spread ∈ ("bull_call", "bear_put", "bull_put", "bear_call")
        @test occursin("Complete vertical_spread_order", complete_message(sandbox.vertical_spread_order, 100.0, 0.05, spread, 1.0))
    end
end
@test occursin("Complete ewls_update", complete_message(starter_advanced.ewls_update, student_state, 0.1, 0.1, 0.99))
@test occursin("Complete bab_weights", complete_message(starter_advanced.bab_weights, [0.6, 1.4, 0.9, 1.1]))
for stage ∈ ("sell put", "hold put", "sell call", "hold call")
    @test occursin("Complete wheel_next", complete_message(starter_advanced.wheel_next, stage, false, false, false))
end

# Include.jl loads the starter, or the reference with --solution. A fresh Julia process reads the switch from ARGS.
# The Expert track file holds only decide, so test_expert.jl runs the same check for the Expert track -
if _TRACK != "expert"
    probe = "include(\"Include.jl\"); println(sum(utility_weights([0.5, 0.3])))";
    starter_command = Cmd(`$(Base.julia_cmd()) --project=. --startup-file=no -e $probe`; dir = _ROOT, ignorestatus = true);
    starter_run = run(pipeline(starter_command; stdout = devnull, stderr = devnull));
    @test starter_run.exitcode != 0
    solution_command = Cmd(`$(Base.julia_cmd()) --project=. --startup-file=no -e $probe -- --solution`; dir = _ROOT);
    @test Base.strip(read(solution_command, String)) == "1.0"
end
