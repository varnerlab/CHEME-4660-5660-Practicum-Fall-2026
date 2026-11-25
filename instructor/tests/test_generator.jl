# Tests for the synthetic-market generator, its stock β drift, and the public sampling interface.
# The co-movement checks compare 10 synthetic markets of 504 days (seed 5660; market k uses 5660 + k, as the stress
# test numbers its paths) with the real growth rates of the fit window, 2016-01-04 to 2024-12-31.
using Statistics, LinearAlgebra;

module StandaloneGeneratorTest
    include(joinpath(@__DIR__, "..", "..", "src", "Generator.jl"));
end

# The statistics live with the instructor scripts, so that fit_generator.jl writes the same numbers -
include(joinpath(_ROOT, "instructor", "universe", "GeneratorChecks.jl"));

generator_file = joinpath(_ROOT, "data", "generator.jld2");
generator_data = StandaloneGeneratorTest.load_generator(generator_file);
generator_prices = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
generator_n = length(generator_data.tickers);

@testset "contents" begin
    # SGOV and USDG grow at the T-bill rate in the stress test, so the generator leaves them out -
    @test !("SGOV" in generator_data.tickers) && !("USDG" in generator_data.tickers)
    @test sort(generator_data.tickers) == sort(filter(!=("SGOV"), generator_prices.tickers))
    @test "TLT" in generator_data.tickers && "XLC" in generator_data.tickers
    @test length(generator_data.sector) == generator_n
    @test length(generator_data.α) == generator_n && length(generator_data.β) == generator_n
    @test length(generator_data.ψ) == generator_n && all(0.0 .< generator_data.ψ .<= 1.0)
    @test size(generator_data.Δ) == (11, generator_n)
    @test length(generator_data.μ) == 12
    @test size(generator_data.chol_L) == (12, 12) && istril(generator_data.chol_L)
    @test length(generator_data.factor_models) == 11
    # the paths start on the last day of the stored prices, so a data refresh needs a refit -
    @test generator_data.start_date == generator_prices.dates[end]
    @test generator_data.fit_start == Date(2016, 1, 4) && generator_data.fit_stop == Date(2024, 12, 31)
    columns = [findfirst(==(t), generator_prices.tickers) for t in generator_data.tickers]
    @test generator_data.start_close == generator_prices.close[end, columns]
    # SPY is the market: its growth rate is the market factor, with no sector part and no own part -
    k = findfirst(==("SPY"), generator_data.tickers)
    @test generator_data.α[k] == 0.0 && generator_data.β[k] == 1.0 && all(generator_data.Δ[:, k] .== 0.0)
    @test length(generator_data.own_models) == generator_n - 1 && !haskey(generator_data.own_models, "SPY")
    # every other ticker, stock or ETF, loads on all 11 sector factors -
    @test all(i -> i == k || count(!=(0.0), generator_data.Δ[:, i]) == 11, 1:generator_n)
    @test_throws ArgumentError load_generator(joinpath(_ROOT, "data", "no-such-generator.jld2"))
end

@testset "stock drift calibration" begin
    base = JLD2.load(generator_file);
    stock = findall(!=("ETF"), generator_data.sector);
    etf = findall(==("ETF"), generator_data.sector);
    α_mean = mean(base["α"][stock]);
    @test generator_data.α[stock] == α_mean .+ 0.62 .* (base["α"][stock] .- α_mean)
    @test generator_data.α[etf] == base["α"][etf]
    @test generator_data.β == base["β"]
    @test generator_data.β_halflife == 126.0
    @test all(iszero, generator_data.β_scale[etf])
    @test generator_data.ψ[etf] == base["ψ"][etf]

    # A appears in the calibration table. ABNB does not and receives the stock median -
    a = findfirst(==("A"), generator_data.tickers);
    abnb = findfirst(==("ABNB"), generator_data.tickers);
    @test generator_data.β_scale[a] == 4.165780690527775
    @test generator_data.β_scale[abnb] == 4.988227798385586

    # Across stocks, adding the drift variance back recovers the fitted own variance -
    own_variance = [var(filter(isfinite, base["U"][:, i])) for i ∈ stock];
    market_variance = base["chol_L"][1, 1]^2;
    drift_variance = [JumpHMM.drift_variance(126.0, generator_data.β_scale[i]) * market_variance for i ∈ stock];
    @test generator_data.ψ[stock].^2 .* own_variance .+ drift_variance ≈ base["ψ"][stock].^2 .* own_variance
end

@testset "sampling" begin
    days = 504;
    seed = 5660;
    G = StandaloneGeneratorTest.synthetic_growth(generator_data, days, seed);
    @test size(G) == (504, generator_n)
    @test all(isfinite, G)
    # the same seed draws the same market, and another seed draws another market -
    @test synthetic_growth(generator_data, 504, 5660) == G
    @test synthetic_growth(generator_data, 504, 5661) != G
    # load_generator fits the models again from the stored series; a second load draws the same market -
    @test synthetic_growth(load_generator(generator_file), days, seed) == G
    @test size(synthetic_growth(generator_data, 1, seed)) == (1, generator_n)
    @test_throws ArgumentError synthetic_growth(generator_data, 0, seed)

    # Turning off only the drift keeps the other draws in the same order and leaves every ETF path identical -
    no_drift = merge(generator_data, (β_scale = zeros(generator_n),));
    G_no_drift = synthetic_growth(no_drift, days, seed);
    etf = findall(==("ETF"), generator_data.sector);
    @test G_no_drift[:, etf] == G[:, etf]
    a = findfirst(==("A"), generator_data.tickers);
    spy = findfirst(==("SPY"), generator_data.tickers);
    shocks = Random.randn(Random.Xoshiro(3 * 10^12 + seed), days, generator_n);
    drift = JumpHMM.drift_path(shocks[:, a], generator_data.β_halflife, generator_data.β_scale[a]);
    @test G[:, a] ≈ G_no_drift[:, a] .+ drift .* G[:, spy]
end

@testset "co-movement" begin
    real = real_statistics(generator_prices, generator_data, _SETTINGS);
    syn = synthetic_statistics(generator_data, 504, 10, _SETTINGS.seed, _SETTINGS.Δt);
    lo = (same_sector = minimum(syn.same_sector),);
    hi = (same_sector = maximum(syn.same_sector),);
    @test lo.same_sector <= real.same_sector <= hi.same_sector     # average same-sector correlation inside the synthetic range
    @test abs(mean(syn.corr_RE_Util) - real.corr_RE_Util) < 0.10   # the gap the Cholesky step closes
    @test abs(mean(syn.vol_SPY) - real.vol_SPY) / real.vol_SPY < 0.15
    @test abs(mean(syn.corr_TLT_SPY) - real.corr_TLT_SPY) < 0.10
end
