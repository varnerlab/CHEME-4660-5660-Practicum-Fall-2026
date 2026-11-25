# The model price versus the market mid of near-the-money 30-day options, for each ticker of the course options
# archive in the window that window_start and window_stop set below. Instructor only. The script writes
# data/model-vs-market.csv, which the fund report reads (src/Report.jl).
#
# Run from the practicum folder:
#
#   julia --project=. --startup-file=no instructor/universe/model_vs_market.jl
#
# The archive is the end-of-day options archive of the course package (MyOptionsEODDataSet and
# MyOptionsEODUnderlyingDataSet). The practicum already depends on the course package for option pricing, and the
# pinned version holds these two loaders, so the script calls them and adds no dependency. The first call downloads
# the archive (about 112 MB) into the Julia depot; later calls reuse that copy.
#
# The rule, for each session of each ticker:
#   1. The expiration is the one nearest 30 calendar days after the session, and it must be 27 to 33 days out.
#   2. The contracts are the calls and puts of that expiration with a strike within 5% of the session's close and a
#      bid above zero, so that the mid is a real two-sided quote.
#   3. The model price is the plan's rule, option_value in src/Pricing.jl: Black-Scholes for a call and the
#      Leisen-Reimer tree for an American put. S is the archive's close of the session (the real share price, because
#      the strikes are real strikes; the stored total-return closes sit up to 2% below it before a dividend). T is the
#      calendar days to expiration divided by 365. σ is path_volatility of the stored closes up to and including the
#      session: the trailing 63-day realized volatility, never below 0.10. r is the 3-month T-bill rate of the session.
#   4. The gap of a contract is 100 (model − mid) / mid, in percent of the mid. A negative gap means the model price
#      sits below the market.
# The file holds one row for each ticker and kind: the median gap over the contract quotes, the number of contract
# quotes (one quote is the bid and the ask of one contract on one session), and the first and the last session with a
# quote. The header lines take the ticker count and the sessions from the archive, and the rule from the variables
# below.
using Statistics, DataFrames, CSV, Dates, Printf;

include(joinpath(@__DIR__, "..", "..", "Include.jl"));

# The archive window, the target days to expiration, the largest distance from the target, and the largest distance
# of a strike from the close -
window_start = Date(2026, 4, 13);
window_stop = Date(2026, 11, 6);
target_days = 30;
largest_day_gap = 3;
largest_moneyness = 0.05;

# The stored prices and the T-bill rates -
prices = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
tbill = load_tbill(joinpath(_ROOT, "data", "tbill.csv"));

# The tickers of the archive, in alphabetical order -
sessions = MyOptionsEODUnderlyingDataSet(from = window_start, to = window_stop);
archive_tickers = sort(unique(sessions.ticker));
println("The archive holds $(length(archive_tickers)) tickers.");

rows = DataFrame(ticker = String[], kind = String[], median_gap_pct = Float64[], contracts = Int[],
    first_session = Date[], last_session = Date[]);
for i ∈ 1:length(archive_tickers)
    ticker = archive_tickers[i];

    # The column of the ticker in the stored prices -
    column = 0;
    for j ∈ 1:length(prices.tickers)
        if prices.tickers[j] == ticker
            column = j;
        end
    end
    if column == 0
        error("The stored prices have no ticker $(ticker).");
    end

    # The sessions and the contracts of the ticker -
    ticker_sessions = sessions[sessions.ticker .== ticker, :];
    chain = MyOptionsEODDataSet(ticker = ticker, from = window_start, to = window_stop);

    call_gaps = Float64[];
    put_gaps = Float64[];
    call_dates = Date[];
    put_dates = Date[];
    for k ∈ 1:nrow(ticker_sessions)
        date = ticker_sessions.date[k];
        S = Float64(ticker_sessions.close[k]);

        # The stored closes up to and including the session, and the volatility of the path -
        last_row = 0;
        for t ∈ 1:length(prices.dates)
            if prices.dates[t] == date
                last_row = t;
            end
        end
        if last_row == 0
            error("The stored prices have no day $(date).");
        end
        σ = path_volatility(prices.close[1:last_row, column], _SETTINGS);
        r = tbill_rate(tbill, date);

        # The contracts of the session -
        day = chain[chain.date .== date, :];
        if nrow(day) == 0
            continue;
        end

        # The expiration nearest 30 calendar days out. A tie keeps the earlier expiration -
        best_days = -1;
        for c ∈ 1:nrow(day)
            if best_days < 0 || abs(day.dte[c] - target_days) < abs(best_days - target_days)
                best_days = day.dte[c];
            elseif abs(day.dte[c] - target_days) == abs(best_days - target_days) && day.dte[c] < best_days
                best_days = day.dte[c];
            end
        end
        if abs(best_days - target_days) > largest_day_gap
            continue;
        end

        # The gap of each near-the-money contract of that expiration with a bid above zero -
        for c ∈ 1:nrow(day)
            if day.dte[c] != best_days
                continue;
            end
            K = Float64(day.strike[c]);
            if abs(K / S - 1.0) > largest_moneyness || !(day.bid[c] > 0.0)
                continue;
            end
            mid = Float64(day.mid[c]);
            kind = Symbol(day.type[c]);
            model = option_value(kind, S, K, best_days / 365.0, σ, r, _SETTINGS);
            gap = 100.0 * (model - mid) / mid;
            if kind == :call
                push!(call_gaps, gap);
                push!(call_dates, date);
            else
                push!(put_gaps, gap);
                push!(put_dates, date);
            end
        end
    end

    # One row for the calls and one for the puts -
    push!(rows, (ticker, "call", round(median(call_gaps); digits = 2), length(call_gaps), minimum(call_dates),
        maximum(call_dates)));
    push!(rows, (ticker, "put", round(median(put_gaps); digits = 2), length(put_gaps), minimum(put_dates),
        maximum(put_dates)));
    println(ticker, ": calls ", round(median(call_gaps); digits = 2), "% (", length(call_gaps), "), puts ",
        round(median(put_gaps); digits = 2), "% (", length(put_gaps), ")");
end

# Write the file with its header lines -
io = open(joinpath(_ROOT, "data", "model-vs-market.csv"), "w");
archive_start = minimum(sessions.date);
archive_stop = maximum(sessions.date);
println(io, "# The model price versus the market mid of near-the-money $(target_days)-day options, on the $(length(archive_tickers)) tickers of the course options archive, $(archive_start) to $(archive_stop).");
println(io, "# Each session takes the expiration nearest $(target_days) calendar days out ($(target_days - largest_day_gap) to $(target_days + largest_day_gap) days) and its calls and puts with a strike within $(round(Int, 100 * largest_moneyness))% of the close and a bid above zero.");
println(io, "# The model price is option_value (src/Pricing.jl) with the archive close, T = days/365, the trailing $(_SETTINGS.vol_window)-day realized volatility of the stored closes (at least $(@sprintf("%.2f", _SETTINGS.vol_floor))), and the 3-month T-bill rate.");
println(io, "# median_gap_pct is the median of 100 (model - mid) / mid over the contract quotes (percent of the mid); a negative gap means the model price sits below the market. contracts counts the contract quotes: one quote is the bid and the ask of one contract on one session. first_session and last_session are the first and the last session with a quote.");
println(io, "# Built by instructor/universe/model_vs_market.jl.");
CSV.write(io, rows; append = true, writeheader = true);
close(io);
println("Wrote $(nrow(rows)) rows to data/model-vs-market.csv.");
