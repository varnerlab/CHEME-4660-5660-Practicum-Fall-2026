# Verify the Expert decision on the first market view. Both funds also run the full backtest and a quick stress test.
#
# Functions in this file:
#   check_expert_orders   runs decide for each fund on the first market view and checks the orders
#
# Names: book is a fresh paper-sized portfolio, and state holds the decision's saved values.
# Julia notes: Dict{String,Any}() creates an empty table with text keys.

"""
    check_expert_orders(funds, settings)

### Arguments

- `funds`: The checked fund settings from `load_funds`.
- `settings`: The settings from `config/defaults.toml`.

### Returns

True when each decision returns a vector of valid orders.

### Method

Build a real market view and a fresh book. Run and validate each decision.

### Course references

Portfolio orders and trading constraints.
"""
function check_expert_orders(funds::NamedTuple, settings::NamedTuple)::Bool
    # Choose the first stored trading day of the backtest -
    data = load_market_data();
    start = data.prices.dates[searchsortedfirst(data.prices.dates, settings.backtest_start)];
    view = only(real_views(data.prices, data.universe, data.estimates, data.tbill, settings;
        start = start, stop = start, estimates_mode = "fixed"));

    # Each decision sees a fresh book and state -
    for k ∈ 1:length(funds.funds)
        fund = funds.funds[k];
        book = new_book(settings.start_capital);
        orders = decide(view, deepcopy(book), deepcopy(fund.expert_settings), Dict{String,Any}());
        if !(orders isa Vector{Order})
            throw(ArgumentError("$(fund.name) must return Vector{Order} from decide."));
        end
        notes = String[];
        accepted = check_orders(orders, view, book, fund, settings; notes = notes);
        if length(accepted) != length(orders)
            throw(ArgumentError("$(fund.name): $(join(notes, " "))"));
        end
    end
    return true;
end
