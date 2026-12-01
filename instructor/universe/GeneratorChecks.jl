# Statistics that check how the synthetic markets move together. Instructor only.
#
# fit_generator.jl writes these numbers to GENERATOR-CHECK.md, and instructor/tests/test_generator.jl tests them,
# so that both read the same definitions. Each statistic compares the real growth rates of the fit window,
# 2016-01-04 to 2024-12-31, with synthetic markets from src/Generator.jl:
#   same_sector    the average correlation of two different stocks in the same GICS sector
#   corr_RE_Util   the average correlation of a Real Estate stock and a Utilities stock
#   vol_SPY        the volatility of SPY, the standard deviation of its growth rates times sqrt(Δt) (1/sqrt(yr))
#   corr_TLT_SPY   the correlation of TLT and SPY
# A real pair of tickers is correlated over the days on which both tickers have a growth rate. ETFs have the
# sector "ETF", so they never enter the two sector statistics.
using Statistics;

"""
    pair_correlation(x::Vector{Float64}, y::Vector{Float64}) -> Float64

Correlate two series of growth rates over the days on which both are finite.

### Arguments

- `x`, `y`: Two series of growth rates of the same length (1/yr), with `NaN` on the days without a growth rate.

### Returns

- The correlation of `x` and `y` over the days on which both are finite.
"""
function pair_correlation(x::Vector{Float64}, y::Vector{Float64})::Float64

    # Keep the days on which both series have a growth rate -
    xs = Float64[];
    ys = Float64[];
    for t ∈ 1:length(x)
        if isfinite(x[t]) && isfinite(y[t])
            push!(xs, x[t]);
            push!(ys, y[t]);
        end
    end
    return cor(xs, ys);
end

"""
    market_statistics(G::Matrix{Float64}, tickers::Vector{String}, sector::Vector{String}, Δt::Float64) -> NamedTuple

Measure how the tickers of one market move together, real or synthetic.

### Arguments

- `G`: The growth rates (1/yr), days × tickers, with `NaN` on the days without a growth rate.
- `tickers`: The ticker of each column of `G`. The list must hold SPY and TLT.
- `sector`: The GICS sector of each ticker, or `"ETF"`.
- `Δt`: One trading day (yr).

### Returns

- A `NamedTuple` `(same_sector, corr_RE_Util, vol_SPY, corr_TLT_SPY)`; see the header of this file.
"""
function market_statistics(G::Matrix{Float64}, tickers::Vector{String}, sector::Vector{String},
    Δt::Float64)::NamedTuple

    # Average the correlation of each pair of different stocks in the same sector, and of each pair of a Real
    # Estate stock and a Utilities stock -
    number_of_tickers = length(tickers);
    same_total = 0.0;
    same_count = 0;
    pair_total = 0.0;
    pair_count = 0;
    for i ∈ 1:number_of_tickers
        for j ∈ (i + 1):number_of_tickers
            if sector[i] == "ETF" || sector[j] == "ETF"
                continue;
            end
            if sector[i] == sector[j]
                same_total = same_total + pair_correlation(G[:, i], G[:, j]);
                same_count = same_count + 1;
            end
            if (sector[i] == "Real Estate" && sector[j] == "Utilities") ||
               (sector[i] == "Utilities" && sector[j] == "Real Estate")
                pair_total = pair_total + pair_correlation(G[:, i], G[:, j]);
                pair_count = pair_count + 1;
            end
        end
    end

    # The volatility of SPY, and the correlation of TLT and SPY -
    spy = G[:, findfirst(==("SPY"), tickers)];
    tlt = G[:, findfirst(==("TLT"), tickers)];
    spy_finite = Float64[];
    for t ∈ 1:length(spy)
        if isfinite(spy[t])
            push!(spy_finite, spy[t]);
        end
    end

    return (same_sector = same_total / same_count, corr_RE_Util = pair_total / pair_count,
        vol_SPY = std(spy_finite) * sqrt(Δt), corr_TLT_SPY = pair_correlation(tlt, spy));
end

"""
    real_statistics(prices::NamedTuple, generator::NamedTuple, settings::NamedTuple) -> NamedTuple

Measure the real market of the fit window for the tickers of the generator.

### Arguments

- `prices`: The prices from `load_prices`.
- `generator`: The generator from `load_generator`.
- `settings`: The settings from `config/defaults.toml`. The function uses `fit_start`, `fit_stop`, and `Δt`.

### Returns

- The `market_statistics` of the real growth rates from `settings.fit_start` to `settings.fit_stop`.
"""
function real_statistics(prices::NamedTuple, generator::NamedTuple, settings::NamedTuple)::NamedTuple

    # The rows of the fit window, and the column of each generator ticker in the prices -
    rows = Int[];
    for t ∈ 1:length(prices.dates)
        if prices.dates[t] >= settings.fit_start && prices.dates[t] <= settings.fit_stop
            push!(rows, t);
        end
    end
    number_of_tickers = length(generator.tickers);
    G = fill(NaN, length(rows) - 1, number_of_tickers);
    for i ∈ 1:number_of_tickers
        column = findfirst(==(generator.tickers[i]), prices.tickers);
        for t ∈ 1:(length(rows) - 1)
            G[t, i] = log(prices.close[rows[t + 1], column] / prices.close[rows[t], column]) / settings.Δt;
        end
    end
    return market_statistics(G, generator.tickers, generator.sector, settings.Δt);
end

"""
    synthetic_statistics(generator::NamedTuple, days::Int, number_of_markets::Int, seed::Int, Δt::Float64) -> NamedTuple

Measure synthetic markets drawn with `synthetic_growth`, numbered as the stress test numbers its paths.

### Arguments

- `generator`: The generator from `load_generator`.
- `days`: The length of each synthetic market (trading days).
- `number_of_markets`: The number of synthetic markets.
- `seed`: The seed of the run. Market `k` uses the seed `seed + k`.
- `Δt`: One trading day (yr).

### Returns

- A `NamedTuple` with the fields of `market_statistics`, each a list with one value per synthetic market.
"""
function synthetic_statistics(generator::NamedTuple, days::Int, number_of_markets::Int, seed::Int,
    Δt::Float64)::NamedTuple

    # Draw each market and keep its statistics -
    same_sector = Float64[];
    corr_RE_Util = Float64[];
    vol_SPY = Float64[];
    corr_TLT_SPY = Float64[];
    for k ∈ 1:number_of_markets
        G = synthetic_growth(generator, days, seed + k);
        statistics = market_statistics(G, generator.tickers, generator.sector, Δt);
        push!(same_sector, statistics.same_sector);
        push!(corr_RE_Util, statistics.corr_RE_Util);
        push!(vol_SPY, statistics.vol_SPY);
        push!(corr_TLT_SPY, statistics.corr_TLT_SPY);
    end
    return (same_sector = same_sector, corr_RE_Util = corr_RE_Util, vol_SPY = vol_SPY, corr_TLT_SPY = corr_TLT_SPY);
end
