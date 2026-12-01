# Helpers shared by the instructor tests. runtests.jl includes this file before the test files. The name does
# not start with test_, so runtests.jl does not run this file as a test file.

"""
    test_view(tickers::Vector{String}, closes::Vector{Float64}; date::Date = Date(2026, 12, 1)) -> MarketView

Build a market view for a test: today's closing prices for the given tickers, and neutral values everywhere else.

### Arguments

- `tickers`: The tickers of the view.
- `closes`: Today's closing price of each ticker (USD per share), in the order of `tickers`.
- `date`: Today's date.

### Returns

- A `MarketView` whose history repeats `closes` for 64 days, so the volatility of every ticker is the floor `vol_floor`. The T-bill rate is `0.04`, every sector is `"Test"`, the list of expirations is empty, and α, β, σ_ε, g̃_M, and ξ are zero.

### Method

Fill a 64 × n panel with the closes, and pass a view of the panel (not a copy) as the history, as the engine does.

### Course references

None. This function builds test data and uses no method from the lectures.
"""
function test_view(tickers::Vector{String}, closes::Vector{Float64}; date::Date = Date(2026, 12, 1))::MarketView

    # Repeat today's closes for 64 days, one more than the volatility window -
    number_of_tickers = length(tickers);
    number_of_days = 64;
    panel = zeros(number_of_days, number_of_tickers);
    for t ∈ 1:number_of_days
        for k ∈ 1:number_of_tickers
            panel[t, k] = closes[k];
        end
    end

    # The history is a view of the panel, as in the engine -
    history = view(panel, 1:number_of_days, 1:number_of_tickers);

    # Neutral values for the rest of the view -
    return MarketView(date, copy(tickers), copy(closes), history, fill("Test", number_of_tickers), 0.04, Date[],
        zeros(number_of_tickers), zeros(number_of_tickers), zeros(number_of_tickers), 0.0, 0.0);
end

"""
    load_track_file(path::String) -> Module

Load one track file (a starter or a reference) into a fresh anonymous module, so that the starters do not replace
the definitions of the references.

### Arguments

- `path`: The path of the track file.

### Returns

- A new module that holds the functions of the file.

### Method

`Module()` makes an empty module with the Base names, and `Base.include` runs the file inside it.

### Course references

None. This function loads test data and uses no method from the lectures.
"""
function load_track_file(path::String)::Module
    sandbox = Module();
    Base.include(sandbox, path);
    return sandbox;
end
