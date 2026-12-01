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

True when the check passes. Stops with an error that gives the number of trading days so far when there are fewer
than five.

### Method

Collect unique dates from books.csv, then check those dates against the trading calendar.

### Course references

None.
"""
function check_paper_days(dir::String)::Bool
    # Collect the dates of the runs -
    books = read_log(joinpath(dir, "books.csv"));
    dates = Set{Date}();
    for k ∈ 1:nrow(books)
        if !ismissing(books.date[k])
            push!(dates, Date(books.date[k]));
        end
    end

    # Count the dates on the same trading calendar used by the market views -
    days = 0;
    if !isempty(dates)
        days = length(intersect(dates, trading_days(minimum(dates), maximum(dates))));
    end
    if days < 5
        throw(ArgumentError("books.csv records paper runs on $(days) of the 5 trading days the paper test needs. " *
            "Run julia --project=. --startup-file=no run.jl paper on $(5 - days) more trading days."));
    end
    return true;
end

"""
Return whether the deployed fund has a matched fill in each of its three sleeves.

### Arguments

dir is the paper log folder. fund contains the deployed fund settings.

### Returns

True when the check passes. Stops with an error when a matched fill's tag is not an order of a ticket in `dir`, and
with an error that names the sleeves without a matched fill.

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

        # An option fill lists one or more option contract symbols, separated by spaces -
        contracts = !isempty(legs);
        for j ∈ 1:length(legs)
            contracts = contracts && occursin(r"^[A-Z][A-Z0-9.]*\d{6}[CP]\d{8}$", legs[j]);
        end

        # An option fill counts for the options sleeve, a fixed income symbol for the fixed income sleeve, and a fund
        # ticker for the equity sleeve. An Expert fund counts any stock of the universe for the equity sleeve -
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

    # Name the sleeves without a matched fill: "a", "a and b", or "a, b, and c" -
    missing_sleeves = String[];
    if !equity
        push!(missing_sleeves, "equity");
    end
    if !fixed_income
        push!(missing_sleeves, "fixed income");
    end
    if !option
        push!(missing_sleeves, "options");
    end

    # A fill in every sleeve passes the check. Otherwise the error names each sleeve without a fill -
    if isempty(missing_sleeves)
        return true;
    end
    sleeve_text = missing_sleeves[1] * " sleeve";
    if length(missing_sleeves) == 2
        sleeve_text = missing_sleeves[1] * " and " * missing_sleeves[2] * " sleeves";
    elseif length(missing_sleeves) == 3
        sleeve_text = missing_sleeves[1] * ", " * missing_sleeves[2] * ", and " * missing_sleeves[3] * " sleeves";
    end
    throw(ArgumentError("fills.csv has no filled ticket order yet in the " * sleeve_text * ". Run julia --project=. " *
        "--startup-file=no run.jl paper again after the ticket's orders fill."));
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
