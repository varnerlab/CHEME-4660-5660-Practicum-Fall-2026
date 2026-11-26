# Paper evidence checks. The checker reads the books.csv, fills.csv, and ticket files that run.jl paper writes.
#
# Functions in this file:
#   check_paper_files     finds books.csv and fills.csv in the paper log folder
#   check_paper_days      counts the distinct trading days in books.csv
#   check_paper_sleeves   finds a matched fill in each sleeve of the deployed fund
#   check_paper_value     reads the last fund value in books.csv
#
# Names used in this file:
#   dir     the paper log folder, logs/paper
#   books   the rows of books.csv, one for each run
#   fills   the rows of fills.csv, one for each order
#   tag     the tag of an order, prac-YYYYMMDD-NN, which run.jl paper writes into the ticket
#
# Julia notes: Set{Date}() stores each date once. ismissing checks a blank CSV field.

"""
Return whether both paper log files exist.

### Arguments

dir is the paper log folder.

### Returns

True when the check passes.

### Method

Look for both books.csv and fills.csv.

### Course references

None.
"""
function check_paper_files(dir::String)::Bool
    # Both log files must exist -
    return isfile(joinpath(dir, "books.csv")) && isfile(joinpath(dir, "fills.csv"));
end

"""
Return whether books.csv records runs on five distinct exchange trading days.

### Arguments

dir is the paper log folder.

### Returns

True when the check passes.

### Method

Collect unique dates from books.csv, then check those dates against the trading calendar.

### Course references

None.
"""
function check_paper_days(dir::String)::Bool
    # Check the dates against the same trading calendar used by the market views -
    books = read_log(joinpath(dir, "books.csv"));
    if nrow(books) == 0
        return false;
    end
    dates = Set{Date}();
    for k ∈ 1:nrow(books)
        if !ismissing(books.date[k])
            push!(dates, Date(books.date[k]));
        end
    end
    if isempty(dates)
        return false;
    end
    calendar = trading_days(minimum(dates), maximum(dates));
    return length(intersect(dates, calendar)) >= 5;
end

"""
Return whether the deployed fund has a matched fill in each of its three sleeves.

### Arguments

dir is the paper log folder. fund contains the deployed fund settings.

### Returns

True when the check passes. Stops with an error when a matched fill's tag is not an order of a ticket in `dir`.

### Method

Use the filled quantity and the match flag in fills.csv. Each matched fill carries the tag that `run.jl paper` wrote
into a ticket, `prac-YYYYMMDD-NN`. Match the symbol to the type of sleeve.

### Course references

None.
"""
function check_paper_sleeves(dir::String, fund::NamedTuple)::Bool
    # Read the fills and the tags of the ticket orders. run.jl paper tags each order prac-YYYYMMDD-NN -
    fills = read_log(joinpath(dir, "fills.csv"));
    ticket_tags = Set{String}(ticket_orders(dir).tag);
    equity = false;
    fixed_income = false;
    option = false;
    income_symbols = (fund.fixed_income,);
    if fund.design == "expert"
        income_symbols = ("SGOV", "TLT", "USDG");
    end
    universe = load_universe(joinpath(_ROOT, "data", "universe.csv"));
    for k ∈ 1:nrow(fills)
        # The fill must have reached Alpaca, match the ticket, and have a positive filled quantity -
        if fills.matched[k] !== true || ismissing(fills.filled[k]) || !(0.0 < fills.filled[k] < Inf)
            continue;
        end

        # The tag of a matched fill is an order of a submitted ticket -
        tag = "";
        if !ismissing(fills.tag[k])
            tag = String(fills.tag[k]);
        end
        if !occursin(r"^prac-\d{8}-\d{2,}$", tag) || !(tag in ticket_tags)
            throw(ArgumentError("fills.csv marks the fill of $(fills.symbol[k]) as matched, but its tag $(tag) is not " *
                "an order of a ticket in logs/paper. Keep the ticket files that run.jl paper writes."));
        end

        # The symbol of the fill names its sleeve -
        symbol = String(fills.symbol[k]);
        normalized = replace(symbol, "USDG/USD" => "USDG", "USDGUSD" => "USDG");
        legs = split(symbol);
        contracts = !isempty(legs);
        for j ∈ 1:length(legs)
            contracts = contracts && occursin(r"^[A-Z][A-Z0-9.]*\d{6}[CP]\d{8}$", legs[j]);
        end
        if contracts
            option = true;
        elseif normalized in income_symbols
            fixed_income = true;
        elseif fund.design == "expert" && normalized in universe.ticker
            equity = true;
        elseif normalized in fund.tickers
            equity = true;
        end
    end
    return equity && fixed_income && option;
end

"""
Return whether books.csv records a finite fund value for its most recent run.

### Arguments

dir is the paper log folder.

### Returns

True when the check passes.

### Method

Read the last row for the latest date and check that its fund value is finite.

### Course references

None.
"""
function check_paper_value(dir::String)::Bool
    # The fund value in the last row of the latest date must be a finite number -
    books = read_log(joinpath(dir, "books.csv"));
    if nrow(books) == 0
        return false;
    end
    latest = maximum(skipmissing(books.date));
    for k ∈ nrow(books):-1:1
        if isequal(books.date[k], latest)
            value = books.fund_value[k];
            return value isa Real && isfinite(value);
        end
    end
    return false;
end
