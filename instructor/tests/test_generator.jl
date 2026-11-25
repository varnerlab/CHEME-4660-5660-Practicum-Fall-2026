# Tests for the synthetic-market generator (Task 3): data/generator.jld2, load_generator, and synthetic_growth.
# The co-movement checks compare 10 synthetic markets of 504 days (seed 5660; market k uses 5660 + k, as the stress
# test numbers its paths) with the real growth rates of the fit window, 2016-01-04 to 2024-12-31.
using Statistics, LinearAlgebra;

# The statistics live with the instructor scripts, so that fit_generator.jl writes the same numbers -
include(joinpath(_ROOT, "instructor", "universe", "GeneratorChecks.jl"));

generator_data = load_generator(joinpath(_ROOT, "data", "generator.jld2"));
generator_prices = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
generator_n = length(generator_data.tickers);

@testset "contents" begin
    # SGOV and USDG grow at the T-bill rate in the stress test, so the generator leaves them out -
    @test !("SGOV" in generator_data.tickers) && !("USDG" in generator_data.tickers)
    @test sort(generator_data.tickers) == sort(filter(!=("SGOV"), generator_prices.tickers))
    @test "TLT" in generator_data.tickers && "XLC" in generator_data.tickers
    @test length(generator_data.sector) == generator_n
    @test length(generator_data.α) == generator_n && length(generator_data.β) == generator_n
    @test length(generator_data.ψ) == generator_n && all(generator_data.ψ .== 1.0)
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

@testset "sampling" begin
    G = synthetic_growth(generator_data, 504, 5660);
    @test size(G) == (504, generator_n)
    @test all(isfinite, G)
    # the same seed draws the same market, and another seed draws another market -
    @test synthetic_growth(generator_data, 504, 5660) == G
    @test synthetic_growth(generator_data, 504, 5661) != G
    # load_generator fits the models again from the stored series; a second load draws the same market -
    @test synthetic_growth(load_generator(joinpath(_ROOT, "data", "generator.jld2")), 504, 5660) == G
    @test size(synthetic_growth(generator_data, 1, 5660)) == (1, generator_n)
    @test_throws ArgumentError synthetic_growth(generator_data, 0, 5660)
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
