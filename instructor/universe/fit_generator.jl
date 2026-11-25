# Fit the synthetic-market generator of the stress test on 2016-01-04 to 2024-12-31. Instructor only.
#
# Run from the practicum folder after pull_prices.jl:
#
#   julia --project=. --startup-file=no instructor/universe/fit_generator.jl
#
# The script follows the fitting algorithm of the general factor model with no economic factors: the market (SPY)
# and the 11 GICS sector factors. The panel is ragged, because some tickers list after 2016-01-04, so each fit
# of a ticker uses only the days on which the ticker has a growth rate (its own days):
#   1. Market loadings: regress the growth rate of each ticker on [1, g_m] over its own days. The residual is ε_i.
#   2. Sector factors: f_s(t) is the mean of ε_i(t) over the stocks of sector s that have a growth rate on day t.
#      Only stocks define the sector factors; ETFs do not.
#   3. Sector loadings: regress ε_i on all 11 sector factors over its own days, for stocks and ETFs alike.
#      The residual is the own part u_i.
#   4. The Cholesky step: Y = [g_m, F] on every day of the window, μ = the column averages of Y, cov(Y) = L Lᵀ,
#      and Z = (Y - 1μᵀ)(L⁻¹)ᵀ. The columns of Z are uncorrelated, with variance 1.
#   5. One jump hidden Markov model for each column of Z and for the own part of each ticker. Only the market model
#      (column 1 of Z) is tuned, with the grid of the SPY tuning example, 400 paths per pair, and seed 5660. Every
#      other model uses the tuned ϵ and λ of the market model. Every model has 100 states and ν = 5.0, as in PS6.
# SPY is the market, so its growth rate is g_m itself: α = 0, β = 1, no sector loadings, and no own part.
# SGOV is left out, because the stress test grows SGOV and USDG at the T-bill rate. USDG has no prices.
#
# The script writes data/generator.jld2, which load_generator in src/Generator.jl reads. The file holds the series
# that the models are fit to (Z and the own parts U) and the settings, not the models: load_generator fits the models
# again with fit_jump_model, which draws no random numbers. The script checks that the models load_generator fits
# equal the models fit here, field by field. Then it draws 10 synthetic markets of 504 days and writes the check
# table to instructor/universe/GENERATOR-CHECK.md. The check paths use the stock intercept pull and beta drift
# applied by load_generator. The supplied k_beta values in data/beta-drift.csv come from the course calibration
# table L14a-Synthetic-Drift-Settings.csv (source SHA-1 69364703c6ca3fbe26a94939b0717ccd55d948ea).
using Statistics, LinearAlgebra, Dates, JLD2, Printf;
import JumpHMM;

include(joinpath(@__DIR__, "..", "..", "Include.jl"));
include(joinpath(@__DIR__, "GeneratorChecks.jl"));

# The settings of the jump hidden Markov models: 100 states and ν = 5.0 (PS6), and the tuning grid of the SPY
# tuning example (6 values of ϵ and 6 values of λ). The tuning simulates 400 paths per pair to lower the noise of
# the score. The tuned ϵ is the same on other seeds, but λ moves between 40 and 160, because at ϵ = 1e-4 the score
# changes little with λ -
number_of_states = 100;
degrees_of_freedom = 5.0;
ϵ_range = range(1e-4, 5e-3, length = 6);
λ_range = range(10.0, 160.0, length = 6);
tuning_paths = 400;
seed = _SETTINGS.seed;
Δt = _SETTINGS.Δt;

# The check draws 10 synthetic markets of 504 trading days -
check_days = 504;
check_markets = 10;

fit_started = time();
prices = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
universe = load_universe(joinpath(_ROOT, "data", "universe.csv"));

# The rows of the fit window. The growth rate of day t runs from row t to row t + 1, so the window has one growth
# rate fewer than closes -
rows = Int[];
for t ∈ 1:length(prices.dates)
    if prices.dates[t] >= _SETTINGS.fit_start && prices.dates[t] <= _SETTINGS.fit_stop
        push!(rows, t);
    end
end
number_of_days = length(rows) - 1;

# The tickers of the generator: every ticker of the prices file except SGOV, in the order of the file -
tickers = String[];
sector = String[];
kind = String[];
columns = Int[];
for j ∈ 1:length(prices.tickers)
    ticker = prices.tickers[j];
    if ticker == "SGOV"
        continue;
    end
    row = findfirst(==(ticker), universe.ticker);
    push!(tickers, ticker);
    push!(sector, universe.sector[row]);
    push!(kind, universe.kind[row]);
    push!(columns, j);
end
number_of_tickers = length(tickers);

# The 11 GICS sectors of the stocks, in alphabetical order. This is the order of the rows of Δ and of the columns of F -
sector_names = sort(unique(sector[kind .== "stock"]));
if length(sector_names) != 11
    error("The stocks must cover the 11 GICS sectors, not $(length(sector_names)).");
end
number_of_sectors = length(sector_names);

# The growth rates G, days × tickers, g = (1/Δt) ln(S(t+Δt)/S(t)). A day without two closes in a row stays NaN -
G = fill(NaN, number_of_days, number_of_tickers);
for i ∈ 1:number_of_tickers
    for t ∈ 1:number_of_days
        S_today = prices.close[rows[t], columns[i]];
        S_next = prices.close[rows[t + 1], columns[i]];
        if isfinite(S_today) && isfinite(S_next)
            G[t, i] = log(S_next / S_today) / Δt;
        end
    end
end

# The market g_m is the growth rate of SPY, which must have a growth rate on every day of the window -
spy = findfirst(==("SPY"), tickers);
g_m = G[:, spy];
if !all(isfinite, g_m)
    error("SPY must have a growth rate on every day of the fit window.");
end

# The own days of each ticker: the days on which it has a growth rate. A ticker needs at least 252 of them -
own_days = Vector{Int}[];
for i ∈ 1:number_of_tickers
    days_of_ticker = Int[];
    for t ∈ 1:number_of_days
        if isfinite(G[t, i])
            push!(days_of_ticker, t);
        end
    end
    if length(days_of_ticker) < 252
        error("Ticker $(tickers[i]) has only $(length(days_of_ticker)) growth rates in the fit window.");
    end
    push!(own_days, days_of_ticker);
end

# Fitting step 1, for each ticker i: regress its growth rates on [1, g_m] over its own days. The fit gives α_i and
# β_i, and the residual ε_i goes in column i of E. SPY is the market itself: α = 0, β = 1, and no residual -
α = zeros(number_of_tickers);
β = zeros(number_of_tickers);
E = fill(NaN, number_of_days, number_of_tickers);
for i ∈ 1:number_of_tickers
    own = own_days[i];
    if i == spy
        α[i] = 0.0;
        β[i] = 1.0;
        E[own, i] .= 0.0;
        continue;
    end
    X = hcat(ones(length(own)), g_m[own]);
    y = G[own, i];
    θ = (transpose(X) * X) \ (transpose(X) * y);
    α[i] = θ[1];
    β[i] = θ[2];
    E[own, i] = y - X * θ;
end

# The stocks of each sector. Only stocks define the sector factors; ETFs do not -
members = Vector{Int}[];
for s ∈ 1:number_of_sectors
    stocks_of_sector = Int[];
    for i ∈ 1:number_of_tickers
        if kind[i] == "stock" && sector[i] == sector_names[s]
            push!(stocks_of_sector, i);
        end
    end
    push!(members, stocks_of_sector);
end

# Fitting step 2, for each day t and sector s: the sector factor f_s(t) is the mean residual of the stocks of
# sector s that have a growth rate on day t -
F = zeros(number_of_days, number_of_sectors);
for t ∈ 1:number_of_days
    for s ∈ 1:number_of_sectors
        total = 0.0;
        count_of_stocks = 0;
        for i ∈ members[s]
            if isfinite(E[t, i])
                total = total + E[t, i];
                count_of_stocks = count_of_stocks + 1;
            end
        end
        if count_of_stocks == 0
            error("Sector $(sector_names[s]) has no stock with a growth rate on day $(t).");
        end
        F[t, s] = total / count_of_stocks;
    end
end

# Fitting step 3, for each ticker i except SPY: regress ε_i on all 11 sector factors over its own days. The fit
# gives the sector loadings δ_i (column i of Δ), and the residual is the own part u_i. The generator file stores the
# own parts as the columns of U, with NaN on the days without a growth rate; the column of SPY stays all NaN -
Δ = zeros(number_of_sectors, number_of_tickers);
own_parts = Dict{String,Vector{Float64}}();
U = fill(NaN, number_of_days, number_of_tickers);
for i ∈ 1:number_of_tickers
    if i == spy
        continue;
    end
    own = own_days[i];
    F_own = F[own, :];
    ε = E[own, i];
    δ = (transpose(F_own) * F_own) \ (transpose(F_own) * ε);
    Δ[:, i] = δ;
    own_parts[tickers[i]] = ε - F_own * δ;
    U[own, i] = own_parts[tickers[i]];
end

# Fitting step 4, the Cholesky step: untangle the factor matrix Y = [g_m, F] into the uncorrelated columns of Z -
Y = hcat(g_m, F);
μ = vec(mean(Y, dims = 1));
Σ = Symmetric(cov(Y));
L = Matrix(cholesky(Σ).L);
Z = (Y .- transpose(μ)) / transpose(L);
if maximum(abs.(cov(Z) - I)) > 1e-8
    error("The columns of Z must be uncorrelated with variance 1.");
end

# Fitting step 5: tune the market model on column 1 of Z with the grid of the SPY tuning example and seed 5660. The
# untuned model has no jumps (ϵ = 0, λ = 1, the JumpHMM defaults) -
untuned = fit_jump_model(Z[:, 1], number_of_states, degrees_of_freedom, 0.0, 1.0, Δt);
market_model = JumpHMM.tune(untuned, Z[:, 1]; ϵ_range = ϵ_range, λ_range = λ_range,
    number_of_paths = tuning_paths, seed = seed);
ϵ = market_model.ϵ;
λ = market_model.λ;

# One model for each sector column of Z, with the tuned ϵ and λ of the market model -
factor_models = JumpHMM.MyJumpHiddenMarkovModel[];
for s ∈ 1:number_of_sectors
    push!(factor_models, fit_jump_model(Z[:, 1 + s], number_of_states, degrees_of_freedom, ϵ, λ, Δt));
end

# One model for the own part of each ticker except SPY, with the same ϵ and λ -
own_models = Dict{String,JumpHMM.MyJumpHiddenMarkovModel}();
for i ∈ 1:number_of_tickers
    if i == spy
        continue;
    end
    own_models[tickers[i]] = fit_jump_model(own_parts[tickers[i]], number_of_states, degrees_of_freedom, ϵ, λ, Δt);
end

# The own part of each ticker is drawn with scale 1: the fit of step 3 makes it uncorrelated with every factor -
ψ = ones(number_of_tickers);

# The synthetic paths start from the last close of the stored prices -
start_date = prices.dates[end];
start_close = prices.close[end, columns];
if !all(isfinite, start_close)
    error("Every ticker of the generator must have a close on $(start_date).");
end

# Write the generator file: the fit, the series of the models, and the settings of the models -
generator_path = joinpath(_ROOT, "data", "generator.jld2");
file = jldopen(generator_path, "w");
file["tickers"] = tickers;
file["sector"] = sector;
file["sector_names"] = sector_names;
file["α"] = α;
file["β"] = β;
file["Δ"] = Δ;
file["ψ"] = ψ;
file["μ"] = μ;
file["chol_L"] = L;
file["Z"] = Z;
file["U"] = U;
file["number_of_states"] = number_of_states;
file["ν"] = degrees_of_freedom;
file["ϵ"] = ϵ;
file["λ"] = λ;
file["Δt"] = Δt;
file["start_close"] = start_close;
file["start_date"] = start_date;
file["fit_start"] = prices.dates[rows[1]];
file["fit_stop"] = prices.dates[rows[end]];
close(file);
fit_seconds = time() - fit_started;
file_megabytes = filesize(generator_path) / 1e6;

# Check: read the file back. load_generator must fit the same models as this script, field by field. isequal also
# treats two NaN values, or the infinite outer edges of the states, as equal -
load_seconds = @elapsed generator = load_generator(generator_path);
fitted = vcat([market_model], factor_models);
loaded = vcat([generator.market_model], generator.factor_models);
for ticker ∈ keys(own_models)
    push!(fitted, own_models[ticker]);
    push!(loaded, generator.own_models[ticker]);
end
if sort(collect(keys(generator.own_models))) != sort(collect(keys(own_models)))
    error("load_generator must fit one own model for each ticker except SPY.");
end
for k ∈ 1:length(fitted)
    for name ∈ fieldnames(JumpHMM.MyJumpHiddenMarkovModel)
        if !isequal(getfield(fitted[k], name), getfield(loaded[k], name))
            error("The model that load_generator fits differs from the fitted model in the field $(name).");
        end
    end
end

# Measure the real market and 10 synthetic markets of 504 days -
real_market = real_statistics(prices, generator, _SETTINGS);
synthetic = synthetic_statistics(generator, check_days, check_markets, seed, Δt);

# For the note on the Cholesky step: the same generator with each factor drawn on its own. Each factor is scaled
# to variance 1, gets its own model, and is mixed back with its standard deviation alone. The market column is the
# same as column 1 of Z, so the market model stays -
σ = sqrt.(diag(Σ));
independent_models = JumpHMM.MyJumpHiddenMarkovModel[];
for s ∈ 1:number_of_sectors
    scaled = (Y[:, 1 + s] .- μ[1 + s]) ./ σ[1 + s];
    push!(independent_models, fit_jump_model(scaled, number_of_states, degrees_of_freedom, ϵ, λ, Δt));
end
independent = merge(generator, (chol_L = Matrix(Diagonal(σ)), factor_models = independent_models));
without_cholesky = synthetic_statistics(independent, check_days, check_markets, seed, Δt);
real_estate = findfirst(==("Real Estate"), sector_names);
utilities = findfirst(==("Utilities"), sector_names);
factor_correlation = cor(F[:, real_estate], F[:, utilities]);

# Write the check table -
labels = ["Average correlation of two stocks in the same sector",
    "Average correlation of a Real Estate stock and a Utilities stock",
    "Volatility of SPY (1/sqrt(yr))",
    "Correlation of TLT and SPY"];
real_values = [real_market.same_sector, real_market.corr_RE_Util, real_market.vol_SPY, real_market.corr_TLT_SPY];
synthetic_values = [synthetic.same_sector, synthetic.corr_RE_Util, synthetic.vol_SPY, synthetic.corr_TLT_SPY];
check_path = joinpath(@__DIR__, "GENERATOR-CHECK.md");
io = open(check_path, "w");
println(io, "# Generator check");
println(io);
println(io, "`instructor/universe/fit_generator.jl` writes this file. Each row compares the real growth rates of " *
    "$(_SETTINGS.fit_start) to $(_SETTINGS.fit_stop) with $(check_markets) synthetic markets of $(check_days) " *
    "trading days from `data/generator.jld2`, with the stock drift scales in `data/beta-drift.csv`. " *
    "Synthetic market k uses the seed `$(seed) + k`, as the stress test numbers its paths.");
println(io);
println(io, "| Statistic | Real, 2016–2024 | Synthetic, lowest | Synthetic, highest | Synthetic, mean |");
println(io, "|:--|--:|--:|--:|--:|");
for k ∈ 1:length(labels)
    synthetic_k = synthetic_values[k];
    println(io, @sprintf("| %s | %.3f | %.3f | %.3f | %.3f |", labels[k], real_values[k], minimum(synthetic_k),
        maximum(synthetic_k), mean(synthetic_k)));
end
println(io);
low_text = @sprintf("%.3f", minimum(without_cholesky.corr_RE_Util));
high_text = @sprintf("%.3f", maximum(without_cholesky.corr_RE_Util));
real_text = @sprintf("%.3f", real_market.corr_RE_Util);
println(io, "Without the Cholesky step, each sector factor is drawn on its own, and the average correlation of a Real " *
    "Estate stock and a Utilities stock falls to `$(low_text)` to `$(high_text)` over the same 10 seeds, against " *
    "`$(real_text)` in the real market.");
println(io);
println(io, "Fit: $(number_of_tickers) tickers ($(count(kind .== "stock")) stocks and $(count(kind .== "etf")) ETFs; " *
    "SGOV left out), at most $(number_of_days) growth rates per ticker. The tuned market model has ϵ = `$(ϵ)` " *
    "(chance per day that a jump episode starts) and λ = `$(λ)` (mean length of an episode, trading days). " *
    "Fit time $(round(Int, fit_seconds)) s, file size $(@sprintf("%.1f", file_megabytes)) MB, load time " *
    "$(@sprintf("%.1f", load_seconds)) s.");
close(io);

# Report -
println(@sprintf("Fit %d tickers on %d days in %.1f s; tuned ϵ = %g, λ = %g.", number_of_tickers, number_of_days,
    fit_seconds, ϵ, λ));
println(@sprintf("Wrote %s (%.1f MB); load time %.2f s.", generator_path, file_megabytes, load_seconds));
for k ∈ 1:length(labels)
    synthetic_k = synthetic_values[k];
    println(@sprintf("  %-66s real %.3f  synthetic %.3f to %.3f (mean %.3f)", labels[k], real_values[k],
        minimum(synthetic_k), maximum(synthetic_k), mean(synthetic_k)));
end
println(@sprintf("  Real Estate–Utilities without the Cholesky step: %.3f to %.3f (mean %.3f); factor correlation %.3f",
    minimum(without_cholesky.corr_RE_Util), maximum(without_cholesky.corr_RE_Util),
    mean(without_cholesky.corr_RE_Util), factor_correlation));
println("Wrote $(check_path).");
