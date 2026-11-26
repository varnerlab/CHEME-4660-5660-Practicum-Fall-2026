# Tests for the prices, the universe table, the T-bill series, and the fixed estimates.
# The checks read the committed files in data/. They need no network and no credentials.
using Statistics, DataFrames, CSV;

# The jump check lives with the instructor scripts, so that the test loads it without running the pull -
include(joinpath(_ROOT, "instructor", "universe", "Checks.jl"));

p = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
u = load_universe(joinpath(_ROOT, "data", "universe.csv"));

@testset "prices" begin
    @test p.dates[1] == Date(2016, 1, 4) && issorted(p.dates)
    @test all(t -> t in p.tickers, ["SPY", "TLT", "SGOV", "QQQ", "IWM", "XLK", "META", "UBER", "PLTR"])
    @test !("GEV" in p.tickers) && !("SOLV" in p.tickers)
    @test size(p.close) == (length(p.dates), length(p.tickers))
    @test isfinite(p.close[1, findfirst(==("META"), p.tickers)])   # rename FB to META handled
    @test count(isfinite, p.close[end, :]) == length(p.tickers)    # every kept ticker has a last close
    # no single-day growth beyond 0.5/Δt except the listed real events -
    @test isempty(unexplained_jumps(p))
end

# The open, high, low, and volume arrays are compressed, so CodecZlib loads before they are read -
using JLD2, CodecZlib;
@testset "open, high, low, and volume" begin
    bars = JLD2.load(joinpath(_ROOT, "data", "prices.jld2"));
    @test sort(collect(keys(bars))) == ["close", "dates", "high", "low", "open", "tickers", "volume"]
    @test bars["dates"] == p.dates && bars["tickers"] == p.tickers && isequal(bars["close"], p.close)
    for name ∈ ("open", "high", "low", "volume")
        @test size(bars[name]) == size(p.close) && eltype(bars[name]) == Float64
        @test isnan.(bars[name]) == isnan.(p.close)
    end

    # On every day with a close, the low is at most the open and the close, the high is at least both, and the volume is
    # not negative -
    in_range = true;
    for i ∈ eachindex(p.close)
        if isfinite(p.close[i])
            top = bars["high"][i] * (1 + 1e-9);
            bottom = bars["low"][i] * (1 - 1e-9);
            if !(bottom <= p.close[i] <= top && bottom <= bars["open"][i] <= top && bars["volume"][i] >= 0.0)
                in_range = false;
            end
        end
    end
    @test in_range
end

@testset "calendar" begin
    # the days with an SPY bar are the days of the hand-written holiday file -
    @test trading_days(first(p.dates), last(p.dates)) == p.dates
end

@testset "universe" begin
    cutoff = p.dates[findlast(<(Date(2025, 1, 1)), p.dates) - 503];
    @test all(u.first_date[u.kind .== "stock"] .<= cutoff)
    @test count(u.kind .== "stock") >= 480
    @test count(u.kind .== "etf") == 16
    @test sort(u.ticker) == sort(p.tickers)
    @test all(u.sector[u.kind .== "etf"] .== "ETF")
    @test all(u.filled_days .<= 5)
    @test eltype(u.shortable) == Bool && eltype(u.easy_to_borrow) == Bool
end

@testset "tbill" begin
    tb = CSV.read(joinpath(_ROOT, "data", "tbill.csv"), DataFrame; comment = "#");
    @test tb.date[end] >= p.dates[end] - Day(5)
    @test tbill_rate(tb, Date(2026, 9, 4)) ≈ 0.0377
    # a Saturday takes the value of the Friday before -
    @test tbill_rate(tb, Date(2026, 9, 5)) == tbill_rate(tb, Date(2026, 9, 4))
    @test_throws ArgumentError tbill_rate(tb, Date(2000, 1, 1))
end

@testset "estimates" begin
    est = load_estimates(joinpath(_ROOT, "data", "estimates.csv"));
    @test est.β[est.ticker .== "SPY"][1] ≈ 1.0 atol = 1e-12
    @test est.α[est.ticker .== "SPY"][1] ≈ 0.0 atol = 1e-12
    @test all(t -> t in est.ticker, u.ticker)
    stocks = est[in.(est.ticker, Ref(u.ticker[u.kind .== "stock"])), :];
    @test all(isfinite, stocks.α) && all(isfinite, stocks.β) && all(isfinite, stocks.σ_ε)
    @test all(stocks.σ_ε .> 0.0)
    # the _market row packs the SPY mean growth rate, its variance, and the xi gain -
    m = est[est.ticker .== "_market", :];
    @test nrow(m) == 1
    fit = p.dates .<= _SETTINGS.fit_stop;
    spy = p.close[fit, findfirst(==("SPY"), p.tickers)];
    g = log.(spy[2:end] ./ spy[1:end-1]) ./ _SETTINGS.Δt;
    @test m.α[1] ≈ mean(g) && m.β[1] ≈ var(g)
    @test m.σ_ε[1] > 1.0
end
