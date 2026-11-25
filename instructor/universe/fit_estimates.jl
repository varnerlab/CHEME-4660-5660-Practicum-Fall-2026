# Fit the fixed estimates of every ticker on 2016-01-04 to 2024-12-31. Instructor only.
#
# Run from the practicum folder after pull_prices.jl:
#
#   julia --project=. --startup-file=no instructor/universe/fit_estimates.jl
#
# For each ticker, the script regresses the growth rate of the ticker on the growth rate of SPY by least squares, on
# the days of the fit window on which the ticker has two closes in a row. The growth rate is g = (1/Δt) ln(S(t+Δt)/S(t))
# in 1/yr. The fit gives α (1/yr), β, and σ_ε (1/yr), the standard deviation of the residuals (the sum of squared
# residuals divided by the number of days, the convention the running estimates of src/Estimates.jl invert).
# One extra row, ticker = "_market", packs the SPY statistics the fund needs:
#   α = mean of the SPY growth rate, β = variance of the SPY growth rate, σ_ε = G, the gain of the market-state signal.
using Statistics, DataFrames, CSV, Dates;

include(joinpath(@__DIR__, "..", "..", "Include.jl"));

# The exponential moving average with the given span, seeded at the first price. Port of ema_series (course package) -
function ema_series(prices::Vector{Float64}, span::Int)::Vector{Float64}
    a = 2.0 / (span + 1.0);
    e = zeros(length(prices));
    e[1] = prices[1];
    for t ∈ 2:length(prices)
        e[t] = a * prices[t] + (1.0 - a) * e[t - 1];
    end
    return e;
end

# The gain G of the market-state signal. Port of xi_gain (course package, src/mpc/MarketInputs.jl) -
function xi_gain(spy_close::Vector{Float64}; short::Int = 21, long::Int = 63, q::Float64 = 0.99)::Float64
    t₀ = short + long;
    s = ema_series(spy_close, short);
    l = ema_series(spy_close, long);
    return 1.0 / quantile(abs.(s[t₀:end] ./ l[t₀:end] .- 1.0), q);
end

p = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
Δt = _SETTINGS.Δt;

# The days of the fit window -
in_window = (p.dates .>= _SETTINGS.fit_start) .& (p.dates .<= _SETTINGS.fit_stop);
rows = findall(in_window);
spy_column = findfirst(==("SPY"), p.tickers);
spy_close = p.close[rows, spy_column];
g_m = log.(spy_close[2:end] ./ spy_close[1:end - 1]) ./ Δt;

# Regress each ticker -
tickers = String[];
alphas = Float64[];
betas = Float64[];
sigmas = Float64[];
for j ∈ 1:length(p.tickers)
    closes = p.close[rows, j];
    x = Float64[];
    y = Float64[];
    for t ∈ 2:length(closes)
        if isfinite(closes[t]) && isfinite(closes[t - 1])
            push!(x, g_m[t - 1]);
            push!(y, log(closes[t] / closes[t - 1]) / Δt);
        end
    end
    if length(x) < 60
        error("Ticker $(p.tickers[j]) has only $(length(x)) growth rates in the fit window.");
    end
    β = cov(x, y) / var(x);
    α = mean(y) - β * mean(x);
    residuals = y .- α .- β .* x;
    σ_ε = sqrt(sum(residuals .^ 2) / length(x));
    push!(tickers, p.tickers[j]);
    push!(alphas, α);
    push!(betas, β);
    push!(sigmas, σ_ε);
end

# The _market row: the mean and the variance of the SPY growth rate, and the gain G -
push!(tickers, "_market");
push!(alphas, mean(g_m));
push!(betas, var(g_m));
push!(sigmas, xi_gain(spy_close));

estimates = DataFrame(ticker = tickers, α = alphas, β = betas, σ_ε = sigmas);
open(joinpath(_ROOT, "data", "estimates.csv"), "w") do io
    println(io, "# The fixed estimates: single-index model g_i = α_i + β_i g_m + ε_i, fit by least squares on 2016-01-04 to 2024-12-31, with SPY as the market.");
    println(io, "# g = (1/Δt) ln(S(t+Δt)/S(t)) in 1/yr, Δt = 1/252. α is in 1/yr, β is dimensionless, σ_ε is the standard deviation of the residuals in 1/yr.");
    println(io, "# The row _market is not a ticker. α holds the mean of the SPY growth rate (1/yr), β holds its variance (1/yr^2),");
    println(io, "# and σ_ε holds G, the gain of the market-state signal (xi_gain with short = 21, long = 63, q = 0.99, on the SPY closes of the fit window).");
    CSV.write(io, estimates; append = true, writeheader = true);
end
println("Wrote $(nrow(estimates)) rows.");
