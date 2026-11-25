# Checks on the pulled prices. Instructor only; the test loads this file without running the pull.
#
# unexplained_jumps(p) lists every ticker and day where the growth of the total-return price in one day is larger
# than 0.5 in absolute value of ln(S_t / S_{t-1}) (that is |g| > 0.5/Δt). A split that Alpaca did not adjust shows up
# as such a jump. A real event, such as an earnings crash or a takeover, is on the allowlist below with its reason.
using Dates;

# The largest one-day value of |ln(S_t / S_{t-1})| that needs no explanation -
const JUMP_LIMIT = 0.5;

# Real events: (ticker, day, reason). The day is the day of the closing price after the jump -
# Each row was checked against the unadjusted (raw) Alpaca closes: the raw close makes the same jump, so the jump is
# in the market data and not an error of the adjustment. Spin-offs and mergers that the adjustment does not join are
# not on this list; pull_prices.jl restarts those tickers after the event (see RESTARTS there) -
const JUMP_ALLOWLIST = Tuple{String,Date,String}[
    ("APA", Date(2020, 3, 9), "oil price collapse; raw close 20.70 to 9.55"),
    ("FANG", Date(2020, 3, 9), "oil price collapse; raw close 48.56 to 26.88"),
    ("OXY", Date(2020, 3, 9), "oil price collapse; raw close 26.86 to 12.51"),
    ("TRGP", Date(2020, 3, 9), "oil price collapse; raw close 27.86 to 13.12"),
    ("TRGP", Date(2020, 3, 18), "COVID-19 sell-off; raw close 7.21 to 4.11"),
    ("CVNA", Date(2022, 12, 7), "one-day fall of 43 percent in the raw close, 6.71 to 3.83"),
    ("CNC", Date(2025, 7, 2), "the company withdrew its guidance; raw close 56.65 to 33.78"),
    ("DXCM", Date(2024, 7, 26), "earnings miss and a guidance cut; raw close 107.85 to 64.00"),
    ("EPAM", Date(2022, 2, 28), "invasion of Ukraine; raw close 382.43 to 207.75"),
    ("FISV", Date(2025, 10, 29), "earnings and a guidance cut; raw close 126.17 to 70.60"),
    ("GL", Date(2024, 4, 11), "short-seller report; raw close 104.93 to 49.17"),
    # Moderna's August 19 announcement of the INTerpath-001 Phase 3 results -
    # https://www.modernatx.com/ir-insights-phase-3-intesmeran
    ("MRNA", Date(2026, 8, 19), "positive Phase 3 melanoma trial results; raw close 62.96 to 174.38"),
    ("PCG", Date(2019, 1, 14), "bankruptcy warning; raw close 17.59 to 8.38"),
    ("SMCI", Date(2020, 1, 14), "raw close is 15.65 for three days, then 27.00 when trading resumed"),
];

"""
    unexplained_jumps(p::NamedTuple) -> Vector{Tuple{String,Date}}

List the ticker and the day of each one-day jump that is not on the allowlist.

### Arguments

- `p`: The prices from `load_prices`, a `NamedTuple` `(dates, tickers, close)`.

### Returns

- A list of `(ticker, day)` pairs, ordered by ticker and then by day.
"""
function unexplained_jumps(p::NamedTuple)::Vector{Tuple{String,Date}}

    # Collect the pairs on the allowlist -
    allowed = Tuple{String,Date}[];
    for k ∈ 1:length(JUMP_ALLOWLIST)
        push!(allowed, (JUMP_ALLOWLIST[k][1], JUMP_ALLOWLIST[k][2]));
    end

    # Visit each ticker and each day with two finite closes in a row -
    found = Tuple{String,Date}[];
    for j ∈ 1:length(p.tickers)
        for t ∈ 2:length(p.dates)
            previous_close = p.close[t - 1, j];
            current_close = p.close[t, j];
            if isfinite(previous_close) && isfinite(current_close)
                if abs(log(current_close / previous_close)) > JUMP_LIMIT
                    pair = (p.tickers[j], p.dates[t]);
                    if !(pair in allowed)
                        push!(found, pair);
                    end
                end
            end
        end
    end
    return found;
end

"""
    flagged_jumps(p::NamedTuple) -> Vector{Tuple{String,Date,Float64,Float64,Float64}}

List every jump above the limit, allowlisted or not, with the closes around it, to review a new pull.

### Returns

- A list of `(ticker, day, previous close, close, ln(S_t / S_{t-1}))`.
"""
function flagged_jumps(p::NamedTuple)::Vector{Tuple{String,Date,Float64,Float64,Float64}}
    found = Tuple{String,Date,Float64,Float64,Float64}[];
    for j ∈ 1:length(p.tickers)
        for t ∈ 2:length(p.dates)
            previous_close = p.close[t - 1, j];
            current_close = p.close[t, j];
            if isfinite(previous_close) && isfinite(current_close)
                growth = log(current_close / previous_close);
                if abs(growth) > JUMP_LIMIT
                    push!(found, (p.tickers[j], p.dates[t], previous_close, current_close, growth));
                end
            end
        end
    end
    return found;
end
