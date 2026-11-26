# Pull the daily total-return bars (open, high, low, close, and volume), the universe table, and the T-bill series.
# Instructor only.
#
# Run from the practicum folder (about 10 minutes; it can be rerun to extend the pull to a later day):
#
#   COURSE_REPO=<folder of the course repository> ALPACA_CREDENTIALS=<path to the Alpaca credentials file> \
#       julia --project=. --startup-file=no instructor/universe/pull_prices.jl
#
# COURSE_REPO names the folder of the CHEME 5660 course repository, which holds the sector list and the stored T-bill
# series in code/src/data; the script stops when it is unset. Without ALPACA_CREDENTIALS the script reads
# ~/.alpaca/apidata.toml. The script stops when the path points inside the
# practicum folder. It reads market data and asset flags only: it places no orders and reads no account data.
# Set PULL_END=YYYY-MM-DD to end the pull on a given day. Without it, the pull ends on the last trading day whose close
# has posted (today, when it is a trading day and the time is after 4:30 PM ET).
#
# The steps:
#   1. read the ticker list (sp500-sectors.csv of the course repository) and add the 16 ETFs
#   2. find the end day
#   3. pull the bars in batches with feed = "sip" and adjustment = "all"; Alpaca returns META with the history of FB,
#      and uses BRK.B and BF.B for the two share classes, so no asof or renaming is needed
#   4. put every ticker on the days SPY traded; forward-fill a halt (the day repeats the previous close as its open,
#      high, low, and close, with zero volume); drop a ticker with more than 5 filled days or fewer than 504 days of
#      prices before 2025-01-01
#   5. read shortable and easy_to_borrow for each kept ticker
#   6. write data/prices.jld2, data/universe.csv, data/universe-dropped.csv, and data/tbill.csv. prices.jld2 holds
#      dates, tickers, and close as before, and open, high, low (USD/share), and volume (shares/day), each days ×
#      tickers and NaN where close is NaN. The four added arrays are compressed, so a reader of them loads CodecZlib
#      first; load_prices reads only dates, tickers, and close
using Alpaca, JLD2, CodecZlib, CSV, DataFrames, Dates, Downloads;

include(joinpath(@__DIR__, "..", "..", "Include.jl"));

# The course repository folder, from COURSE_REPO, holds the sector list and the stored T-bill series -
if !haskey(ENV, "COURSE_REPO")
    error("Set COURSE_REPO to the folder of the CHEME 5660 course repository, which holds code/src/data/sp500-sectors.csv.");
end
const COURSE_REPO = ENV["COURSE_REPO"];
const SECTOR_FILE = joinpath(COURSE_REPO, "code", "src", "data", "sp500-sectors.csv");
const DTB3_FILE = joinpath(COURSE_REPO, "code", "src", "data", "DTB3.csv");
const FRED_URL = "https://fred.stlouisfed.org/graph/fredgraph.csv?id=DTB3";
const ETFS = ["SPY", "QQQ", "IWM", "XLB", "XLC", "XLE", "XLF", "XLI", "XLK", "XLP", "XLRE", "XLU", "XLV", "XLY", "TLT", "SGOV"];
const FIRST_DAY = Date(2016, 1, 1);
const MIN_DAYS = 504;          # trading days of prices needed before 2025-01-01
const MAX_FILLED_DAYS = 5;     # a ticker with more forward-filled days is dropped
const BATCH_SIZE = 20;         # symbols in one request
const PAUSE = 0.4;             # seconds between two requests

# A symbol in the S&P 500 list that Alpaca lists under another symbol (the history is under the new symbol) -
const ALIASES = Dict("BK" => "BNY");   # Bank of New York Mellon renamed its ticker in 2026

# Alpaca's "all" adjustment does not join the series across these spin-offs and mergers (the one-day jump is an
# artifact of the adjustment, not a loss of wealth). DOW and SMCI had months without trades, on which Alpaca repeats
# the last close with zero volume. Bars before the restart day are set to NaN, so the ticker's history starts on that
# day.
# EXE: the old Chesapeake stock was cancelled in bankruptcy and the new stock listed on 2021-02-10 -
const RESTARTS = Dict(
    "RTX" => (Date(2020, 4, 3), "Raytheon merger with United Technologies and the Carrier and Otis spin-offs"),
    "APTV" => (Date(2017, 12, 5), "spin-off of Delphi Technologies"),
    "EQT" => (Date(2018, 11, 13), "spin-off of Equitrans Midstream"),
    "SW" => (Date(2016, 5, 16), "the adjusted series of the predecessor stock is scaled wrongly before this day"),
    "EXE" => (Date(2021, 2, 10), "the old Chesapeake stock was cancelled in bankruptcy and the new stock listed"),
    "DOW" => (Date(2019, 4, 2), "Dow Chemical stopped trading in the 2017 DowDuPont merger, and Dow Inc. listed"),
    "SMCI" => (Date(2020, 1, 14), "delisted from Nasdaq in August 2018, with no trades until it listed again"),
);

# The credentials path: the environment variable, or the default. It must be outside the practicum folder -
credentials_path = get(ENV, "ALPACA_CREDENTIALS", joinpath(homedir(), ".alpaca", "apidata.toml"));
if startswith(abspath(credentials_path), abspath(_ROOT))
    error("The credentials file is inside the practicum folder. Move it out of the folder.");
end
client = load_client(credentials_path);

# The current time in New York. Daylight time runs from the second Sunday of March to the first Sunday of November -
function new_york_now()::DateTime
    utc = Dates.now(Dates.UTC);
    year_now = year(utc);
    march_first = Date(year_now, 3, 1);
    dst_start = march_first + Day(mod(7 - dayofweek(march_first), 7)) + Day(7);
    november_first = Date(year_now, 11, 1);
    dst_stop = november_first + Day(mod(7 - dayofweek(november_first), 7));
    offset = Hour(-5);
    if Date(utc) >= dst_start && Date(utc) < dst_stop
        offset = Hour(-4);
    end
    return utc + offset;
end

# Step 1: the tickers -
sectors = CSV.read(SECTOR_FILE, DataFrame; types = Dict(:Symbol => String));
stock_tickers = String[];
stock_sector = Dict{String,String}();
for k ∈ 1:nrow(sectors)
    symbol = String(sectors.Symbol[k]);
    if haskey(ALIASES, symbol)
        symbol = ALIASES[symbol];
    end
    push!(stock_tickers, symbol);
    stock_sector[symbol] = String(sectors[k, "GICS Sector"]);
end
all_tickers = vcat(ETFS, stock_tickers);
println("Tickers requested: $(length(all_tickers)) ($(length(stock_tickers)) stocks, $(length(ETFS)) ETFs)");

# Step 2: the end day -
ny = new_york_now();
end_day = Date(ny);
if haskey(ENV, "PULL_END")
    end_day = Date(ENV["PULL_END"]);
else
    # before 4:30 PM ET today's close has not posted. Go back to the last trading day before today -
    close_posted = Time(ny) >= Time(16, 30);
    calendar = trading_days(Date(year(end_day) - 1, 1, 1), end_day);
    if !(close_posted && end_day in calendar)
        end_day = last(calendar[calendar .< end_day]);
    end
end
println("The pull ends on $(end_day).");

# Step 3: pull the bars in batches, following every page (api does that) -
# Each bar is (date, open, high, low, close, volume) -
bars_by_ticker = Dict{String,Vector{Tuple{Date,Float64,Float64,Float64,Float64,Float64}}}();
number_of_batches = ceil(Int, length(all_tickers) / BATCH_SIZE);
for b ∈ 1:number_of_batches
    first_index = (b - 1) * BATCH_SIZE + 1;
    last_index = min(b * BATCH_SIZE, length(all_tickers));
    batch = all_tickers[first_index:last_index];

    # Try a batch up to 4 times, with a longer pause after each failure -
    table = nothing;
    for attempt ∈ 1:4
        try
            model = MyStockBarsEndpointModel(symbols = batch, timeframe = "1Day", start = FIRST_DAY, finish = end_day,
                adjustment = "all", feed = "sip", limit = 10000);
            table = api(client, model);
            break;
        catch err
            println("Batch $(b) attempt $(attempt) failed: $(sprint(showerror, err))");
            sleep(5.0 * attempt);
        end
    end
    if table === nothing
        error("Batch $(b) failed four times.");
    end

    # Group the rows by symbol -
    for k ∈ 1:nrow(table)
        symbol = String(table.symbol[k]);
        if !haskey(bars_by_ticker, symbol)
            bars_by_ticker[symbol] = Tuple{Date,Float64,Float64,Float64,Float64,Float64}[];
        end
        push!(bars_by_ticker[symbol], (Date(table.timestamp[k]), Float64(table.open[k]), Float64(table.high[k]),
            Float64(table.low[k]), Float64(table.close[k]), Float64(table.volume[k])));
    end
    println("Batch $(b) of $(number_of_batches): $(nrow(table)) bars");
    sleep(PAUSE);
end

# A symbol that a batch left out gets one request of its own -
for ticker ∈ all_tickers
    if !haskey(bars_by_ticker, ticker)
        model = MyStockBarsEndpointModel(symbols = [ticker], timeframe = "1Day", start = FIRST_DAY, finish = end_day,
            adjustment = "all", feed = "sip", limit = 10000);
        table = api(client, model);
        println("Single request for $(ticker): $(nrow(table)) bars");
        if nrow(table) > 0
            bars_by_ticker[ticker] = Tuple{Date,Float64,Float64,Float64,Float64,Float64}[];
            for k ∈ 1:nrow(table)
                push!(bars_by_ticker[ticker], (Date(table.timestamp[k]), Float64(table.open[k]), Float64(table.high[k]),
                    Float64(table.low[k]), Float64(table.close[k]), Float64(table.volume[k])));
            end
        end
        sleep(PAUSE);
    end
end

# Step 4: the trading days are the days SPY has a bar -
spy_bars = bars_by_ticker["SPY"];
dates = sort([bar[1] for bar in spy_bars]);
number_of_days = length(dates);
day_index = Dict{Date,Int}();
for t ∈ 1:number_of_days
    day_index[dates[t]] = t;
end
println("Trading days: $(number_of_days), from $(first(dates)) to $(last(dates))");
cutoff_2025 = findlast(<(Date(2025, 1, 1)), dates);

kept = String[];
kept_close = Vector{Vector{Float64}}();
kept_open = Vector{Vector{Float64}}();
kept_high = Vector{Vector{Float64}}();
kept_low = Vector{Vector{Float64}}();
kept_volume = Vector{Vector{Float64}}();
kept_first = Date[];
kept_filled = Int[];
dropped = DataFrame(ticker = String[], reason = String[]);
for ticker ∈ all_tickers
    is_etf = ticker in ETFS;

    # A ticker with no bars is dropped -
    if !haskey(bars_by_ticker, ticker)
        push!(dropped, (ticker, "Alpaca returned no daily bars"));
        continue;
    end

    # Put the bars on the SPY days. A bar on a day SPY has no bar is ignored. series holds the closes -
    series = fill(NaN, number_of_days);
    open_series = fill(NaN, number_of_days);
    high_series = fill(NaN, number_of_days);
    low_series = fill(NaN, number_of_days);
    volume_series = fill(NaN, number_of_days);
    for bar ∈ bars_by_ticker[ticker]
        if haskey(day_index, bar[1])
            t = day_index[bar[1]];
            open_series[t] = bar[2];
            high_series[t] = bar[3];
            low_series[t] = bar[4];
            series[t] = bar[5];
            volume_series[t] = bar[6];
        end
    end
    if haskey(RESTARTS, ticker)
        for t ∈ 1:number_of_days
            if dates[t] < RESTARTS[ticker][1]
                series[t] = NaN;
                open_series[t] = NaN;
                high_series[t] = NaN;
                low_series[t] = NaN;
                volume_series[t] = NaN;
            end
        end
    end
    first_t = findfirst(isfinite, series);
    if first_t === nothing
        push!(dropped, (ticker, "no bar on a SPY trading day"));
        continue;
    end

    # A ticker whose last bar is before the end day stopped trading or changed its symbol -
    last_t = findlast(isfinite, series);
    if last_t < number_of_days
        push!(dropped, (ticker, "last price on $(dates[last_t]), before the end of the data (the stock stopped trading or changed its symbol)"));
        continue;
    end

    # Forward-fill each gap after the first bar, and count the filled days. A filled day repeats the previous close as
    # its open, high, low, and close, with zero volume -
    filled = 0;
    for t ∈ (first_t + 1):number_of_days
        if !isfinite(series[t])
            open_series[t] = series[t - 1];
            high_series[t] = series[t - 1];
            low_series[t] = series[t - 1];
            volume_series[t] = 0.0;
            series[t] = series[t - 1];
            filled = filled + 1;
        end
    end

    # The rules: no more than 5 filled days, and 504 days of prices before 2025-01-01 (stocks only) -
    if filled > MAX_FILLED_DAYS
        push!(dropped, (ticker, "$(filled) forward-filled days, more than $(MAX_FILLED_DAYS) (halts)"));
        continue;
    end
    days_before_2025 = cutoff_2025 - first_t + 1;
    if !is_etf && days_before_2025 < MIN_DAYS
        push!(dropped, (ticker, "first price on $(dates[first_t]); $(max(days_before_2025, 0)) trading days before 2025-01-01, fewer than $(MIN_DAYS)"));
        continue;
    end
    push!(kept, ticker);
    push!(kept_close, series);
    push!(kept_open, open_series);
    push!(kept_high, high_series);
    push!(kept_low, low_series);
    push!(kept_volume, volume_series);
    push!(kept_first, dates[first_t]);
    push!(kept_filled, filled);
end
println("Kept $(length(kept)) tickers, dropped $(nrow(dropped)).");

# Step 5: shortable and easy_to_borrow from the asset endpoint -
shortable = Bool[];
easy = Bool[];
for k ∈ 1:length(kept)
    flags = (false, false);
    for attempt ∈ 1:3
        try
            asset = api(client, MyAssetEndpointModel(symbol = kept[k]));
            s = asset.shortable[1];
            e = asset.easy_to_borrow[1];
            flags = (!ismissing(s) && s, !ismissing(e) && e);
            break;
        catch err
            println("Asset $(kept[k]) attempt $(attempt) failed: $(sprint(showerror, err))");
            sleep(2.0 * attempt);
        end
    end
    push!(shortable, flags[1]);
    push!(easy, flags[2]);
    sleep(0.1);
end

# Step 6: write the files. The ETFs come first, in the order of the ETF list -
order = vcat([findfirst(==(e), kept) for e in ETFS if e in kept], [k for k ∈ 1:length(kept) if !(kept[k] in ETFS)]);
tickers_out = kept[order];
close_out = zeros(number_of_days, length(order));
open_out = zeros(number_of_days, length(order));
high_out = zeros(number_of_days, length(order));
low_out = zeros(number_of_days, length(order));
volume_out = zeros(number_of_days, length(order));
for j ∈ 1:length(order)
    close_out[:, j] = kept_close[order[j]];
    open_out[:, j] = kept_open[order[j]];
    high_out[:, j] = kept_high[order[j]];
    low_out[:, j] = kept_low[order[j]];
    volume_out[:, j] = kept_volume[order[j]];
end

# The dates, the tickers, and the closes stay uncompressed, so that load_prices needs no codec. The other four
# arrays are compressed -
prices_file = jldopen(joinpath(_ROOT, "data", "prices.jld2"), "w");
write(prices_file, "dates", dates);
write(prices_file, "tickers", tickers_out);
write(prices_file, "close", close_out);
write(prices_file, "open", open_out; compress = ZlibCompressor());
write(prices_file, "high", high_out; compress = ZlibCompressor());
write(prices_file, "low", low_out; compress = ZlibCompressor());
write(prices_file, "volume", volume_out; compress = ZlibCompressor());
close(prices_file);

kinds = [t in ETFS ? "etf" : "stock" for t in tickers_out];
sector_out = [t in ETFS ? "ETF" : stock_sector[t] for t in tickers_out];
universe = DataFrame(ticker = tickers_out, kind = kinds, sector = sector_out, first_date = kept_first[order],
    shortable = shortable[order], easy_to_borrow = easy[order], filled_days = kept_filled[order]);
open(joinpath(_ROOT, "data", "universe.csv"), "w") do io
    println(io, "# The universe: the current S&P 500 with at least $(MIN_DAYS) trading days of prices before 2025-01-01, plus 16 ETFs.");
    println(io, "# Pull end date: $(last(dates)) (last trading day of the data). Pulled $(today()).");
    println(io, "# Prices: Alpaca daily bars, feed sip, adjustment all (total return). META carries the history of FB. BRK.B and BF.B use the Alpaca dotted symbols.");
    for ticker ∈ sort(collect(keys(RESTARTS)))
        if ticker in kept
            println(io, "# $(ticker) starts on $(RESTARTS[ticker][1]): $(RESTARTS[ticker][2]). The closes before that day are removed.");
        end
    end
    println(io, "# BK in the S&P 500 list is BNY on Alpaca (the Bank of New York Mellon ticker change); the table uses BNY.");
    println(io, "# shortable and easy_to_borrow are the Alpaca asset flags on the pull date. filled_days counts the days a halt repeated the previous close.");
    CSV.write(io, universe; append = true, writeheader = true);
end
open(joinpath(_ROOT, "data", "universe-dropped.csv"), "w") do io
    println(io, "# Tickers of the S&P 500 list (and the ETFs) that are not in the universe, with the reason. Instructor reference.");
    CSV.write(io, dropped; append = true, writeheader = true);
end

# The T-bill series: the course copy, extended to the pull date from the FRED public CSV -
tbill = CSV.read(DTB3_FILE, DataFrame; missingstring = ["", "."], types = Dict(:DTB3 => Union{Missing,Float64}));
rename!(tbill, :observation_date => :date);
fred_path = Downloads.download(FRED_URL);
fred = CSV.read(fred_path, DataFrame; missingstring = ["", "."], types = Dict(:DTB3 => Union{Missing,Float64}));
rename!(fred, names(fred)[1] => :date);
last_course = maximum(tbill.date);
extension = fred[fred.date .> last_course, :];
overlap = innerjoin(tbill, fred, on = :date, makeunique = true);
println("T-bill overlap rows: $(nrow(overlap)); differing: $(count(skipmissing(overlap.DTB3 .!= overlap.DTB3_1)))");
tbill = vcat(tbill, extension);
tbill = tbill[.!ismissing.(tbill.DTB3), :];
open(joinpath(_ROOT, "data", "tbill.csv"), "w") do io
    println(io, "# The 3-month T-bill rate, percent per year (FRED series DTB3). Course copy to $(last_course), extended from the FRED public CSV.");
    println(io, "# A day with no row is a day the bond market was closed. Use tbill_rate(table, date) for the latest rate on or before a date.");
    CSV.write(io, tbill; append = true, writeheader = true);
end
println("T-bill rows: $(nrow(tbill)), last $(maximum(tbill.date))");
println("Done.");
