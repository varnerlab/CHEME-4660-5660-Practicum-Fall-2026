# Pick the tickers of the example funds A and B in config/funds.toml. Instructor only.
#
# Run from the practicum folder after pull_prices.jl:
#
#   julia --project=. --startup-file=no instructor/universe/example_funds.jl
#
# The rule of fund B (minimum variance, cash-secured puts, TLT 0.40):
#   1. The R² of each stock against SPY over the fit window, 2016-01-04 to 2024-12-31: the R² of the least squares
#      regression of the growth rate of the stock on the growth rate of SPY, on the days of the fit window on which the
#      stock has two closes in a row (the sample fit_estimates.jl uses). R² is the square of the correlation of the two
#      growth rates on that sample, so a stock listed after 2016 is measured on its own days.
#   2. The stock with the highest R² in each sector.
#   3. The 10 sectors whose best stock has the highest R²: the 10 tickers of the equity sleeve, one per sector.
#   4. The option tickers: the two of those 10 stocks with the lowest close on the last day of the fit window, so that
#      a put on each stock fits the collateral of the option sleeve.
# The rule of fund A's option tickers (utility basket, covered calls bought as a buy-write, SGOV 0.40):
#   5. The two stocks, from different sectors, with the highest R² (as in step 1) among the stocks that closed under
#      USD 80 on the last day of the data, so that the option sleeve's budget of USD 10,000 per ticker buys at least
#      one lot of 100 shares.
# The script prints the tables that the comments of config/funds.toml record.
using Printf, DataFrames, Statistics;

include(joinpath(@__DIR__, "..", "..", "Include.jl"));

universe = load_universe(joinpath(_ROOT, "data", "universe.csv"));
prices = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
Δt = _SETTINGS.Δt;

# The days of the fit window, and the growth rate of SPY on each of them -
rows = findall((prices.dates .>= _SETTINGS.fit_start) .& (prices.dates .<= _SETTINGS.fit_stop));
spy_close = prices.close[rows, findfirst(==("SPY"), prices.tickers)];
g_m = log.(spy_close[2:end] ./ spy_close[1:end - 1]) ./ Δt;

# The R² of each stock, and the stock with the highest R² in each sector -
best_ticker = Dict{String,String}();
best_r2 = Dict{String,Float64}();
r2_of = Dict{String,Float64}();
sector_of = Dict{String,String}();
for j ∈ 1:length(prices.tickers)
    row = universe_row(universe, prices.tickers[j]);
    if row == 0 || universe.kind[row] != "stock"
        continue;
    end
    closes = prices.close[rows, j];
    x = Float64[];
    y = Float64[];
    for t ∈ 2:length(closes)
        if isfinite(closes[t]) && isfinite(closes[t - 1])
            push!(x, g_m[t - 1]);
            push!(y, log(closes[t] / closes[t - 1]) / Δt);
        end
    end
    r2 = cor(x, y)^2;
    sector = universe.sector[row];
    r2_of[prices.tickers[j]] = r2;
    sector_of[prices.tickers[j]] = sector;
    if !haskey(best_r2, sector) || r2 > best_r2[sector]
        best_r2[sector] = r2;
        best_ticker[sector] = prices.tickers[j];
    end
end

# The sectors from the highest best R² to the lowest -
sectors = collect(keys(best_r2));
order = sortperm([best_r2[s] for s ∈ sectors]; rev = true);

# The close of each best stock on the last trading day of the fit window -
last_row = 0;
for t ∈ 1:length(prices.dates)
    if prices.dates[t] <= _SETTINGS.fit_stop
        global last_row = t;
    end
end
close_of = Dict{String,Float64}();
for j ∈ 1:length(prices.tickers)
    close_of[prices.tickers[j]] = prices.close[last_row, j];
end

# Print every sector, and mark the 10 that fund B keeps -
println("Fund B: the stock with the highest R² against SPY in each sector, $(_SETTINGS.fit_start) to $(_SETTINGS.fit_stop).");
println(@sprintf("%-4s %-24s %-7s %7s %12s", "rank", "sector", "ticker", "R²", "close $(prices.dates[last_row])"));
chosen = String[];
for k ∈ 1:length(order)
    s = sectors[order[k]];
    ticker = best_ticker[s];
    mark = "";
    if k <= 10
        push!(chosen, ticker);
    else
        mark = "  (not kept)";
    end
    println(@sprintf("%-4d %-24s %-7s %7.4f %12.2f", k, s, ticker, best_r2[s], close_of[ticker]) * mark);
end

# The two kept stocks with the lowest close are the option tickers -
closes = [close_of[t] for t ∈ chosen];
cheapest = chosen[sortperm(closes)[1:2]];
println();
println("tickers = [" * join(["\"$(t)\"" for t ∈ chosen], ", ") * "]");
println("option_tickers = [" * join(["\"$(t)\"" for t ∈ cheapest], ", ") * "]");

# Fund A: the stocks from the highest R² to the lowest, and the first two from different sectors that closed under
# USD 80 on the last day of the data -
last_day = length(prices.dates);
ranked = collect(keys(r2_of));
ranked = ranked[sortperm([r2_of[t] for t ∈ ranked]; rev = true)];
picked = String[];
for k ∈ 1:length(ranked)
    ticker = ranked[k];
    close = prices.close[last_day, findfirst(==(ticker), prices.tickers)];
    if length(picked) < 2 && isfinite(close) && close < 80.0 && !(sector_of[ticker] in [sector_of[t] for t ∈ picked])
        push!(picked, ticker);
        println(@sprintf("Fund A option ticker %d: %-6s R² %.4f  %-24s close %s %.2f", length(picked), ticker,
            r2_of[ticker], sector_of[ticker], prices.dates[last_day], close));
    end
end
println("option_tickers = [" * join(["\"$(t)\"" for t ∈ picked], ", ") * "]");
