# End-to-end tests of the paper mode: paper_run with the fund engine (src/Menu.jl) and the updated
# estimates (src/Estimates.jl), and three small fixes of src/Paper.jl.
#
# paper_run runs against a local mock of Alpaca that answers every request of a paper day: the orders, the account, the
# positions, the activities, the corporate actions, the latest trades and quotes, the daily bars, the option contracts,
# and the option snapshots. The mock's market data come from data/prices.jld2: the bars of the last stored days are the
# stored closes, and each mock day after the stored prices has its own latest trades and, for a later run, its own bars.
# The tests need no network and no credentials, and every client holds the keys "TEST".
#
# The composer calls the student functions, so paper_run runs inside a sandbox module with the supplied code and the
# Advanced references. A second sandbox holds the Advanced starter, to show that an "updated" paper run
# stops with the starter's "Complete ewls_update" message, as the backtest does. Main keeps its track file.
import Alpaca
using DataFrames, TOML, Logging, CSV

# A sandbox module with the supplied code of the paper mode and the engine, and one track file -
pr_files = ("Config.jl", "Pricing.jl", "Data.jl", "Types.jl", "Book.jl", "Estimates.jl", "Paper.jl", "Menu.jl", "Engine.jl",
    "Backtest.jl");
function pr_sandbox(name::Symbol, track_path::String)::Module
    sandbox = Module(name)
    Core.eval(sandbox, :(using Test, Dates, DataFrames, TOML, CSV))
    Core.eval(sandbox, :(const _ROOT = $(_ROOT)))
    for file ∈ pr_files
        Base.include(sandbox, joinpath(_ROOT, "src", file))
    end
    Base.include(sandbox, track_path)
    return sandbox
end
pr = pr_sandbox(:PaperRunSandbox, joinpath(_ROOT, "instructor", "reference", "Advanced.jl"));
pr_starter = pr_sandbox(:PaperRunStarterSandbox, joinpath(_ROOT, "src", "Advanced.jl"));

# The settings, the two example funds as load_funds reads them (fund A, then fund B), and an Advanced fund C: fund B with
# updated estimates and the wheel on KO -
pr_settings = pr.load_config(joinpath(_ROOT, "config", "defaults.toml"));
pr_funds = pr.load_funds(joinpath(_ROOT, "config", "funds.toml"), "standard").funds;
pr_fund_a = pr_funds[1];
pr_fund_b = pr_funds[2];
pr_fund_c = merge(pr_fund_b, (name = "fund_c", estimates = "updated", options = "wheel", option_tickers = ["KO"],
    days_to_expiration = 7));

# The stored prices, and the two mock trading days after them. The weekly expirations that the mock lists -
pr_prices = pr.load_prices(joinpath(_ROOT, "data", "prices.jld2"));
pr_stored = length(pr_prices.dates);
pr_days = pr.trading_days(pr_prices.dates[end] + Day(1), pr_prices.dates[end] + Day(30))[1:2];
pr_weeklies = pr.listed_expirations(pr_days[1], pr.trading_days(pr_days[1], pr_days[1] + Day(420)));
pr_column = Dict(pr_prices.tickers[j] => j for j ∈ 1:length(pr_prices.tickers));
pr_done = ["filled", "canceled", "expired", "rejected", "replaced"];
pr_fixtures = joinpath(@__DIR__, "fixtures");

# The latest trade of a ticker on mock day d: the last stored close times a factor that differs by ticker and by day.
# The bar of mock day d, which a later run reads, closes 0.04% above that latest trade -
pr_trade(j::Int, d::Int) = round(pr_prices.close[end, j] * (1.0 + 0.002 * (((j + 3 * d) % 7) - 3)); digits = 2)
pr_bar_close(j::Int, d::Int) = round(pr_trade(j, d) * 1.0004; digits = 2)

# The mock's account: the day (1 or 2), the cash, the positions (symbol => signed quantity), Alpaca's orders, the
# symbols that Alpaca refuses in a market-data request, whether the SPY chain lists any contract, and the targets -
pr_mock = Dict{String,Any}();
function pr_reset!(; cash::Float64 = 100000.0)
    pr_mock["day"] = 1
    pr_mock["cash"] = cash
    pr_mock["positions"] = Dict{String,Float64}()
    pr_mock["orders"] = Dict{String,Any}[]
    pr_mock["refused"] = String[]
    pr_mock["expirations"] = true
    pr_mock["targets"] = String[]
    return nothing
end
pr_reset!();

# The value of one position at the mock's prices: a stock at its latest trade, an option at its mid of 1.05, USDG at 1 -
function pr_value(symbol::String, quantity::Float64)::Float64
    if symbol == "USDGUSD"
        return quantity
    elseif haskey(pr_column, symbol)
        return quantity * pr_trade(pr_column[symbol], pr_mock["day"])
    end
    return quantity * 100.0 * 1.05
end

# The account, from the fresh-account fixture with the mock's cash and equity -
function pr_account_text()::String
    JSON3 = Alpaca.JSON3
    account = JSON3.read(read(joinpath(pr_fixtures, "account_fresh.json"), String), Dict{String,Any})
    equity = pr_mock["cash"]
    for (symbol, quantity) ∈ pr_mock["positions"]
        equity += pr_value(symbol, quantity)
    end
    account["cash"] = string(pr_mock["cash"])
    account["equity"] = string(equity)
    account["last_equity"] = string(equity)
    account["portfolio_value"] = string(equity)
    return JSON3.write(account)
end

# The positions, in Alpaca's format. A contract symbol ends in six digits, C or P, and eight digits -
function pr_positions_text()::String
    items = Dict{String,Any}[]
    for symbol ∈ sort(collect(keys(pr_mock["positions"])))
        quantity = pr_mock["positions"][symbol]
        asset_class = occursin(r"\d{6}[CP]\d{8}$", symbol) ? "us_option" : (symbol == "USDGUSD" ? "crypto" : "us_equity")
        push!(items, Dict{String,Any}("asset_id" => "00000000-0000-0000-0000-000000000000", "symbol" => symbol,
            "exchange" => "", "asset_class" => asset_class, "qty" => string(quantity),
            "side" => quantity < 0.0 ? "short" : "long", "market_value" => string(pr_value(symbol, quantity))))
    end
    return Alpaca.JSON3.write(items)
end

# The listed contracts of one underlying: the weekly expirations in the window, and the strikes on the grid of the
# practicum's strike step (strike_step) in the window, or within 20% of the price -
function pr_contracts_text(query::Dict{String,String})::String
    underlying = query["underlying_symbols"]
    contracts = Dict{String,Any}[]
    if underlying != "SPY" || pr_mock["expirations"]
        price = pr_trade(pr_column[underlying], pr_mock["day"])
        step = pr.strike_step(price)
        low = parse(Float64, get(query, "strike_price_gte", string(0.8 * price)))
        high = parse(Float64, get(query, "strike_price_lte", string(1.2 * price)))
        first_day = Date(query["expiration_date_gte"][1:10])
        last_day = Date(query["expiration_date_lte"][1:10])
        kinds = haskey(query, "type") ? [query["type"]] : ["call", "put"]
        for expiration ∈ pr_weeklies, kind ∈ kinds, k ∈ ceil(Int, low / step - 1e-9):floor(Int, high / step + 1e-9)
            if expiration < first_day || expiration > last_day
                continue
            end
            strike = k * step
            symbol = pr.occ_symbol(pr.Leg(underlying, Symbol(kind), strike, expiration, :sell, 1))
            push!(contracts, Dict{String,Any}("id" => "00000000-0000-0000-0000-000000000000", "symbol" => symbol,
                "status" => "active", "tradable" => true, "expiration_date" => string(expiration),
                "root_symbol" => replace(underlying, "." => ""), "underlying_symbol" => underlying, "type" => kind,
                "style" => "american", "strike_price" => string(strike), "multiplier" => "100", "size" => "100"))
        end
    end
    return Alpaca.JSON3.write(Dict("option_contracts" => contracts, "next_page_token" => nothing))
end

# The daily bars of the requested symbols from the window: the last five stored days at their stored closes, and the
# mock days before today at their own closes -
function pr_bars_text(symbols::Vector{String}, query::Dict{String,String})::String
    first_day = Date(query["start"][1:10])
    last_day = Date(query["end"][1:10])
    bars = Dict{String,Any}()
    for symbol ∈ symbols
        j = pr_column[symbol]
        rows = Dict{String,Any}[]
        for t ∈ (pr_stored - 4):pr_stored
            day = pr_prices.dates[t]
            if day >= first_day && day <= last_day
                c = pr_prices.close[t, j]
                push!(rows, Dict{String,Any}("t" => "$(day)T05:00:00Z", "o" => c, "h" => c, "l" => c, "c" => c, "v" => 1000,
                    "n" => 10, "vw" => c))
            end
        end
        for d ∈ 1:(pr_mock["day"] - 1)
            if pr_days[d] >= first_day && pr_days[d] <= last_day
                c = pr_bar_close(j, d)
                push!(rows, Dict{String,Any}("t" => "$(pr_days[d])T05:00:00Z", "o" => c, "h" => c, "l" => c, "c" => c,
                    "v" => 1000, "n" => 10, "vw" => c))
            end
        end
        bars[symbol] = rows
    end
    return Alpaca.JSON3.write(Dict("bars" => bars, "next_page_token" => nothing))
end

# The mock of Alpaca: one answer for each request of a paper day -
function pr_respond(request)
    HTTP = Alpaca.HTTP
    JSON3 = Alpaca.JSON3
    push!(pr_mock["targets"], request.target)
    path = String(split(request.target, "?")[1])
    query = Dict{String,String}(String(k) => String(v) for (k, v) ∈ HTTP.URIs.queryparams(HTTP.URI(request.target)))
    stamp = "$(pr_days[pr_mock["day"]])T19:25:00Z"
    symbols = String[String(s) for s ∈ split(get(query, "symbols", ""), ",") if !isempty(s)]

    # A stock data request that names a refused symbol is refused whole, as Alpaca refuses an invalid symbol -
    for symbol ∈ symbols
        if symbol in pr_mock["refused"] && startswith(path, "/v2/stocks/")
            return HTTP.Response(400, """{"code":40010001,"message":"invalid symbol: $(symbol)"}""")
        end
    end

    # The orders: a cancel moves an order to pending_cancel, as Alpaca does before the cancel completes -
    if request.method == "DELETE" && startswith(path, "/v2/orders/")
        id = String(split(path, "/")[end])
        for order ∈ pr_mock["orders"]
            if order["id"] == id
                order["status"] = "pending_cancel"
            end
        end
        return HTTP.Response(204, "")
    elseif path == "/v2/orders"
        listed = [o for o ∈ pr_mock["orders"] if get(query, "status", "open") == "all" || !(o["status"] in pr_done)]
        return HTTP.Response(200, JSON3.write(listed))
    elseif path == "/v2/account"
        return HTTP.Response(200, pr_account_text())
    elseif path == "/v2/positions"
        return HTTP.Response(200, pr_positions_text())
    elseif startswith(path, "/v2/account/activities/")
        return HTTP.Response(200, "[]")
    elseif path == "/v1/corporate-actions"
        return HTTP.Response(200, """{"corporate_actions":{},"next_page_token":null}""")
    elseif path == "/v2/stocks/trades/latest"
        trades = Dict{String,Any}()
        for symbol ∈ symbols
            trades[symbol] = Dict{String,Any}("p" => pr_trade(pr_column[symbol], pr_mock["day"]), "s" => 100, "t" => stamp,
                "x" => "V", "c" => ["@"], "i" => 0, "z" => "C")
        end
        return HTTP.Response(200, JSON3.write(Dict("trades" => trades)))
    elseif path == "/v2/stocks/quotes/latest"
        quotes = Dict{String,Any}()
        for symbol ∈ symbols
            p = pr_trade(pr_column[symbol], pr_mock["day"])
            quotes[symbol] = Dict{String,Any}("ap" => p + 0.01, "as" => 100, "ax" => "V", "bp" => p - 0.01, "bs" => 100,
                "bx" => "V", "c" => ["R"], "t" => stamp, "z" => "C")
        end
        return HTTP.Response(200, JSON3.write(Dict("quotes" => quotes)))
    elseif path == "/v2/stocks/bars"
        return HTTP.Response(200, pr_bars_text(symbols, query))
    elseif path == "/v2/options/contracts"
        return HTTP.Response(200, pr_contracts_text(query))
    elseif path == "/v1beta1/options/snapshots"
        snapshots = Dict{String,Any}()
        for symbol ∈ symbols
            snapshots[symbol] = Dict{String,Any}("latestQuote" => Dict{String,Any}("ap" => 1.10, "as" => 10, "ax" => "C",
                "bp" => 1.00, "bs" => 10, "bx" => "C", "c" => " ", "t" => stamp))
        end
        return HTTP.Response(200, JSON3.write(Dict("snapshots" => snapshots, "next_page_token" => nothing)))
    end
    return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
end

# Alpaca's record of each order of a ticket: filled at its limit price, or partly filled and still working when its tag
# is in working. A fill changes the mock's positions and cash -
function pr_place_ticket!(toml_path::String; working::Vector{String} = String[])
    JSON3 = Alpaca.JSON3
    ticket = TOML.parsefile(toml_path)
    template = JSON3.read(read(joinpath(pr_fixtures, "order.json"), String), Dict{String,Any})
    for entry ∈ get(ticket, "orders", [])
        quantity = Float64(entry["qty"])
        price = abs(Float64(entry["limit_price"]))
        (symbol, side, asset_class, multiplier, position) = (entry["symbol"], entry["side"], "us_equity", 1.0, entry["symbol"])
        if entry["asset"] == "option"
            leg = entry["legs"][1]
            (symbol, side, asset_class, multiplier, position) = (leg["symbol"], leg["side"], "us_option", 100.0, leg["symbol"])
            quantity = quantity * leg["ratio"]
        elseif entry["asset"] == "crypto"
            (asset_class, position) = ("crypto", "USDGUSD")
        end
        order = copy(template)
        order["id"] = "00000000-0000-0000-0000-" * lpad(string(length(pr_mock["orders"]) + 1), 12, "0")
        order["client_order_id"] = entry["tag"]
        order["symbol"] = symbol
        order["side"] = side
        order["qty"] = string(quantity)
        order["asset_class"] = asset_class
        order["limit_price"] = string(price)
        order["submitted_at"] = "$(ticket["date"])T19:30:00.000000Z"
        order["created_at"] = order["submitted_at"]
        filled = quantity
        order["status"] = "filled"
        if entry["tag"] in working
            filled = 1.0
            order["status"] = "partially_filled"
        end
        order["filled_qty"] = string(filled)
        order["filled_avg_price"] = string(price)
        sign = side == "buy" ? 1.0 : -1.0
        pr_mock["positions"][position] = get(pr_mock["positions"], position, 0.0) + sign * filled
        if pr_mock["positions"][position] == 0.0
            delete!(pr_mock["positions"], position)
        end
        pr_mock["cash"] -= sign * filled * multiplier * price
        push!(order, "updated_at" => order["submitted_at"])
        push!(pr_mock["orders"], order)
    end
    return nothing
end

# One paper day of a fund against the mock, with the printed lines discarded. Returns the error the run stopped with,
# or nothing -
function pr_run(box::Module, fund, dir::String, client)
    caught = nothing
    try
        redirect_stdout(devnull) do
            box.paper_run(fund, pr_settings; send = false, client = client, dir = dir, today = pr_days[pr_mock["day"]])
        end
    catch e
        caught = e
    end
    return caught
end

# The message of the error a run stopped with, or "" -
pr_message(e) = e === nothing ? "" : sprint(showerror, e)

# The view, the books, and the fund's orders that paper_run computes, rebuilt from the same mock answers and the state
# of the last run: the oracle of the ticket -
function pr_expected(fund, dir::String, client, state::Dict{String,Any}, last_run)
    universe = pr.load_universe(joinpath(_ROOT, "data", "universe.csv"))
    account = pr.alpaca_call(Alpaca.api, "the account", client, Alpaca.MyAccountEndpointModel())
    positions = pr.alpaca_call(Alpaca.api, "the positions", client, Alpaca.MyPositionsEndpointModel())
    view_notes = String[]
    view = pr.paper_view(client, pr_settings, fund.estimates, universe.ticker; required = pr.required_tickers(fund, positions),
        notes = view_notes, state = state, last_run = last_run)
    book = pr.alpaca_book(account, positions, pr.read_log(joinpath(dir, "ledger.csv")), universe.ticker)
    margin = pr.margin_call_orders(book, view, pr_settings)
    fund_notes = String[]
    proposed = pr.fund_orders(fund, view, book, state, pr_settings; notes = fund_notes)
    check_notes = String[]
    checked = pr.check_orders(proposed, view, book, fund, pr_settings; notes = check_notes)
    held_notes = String[]
    held = pr.drop_unheld_calls(checked, book; notes = held_notes)
    whole = pr.whole_share_orders(held, book)[1]
    return (view = view, book = book, margin = margin, proposed = proposed, checked = checked, whole = whole,
        view_notes = view_notes, fund_notes = fund_notes, check_notes = check_notes, held_notes = held_notes,
        state = state)
end

# One line for an order of the ticket, and one for an order of the oracle, so that two lists compare line by line -
function pr_entry_text(entry)::String
    symbols = entry["asset"] == "option" ? join([leg["symbol"] for leg ∈ entry["legs"]], " ") : entry["symbol"]
    return "$(entry["side"]) $(Float64(entry["qty"])) $(symbols) ($(entry["reason"]))"
end
function pr_order_text(order)::String
    symbols = order.asset == :option ? join([pr.occ_symbol(leg) for leg ∈ order.legs], " ") : order.symbol
    return "$(order.side) $(order.quantity) $(symbols) ($(order.reason))"
end

# The six sums of some tickers after every trading day from fit_stop through last_day, replayed over the stored closes
# and the mock's bar closes, as real_views does in the backtest -
function pr_replay(tickers::Vector{String}, last_day::Date)::Dict{String,Vector{Float64}}
    estimates = pr.load_estimates(joinpath(_ROOT, "data", "estimates.csv"))
    names = vcat(["SPY"], tickers)
    sums = pr.seed_estimates(names, estimates, pr_settings)
    days = vcat(pr_prices.dates, pr_days)
    close(t, k) = t <= pr_stored ? pr_prices.close[t, pr_column[names[k]]] : pr_bar_close(pr_column[names[k]], t - pr_stored)
    for t ∈ 2:length(days)
        if days[t] <= pr_settings.fit_stop || days[t] > last_day
            continue
        end
        g = [(isfinite(close(t, k)) && isfinite(close(t - 1, k))) ? (1.0 / pr_settings.Δt) * log(close(t, k) / close(t - 1, k)) :
            NaN for k ∈ 1:length(names)]
        sums = pr.update_estimates(sums, g, g[1], pr_settings)
    end
    return Dict(names[k] => sums[k] for k ∈ 1:length(names))
end

# The growth rate of a ticker on mock day d, from the close of the day before to the latest trade of day d -
function pr_today_growth(ticker::String, d::Int)::Float64
    j = pr_column[ticker]
    before = d == 1 ? pr_prices.close[end, j] : pr_bar_close(j, d - 1)
    return (1.0 / pr_settings.Δt) * log(pr_trade(j, d) / before)
end

(pr_server, pr_client) = let
    server = with_logger(NullLogger()) do
        Alpaca.HTTP.serve!(pr_respond, "127.0.0.1", 0; listenany = true)
    end
    url = "http://127.0.0.1:$(Alpaca.HTTP.port(server))/v2"
    (server, Alpaca.AlpacaClient(url, url, "TEST", "TEST"))
end;

try

# ---------------------------------------------------------------------------------------------------------
# (a) paper_run reads the fund fields that load_funds produces.
# ---------------------------------------------------------------------------------------------------------

@testset "fund fields" begin
    # load_funds gives each field that paper_run, required_tickers, and weekly_options_check read -
    for fund ∈ (pr_fund_a, pr_fund_b)
        for field ∈ (:name, :design, :equity, :tickers, :option_tickers, :fixed_income, :estimates, :options)
            @test haskey(fund, field)
        end
    end
    @test pr_fund_a.equity == "utility_basket" && length(pr_fund_a.tickers) > 400 && pr_fund_a.option_tickers == ["APH", "FTV"]
    @test pr_fund_b.equity == "minimum_variance" && pr_fund_b.fixed_income == "TLT"

    # Fund A's empty tickers list becomes every stock of the universe, a pool the basket picks from. A stock of the pool
    # without data leaves the pool, so only SPY, the option tickers, the fixed income ticker, and the held stocks are
    # required. Fund B's minimum variance sleeve holds each of its ten tickers, so each is required -
    empty_positions = Alpaca._default_handler(Alpaca.MyPositionsEndpointModel, "[]")
    @test pr.required_tickers(pr_fund_a, empty_positions) == ["SPY", "APH", "FTV", "SGOV"]
    @test pr.required_tickers(pr_fund_b, empty_positions) == vcat(["SPY"], pr_fund_b.tickers, ["TLT"])
    explicit = merge(pr_fund_a, (listed_tickers = ["AAPL"],))
    @test pr.required_tickers(explicit, empty_positions) == ["SPY", "AAPL", "APH", "FTV", "SGOV"]
    unused = merge(explicit, (fixed_income_weight = 0.0,))
    @test pr.required_tickers(unused, empty_positions) == ["SPY", "AAPL", "APH", "FTV"]
    held_options = [pr.OptionPosition("TLT", :call, 90.0, pr_weeklies[1], -1)]
    @test pr.required_tickers(unused, empty_positions; held_options = held_options) == ["SPY", "AAPL", "APH", "FTV", "TLT"]
    held = Alpaca._default_handler(Alpaca.MyPositionsEndpointModel, read(joinpath(pr_fixtures, "positions_ko.json"), String))
    @test pr.required_tickers(pr_fund_a, held) == ["SPY", "APH", "FTV", "SGOV", "KO"]
end

# ---------------------------------------------------------------------------------------------------------
# Fund A: two paper days. TLT and one stock of the basket's pool have no data (c), the state round trip (b), the
# ticket holds the checked orders with the notes (d), the second day reconciles the first ticket (e), and an order in
# pending_cancel stops the run before its ticket, until the cancel finishes (fix a).
# ---------------------------------------------------------------------------------------------------------

@testset "fund A: two paper days" begin
    pr_reset!()
    dir = mktempdir()
    pool_ticker = pr_fund_a.tickers[end]
    push!(pr_mock["refused"], "TLT", pool_ticker)

    # Day 1 on a fresh account -
    caught = pr_run(pr, pr_fund_a, dir, pr_client)
    @test caught === nothing
    @test pr_message(caught) == ""
    toml_path = joinpath(dir, "ticket-$(pr_days[1]).toml")
    @test isfile(toml_path) && isfile(joinpath(dir, "ticket-$(pr_days[1]).md"))
    ticket = TOML.parsefile(toml_path)
    entries = ticket["orders"]

    # (c) TLT and the pool stock are left out with one note, and the composer never looks TLT up: no order trades it -
    @test any(n -> occursin("Alpaca returned no data for 2 tickers", n) && occursin("TLT", n) && occursin(pool_ticker, n),
        ticket["notes"])
    @test !any(e -> e["symbol"] == "TLT" || e["symbol"] == pool_ticker, entries)

    # (d) The ticket holds the checked orders of the oracle: the basket, the covered call lots, and SGOV. The calls
    # wait for a later run, because the account does not hold their shares yet -
    expected = pr_expected(pr_fund_a, dir, pr_client, Dict{String,Any}(), nothing)
    @test isempty(expected.margin)
    @test !("TLT" in expected.view.tickers) && !(pool_ticker in expected.view.tickers)
    @test [pr_entry_text(e) for e ∈ entries] == [pr_order_text(o) for o ∈ expected.whole]
    @test any(e -> e["symbol"] == "SGOV" && e["side"] == "buy", entries)
    @test sort([o.legs[1].underlying for o ∈ expected.checked if o.asset == :option]) == ["APH", "FTV"]
    @test !any(e -> e["asset"] == "option", entries)
    @test length(expected.held_notes) == 2 && occursin("APH", expected.held_notes[1]) &&
        occursin("FTV", expected.held_notes[2])
    @test issubset(vcat(expected.view_notes, expected.fund_notes, expected.check_notes, expected.held_notes),
        ticket["notes"])

    # (b) The state the run saved: today's ξ, the targets of the pick, and the covered call lots, each in its own type -
    state = pr.load_state(dir)
    @test state["ξ_history"] isa Vector{Float64} && state["ξ_history"] == [expected.view.ξ]
    @test state["equity_targets"] isa Dict{String,Float64} && state["equity_targets"] == expected.state["equity_targets"]
    @test state["call_lots"] isa Dict{String,Float64} && state["call_lots"] == expected.state["call_lots"]
    @test sort(collect(keys(state))) == sort(collect(keys(expected.state)))
    @test !haskey(state, "ewls_sums")
    books = pr.read_log(joinpath(dir, "books.csv"))
    @test nrow(books) == 1 && books.date[1] == pr_days[1]
    @test names(books)[end] == "written" && occursin(r"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$", string(books.written[1]))
    @test TOML.parsefile(toml_path)["written"] == string(books.written[1])

    # One basket order for more than two shares fills one share and still works at the next run -
    working = [e["tag"] for e ∈ entries if e["asset"] == "stock" && e["reason"] == "equity sleeve (first pick)" &&
        e["qty"] > 2][1:1]
    pr_place_ticket!(toml_path; working = working)

    # Day 2: the cancel of the working order has not finished, so the run stops after fills.csv gets the rows of the
    # orders that are done, and before it writes a ticket, a row of books.csv, or the state -
    pr_mock["day"] = 2
    state_before = pr.load_state(dir)
    state_text = read(joinpath(dir, "state.toml"), String)
    caught = pr_run(pr, pr_fund_a, dir, pr_client)
    @test pr_message(caught) == "ArgumentError: Alpaca has not finished canceling the order $(working[1]) (status " *
        "pending_cancel) of an earlier ticket, so the paper command stopped before it wrote a new ticket. Run " *
        "julia --project=. --startup-file=no run.jl paper again in a minute. If the order stays open, cancel it with " *
        "julia --project=. --startup-file=no run.jl orders cancel $(working[1]), or in the Alpaca paper dashboard, and " *
        "then run julia --project=. --startup-file=no run.jl paper again."
    @test !isfile(joinpath(dir, "ticket-$(pr_days[2]).toml"))
    @test nrow(pr.read_log(joinpath(dir, "books.csv"))) == 1
    @test read(joinpath(dir, "state.toml"), String) == state_text

    # (e) The run reconciled each tag of the first ticket: matched, filled at the ticket's quantity. The working order
    # was canceled, and Alpaca still lists it as pending_cancel, so its row waits for the next run (fix a) -
    fills = pr.read_log(joinpath(dir, "fills.csv"))
    first_tags = [e["tag"] for e ∈ entries]
    @test sort(fills.tag) == sort(setdiff(first_tags, working))
    @test all(fills.matched) && all(fills.status .== "filled")
    for e ∈ entries
        if !(e["tag"] in working)
            row = fills[findfirst(==(e["tag"]), fills.tag), :]
            @test row.ordered == Float64(e["qty"]) && row.filled == row.ordered && row.date == pr_days[1]
        end
    end
    @test any(t -> occursin("/v2/orders/", t), pr_mock["targets"])
    @test [o["status"] for o ∈ pr_mock["orders"] if o["client_order_id"] == working[1]] == ["pending_cancel"]

    # The cancel completes after 2 shares filled. The run again records the order once, with its final fill, and the
    # other orders keep their single rows -
    for order ∈ pr_mock["orders"]
        if order["client_order_id"] == working[1]
            order["status"] = "canceled"
            order["filled_qty"] = "2.0"
        end
    end
    caught = pr_run(pr, pr_fund_a, dir, pr_client)
    @test caught === nothing
    @test pr_message(caught) == ""
    fills = pr.read_log(joinpath(dir, "fills.csv"))
    @test sort(fills.tag) == sort(first_tags)
    row = fills[findfirst(==(working[1]), fills.tag), :]
    @test row.status == "partially_filled" && row.filled == 2.0 && row.matched
    @test row.ordered == Float64(entries[findfirst(e -> e["tag"] == working[1], entries)]["qty"])

    # (d) The second ticket holds the checked orders of the oracle, from the state of the first run. The account now
    # holds the shares, so the ticket sells the two covered calls -
    second = TOML.parsefile(joinpath(dir, "ticket-$(pr_days[2]).toml"))
    expected = pr_expected(pr_fund_a, dir, pr_client, state_before, pr_days[1])
    @test [pr_entry_text(e) for e ∈ second["orders"]] == [pr_order_text(o) for o ∈ expected.whole]
    @test issubset(vcat(expected.fund_notes, expected.check_notes), second["notes"])
    @test any(n -> occursin("TLT", n), second["notes"])
    calls = [e for e ∈ second["orders"] if e["asset"] == "option"]
    @test sort([e["legs"][1]["symbol"][1:3] for e ∈ calls]) == ["APH", "FTV"]
    @test all(e -> e["reason"] == "covered call" && e["legs"][1]["side"] == "sell", calls)
    @test isempty(expected.held_notes)

    # (b) The state grows by one day: two values of ξ, and the covered call lots stay -
    state = pr.load_state(dir)
    @test state["ξ_history"] isa Vector{Float64} && length(state["ξ_history"]) == 2
    @test state["ξ_history"][1] == state_before["ξ_history"][1]
    @test state["call_lots"] isa Dict{String,Float64} && state["call_lots"] == state_before["call_lots"]
    @test state["equity_targets"] isa Dict{String,Float64}
    @test nrow(pr.read_log(joinpath(dir, "books.csv"))) == 2
end

# ---------------------------------------------------------------------------------------------------------
# Fund B: two paper days. SGOV has no data and the fund neither holds nor uses it (c).
# ---------------------------------------------------------------------------------------------------------

@testset "fund B: two paper days" begin
    pr_reset!()
    dir = mktempdir()
    push!(pr_mock["refused"], "SGOV")

    # Day 1 on a fresh account. The view leaves SGOV out, and the ticket holds the checked orders -
    caught = pr_run(pr, pr_fund_b, dir, pr_client)
    @test caught === nothing
    @test pr_message(caught) == ""
    toml_path = joinpath(dir, "ticket-$(pr_days[1]).toml")
    ticket = TOML.parsefile(toml_path)
    @test "Alpaca returned no data for SGOV, so today's view leaves SGOV out." in ticket["notes"]
    expected = pr_expected(pr_fund_b, dir, pr_client, Dict{String,Any}(), nothing)
    @test !("SGOV" in expected.view.tickers)
    @test [pr_entry_text(e) for e ∈ ticket["orders"]] == [pr_order_text(o) for o ∈ expected.whole]
    @test any(e -> e["symbol"] == "TLT" && e["side"] == "buy", ticket["orders"])
    @test any(e -> e["asset"] == "option" && e["reason"] == "cash-secured put", ticket["orders"])
    @test issubset(vcat(expected.fund_notes, expected.check_notes), ticket["notes"])

    # (b) The state: ξ, the targets of the pick, and the risk of the market, σ_m -
    state = pr.load_state(dir)
    @test state["ξ_history"] isa Vector{Float64} && state["equity_targets"] isa Dict{String,Float64}
    @test state["σ_m"] isa Float64 && state["σ_m"] == expected.state["σ_m"]

    # Day 2 with the fills of the first ticket. The run reconciles every tag, and its ticket holds the checked orders -
    pr_place_ticket!(toml_path)
    pr_mock["day"] = 2
    state_before = pr.load_state(dir)
    caught = pr_run(pr, pr_fund_b, dir, pr_client)
    @test caught === nothing
    @test pr_message(caught) == ""
    fills = pr.read_log(joinpath(dir, "fills.csv"))
    @test sort(fills.tag) == sort([e["tag"] for e ∈ ticket["orders"]]) && all(fills.matched)
    second = TOML.parsefile(joinpath(dir, "ticket-$(pr_days[2]).toml"))
    expected = pr_expected(pr_fund_b, dir, pr_client, state_before, pr_days[1])
    @test [pr_entry_text(e) for e ∈ second["orders"]] == [pr_order_text(o) for o ∈ expected.whole]
    @test !any(e -> e["reason"] == "cash-secured put", second["orders"])            # the puts of day 1 are open
    @test length(pr.load_state(dir)["ξ_history"]) == 2
end

# ---------------------------------------------------------------------------------------------------------
# (c) A ticker the fund holds or uses stops the run with a message that names it, before any ticket.
# ---------------------------------------------------------------------------------------------------------

@testset "a required TLT or SGOV without data" begin
    # Fund B uses TLT, and fund A uses SGOV -
    for (fund, ticker) ∈ ((pr_fund_b, "TLT"), (pr_fund_a, "SGOV"))
        pr_reset!()
        dir = mktempdir()
        push!(pr_mock["refused"], ticker)
        message = pr_message(pr_run(pr, fund, dir, pr_client))
        @test occursin("The paper view needs $(ticker), which the fund trades or holds", message)
        @test occursin("invalid symbol: $(ticker)", message)
        @test !isfile(joinpath(dir, "books.csv")) && !any(name -> startswith(name, "ticket-"), readdir(dir))
    end

    # Fund A holds TLT from an earlier day, so TLT is required -
    pr_reset!(; cash = 99000.0)
    pr_mock["positions"]["TLT"] = 10.0
    dir = mktempdir()
    pr.append_log(joinpath(dir, "books.csv"), DataFrame(date = [pr_prices.dates[end]], alpaca_equity = [100000.0],
        income = [0.0], interest = [0.0], fund_value = [100000.0]))
    push!(pr_mock["refused"], "TLT")
    message = pr_message(pr_run(pr, pr_fund_a, dir, pr_client))
    @test occursin("The paper view needs TLT, which the fund trades or holds", message)
    @test !any(name -> startswith(name, "ticket-"), readdir(dir))
end

# ---------------------------------------------------------------------------------------------------------
# (d) The notes of fund_orders and check_orders reach the ticket, and the ticket leaves out the orders check_orders
# drops: fund A with leverage 2.5 (above max_leverage), on a day when Alpaca lists no SPY contract.
# ---------------------------------------------------------------------------------------------------------

@testset "notes of the fund and the checks" begin
    pr_reset!()
    pr_mock["expirations"] = false
    dir = mktempdir()
    fund = merge(pr_fund_a, (name = "fund_leveraged", equity_weight = 1.0, fixed_income_weight = 0.0, leverage = 2.5))
    caught = pr_run(pr, fund, dir, pr_client)
    @test caught === nothing
    @test pr_message(caught) == ""
    ticket = TOML.parsefile(joinpath(dir, "ticket-$(pr_days[1]).toml"))
    md = read(joinpath(dir, "ticket-$(pr_days[1]).md"), String)
    expected = pr_expected(fund, dir, pr_client, Dict{String,Any}(), nothing)
    @test any(n -> occursin("no option expiration is listed after today", n), expected.fund_notes)
    @test !isempty(expected.check_notes) && all(n -> occursin("gross stock exposure", n), expected.check_notes)
    @test length(expected.checked) < length(expected.proposed)
    @test [pr_entry_text(e) for e ∈ ticket["orders"]] == [pr_order_text(o) for o ∈ expected.whole]
    for note ∈ vcat(expected.fund_notes, expected.check_notes)
        @test note in ticket["notes"]
        @test occursin(note, md)
    end
end

# ---------------------------------------------------------------------------------------------------------
# The updated estimates in the paper view. Fund C (fund B with updated estimates and the wheel on
# KO), two paper days. The six sums continue the backtest's path, and each run adds each trading day since the last run.
# ---------------------------------------------------------------------------------------------------------

@testset "fund C: updated estimates over two paper days" begin
    pr_reset!()
    dir = mktempdir()
    push!(pr_mock["refused"], "ZTS")
    estimates = pr.load_estimates(joinpath(_ROOT, "data", "estimates.csv"))
    universe = pr.load_universe(joinpath(_ROOT, "data", "universe.csv"))
    tbill = pr.load_tbill(joinpath(_ROOT, "data", "tbill.csv"))

    # Day 1 on a fresh account. The first run seeds the sums at fit_stop and adds every stored day -
    caught = pr_run(pr, pr_fund_c, dir, pr_client)
    @test caught === nothing
    @test pr_message(caught) == ""
    state = pr.load_state(dir)
    @test state["ewls_sums"] isa Dict{String,Vector{Float64}}
    @test state["ewls_through"] == pr_prices.dates[end]
    sums = state["ewls_sums"]
    @test !haskey(sums, "ZTS") && !haskey(sums, "USDG") && haskey(sums, "BLK") && haskey(sums, "KO")
    @test all(s -> length(s) == 6, values(sums))

    # The sums hold every stored day through the last one, and give the estimates of the backtest's view of that day -
    last_view = pr.real_views(pr_prices, universe, estimates, tbill, pr_settings; start = pr_prices.dates[end],
        stop = pr_prices.dates[end], estimates_mode = "updated")[1]
    for ticker ∈ vcat(pr_fund_c.tickers, ["KO", "SPY", "TLT", "SGOV", "AAPL"])
        k = pr.ticker_index(last_view, ticker)
        estimate = pr.ewls_estimates(sums[ticker])
        @test estimate.α ≈ last_view.α[k] rtol = 1e-12
        @test estimate.β ≈ last_view.β[k] rtol = 1e-12
        @test estimate.σ_ε ≈ last_view.σ_ε[k] rtol = 1e-12
    end
    @test pr.ewls_estimates(sums["BLK"]).α != estimates.α[estimates.ticker .== "BLK"][1]

    # Today's view adds today's latest trade to the sums, and the ticket holds the orders of that view -
    expected = pr_expected(pr_fund_c, dir, pr_client, Dict{String,Any}(), nothing)
    @test expected.state["ewls_sums"] == sums
    k = pr.ticker_index(expected.view, "BLK")
    today = pr.update_estimates([sums["BLK"]], [pr_today_growth("BLK", 1)], pr_today_growth("SPY", 1), pr_settings)[1]
    @test expected.view.α[k] ≈ pr.ewls_estimates(today).α rtol = 1e-12
    @test expected.view.β[k] ≈ pr.ewls_estimates(today).β rtol = 1e-12
    @test expected.view.α[pr.ticker_index(expected.view, "USDG")] == 0.0
    toml_path = joinpath(dir, "ticket-$(pr_days[1]).toml")
    ticket = TOML.parsefile(toml_path)
    @test [pr_entry_text(e) for e ∈ ticket["orders"]] == [pr_order_text(o) for o ∈ expected.whole]
    @test any(e -> e["reason"] == "wheel: cash-secured put" && startswith(e["legs"][1]["symbol"], "KO"), ticket["orders"])

    # (b) The wheel's stage, the market's ξ and σ_m, and the targets come back in their types -
    @test state["wheel_stage"] isa Dict{String,String} && state["wheel_stage"]["KO"] == "sell put"
    @test state["ξ_history"] isa Vector{Float64} && state["σ_m"] isa Float64
    @test state["equity_targets"] isa Dict{String,Float64}

    # Day 2 with the fills. The run adds day 1 at its bar close, once: the sums equal the replay through day 1. ZTS,
    # which day 1 left out, is seeded again and replayed from fit_stop -
    pr_place_ticket!(toml_path)
    pr_mock["day"] = 2
    empty!(pr_mock["refused"])
    state_before = pr.load_state(dir)
    caught = pr_run(pr, pr_fund_c, dir, pr_client)
    @test caught === nothing
    @test pr_message(caught) == ""
    state = pr.load_state(dir)
    @test state["ewls_through"] == pr_days[1]
    replay = pr_replay(["BLK", "KO", "ZTS", "TLT"], pr_days[1])
    for ticker ∈ ("SPY", "BLK", "KO", "ZTS", "TLT")
        @test state["ewls_sums"][ticker] ≈ replay[ticker] rtol = 1e-12
    end
    once = pr.update_estimates([state_before["ewls_sums"]["BLK"]],
        [(1.0 / pr_settings.Δt) * log(pr_bar_close(pr_column["BLK"], 1) / pr_prices.close[end, pr_column["BLK"]])],
        (1.0 / pr_settings.Δt) * log(pr_bar_close(pr_column["SPY"], 1) / pr_prices.close[end, pr_column["SPY"]]),
        pr_settings)[1]
    @test state["ewls_sums"]["BLK"] ≈ once rtol = 1e-12
    @test state["wheel_stage"] isa Dict{String,String} && state["wheel_stage"]["KO"] == "hold put"
    expected = pr_expected(pr_fund_c, dir, pr_client, state_before, pr_days[1])
    @test expected.state["ewls_sums"] == state["ewls_sums"]
    second = TOML.parsefile(joinpath(dir, "ticket-$(pr_days[2]).toml"))
    @test [pr_entry_text(e) for e ∈ second["orders"]] == [pr_order_text(o) for o ∈ expected.whole]
    fills = pr.read_log(joinpath(dir, "fills.csv"))
    @test sort(fills.tag) == sort([e["tag"] for e ∈ ticket["orders"]]) && all(fills.matched)
end

@testset "updated estimates: each trading day since the last run, once" begin
    pr_reset!()
    pr_mock["day"] = 2

    # The last run was two stored days ago, so its sums hold the days before it. This run adds the last two stored days
    # and day 1: three days, not one -
    last_run = pr_prices.dates[end - 1]
    stored = pr_replay(["BLK", "KO"], pr_prices.dates[end - 2])
    state = Dict{String,Any}("ewls_sums" => Dict{String,Vector{Float64}}("SPY" => stored["SPY"], "BLK" => stored["BLK"]))
    notes = String[]
    v = pr.paper_view(pr_client, pr_settings, "updated", ["BLK", "KO"]; required = ["BLK"], notes = notes, state = state,
        last_run = last_run)
    @test v.date == pr_days[2] && v.tickers == ["BLK", "KO", "SPY", "TLT", "SGOV", "USDG"]
    replay = pr_replay(["BLK", "KO"], pr_days[1])
    @test state["ewls_sums"]["BLK"] ≈ replay["BLK"] rtol = 1e-12
    @test state["ewls_sums"]["SPY"] ≈ replay["SPY"] rtol = 1e-12
    @test state["ewls_sums"]["KO"] ≈ replay["KO"] rtol = 1e-12                      # no sums yet: seeded at fit_stop
    @test sort(collect(keys(state["ewls_sums"]))) == ["BLK", "KO", "SGOV", "SPY", "TLT"]
    once = pr.update_estimates([stored["BLK"]], [pr_today_growth("BLK", 1)], pr_today_growth("SPY", 1), pr_settings)[1]
    @test !isapprox(state["ewls_sums"]["BLK"], once; rtol = 1e-6)

    # A second run on the same day adds no day, and gives the same view -
    after = deepcopy(state["ewls_sums"])
    again = pr.paper_view(pr_client, pr_settings, "updated", ["BLK", "KO"]; required = ["BLK"], state = state,
        last_run = pr_days[2])
    @test state["ewls_sums"] == after
    rerun = deepcopy(state)
    @test pr.paper_view(pr_client, pr_settings, "updated", ["BLK", "KO"]; state = rerun, last_run = pr_days[2]).α == again.α

    # Without a last run, the stored sums are not used: the view seeds every ticker at fit_stop -
    seeded = Dict{String,Any}("ewls_sums" => Dict{String,Vector{Float64}}("BLK" => zeros(6)))
    first = pr.paper_view(pr_client, pr_settings, "updated", ["BLK", "KO"]; state = seeded, last_run = nothing)
    @test seeded["ewls_sums"]["BLK"] ≈ replay["BLK"] rtol = 1e-12
    @test first.α == again.α

    # Fixed estimates keep no sums, so a later run with updated estimates seeds them again -
    fixed = pr.paper_view(pr_client, pr_settings, "fixed", ["BLK", "KO"]; state = state, last_run = pr_days[1])
    @test !haskey(state, "ewls_sums")
    @test !haskey(state, "ewls_through")
    @test fixed.α[1] == pr.load_estimates(joinpath(_ROOT, "data", "estimates.csv")).α[findfirst(==("BLK"),
        pr.load_estimates(joinpath(_ROOT, "data", "estimates.csv")).ticker)]
end

# ---------------------------------------------------------------------------------------------------------
# The Advanced starter stops an "updated" paper run with its "Complete ewls_update" message, as the backtest does.
# ---------------------------------------------------------------------------------------------------------

@testset "starter stops an updated paper run" begin
    pr_reset!()
    dir = mktempdir()
    fund = merge(pr_fund_b, (estimates = "updated",))
    message = pr_message(pr_run(pr_starter, fund, dir, pr_client))
    @test occursin("Complete ewls_update", message)
    @test !isfile(joinpath(dir, "books.csv")) && !isfile(joinpath(dir, "state.toml"))
    @test !any(name -> startswith(name, "ticket-"), readdir(dir))
    @test parentmodule(pr_starter.ewls_update) === pr_starter && parentmodule(pr.ewls_update) === pr
    @test isdefined(Main, :ewls_update) == (_TRACK == "advanced")
end

# ---------------------------------------------------------------------------------------------------------
# Fix b: a state that state.toml cannot hold stops the run before the ticket, the books row, or the state file.
# ---------------------------------------------------------------------------------------------------------

@testset "a bad Expert state stops the run before any file" begin
    pr_reset!()
    dir = mktempdir()

    # An Expert decide that keeps a matrix in its state. The sandbox's fund_orders calls it -
    Core.eval(pr, quote
        function decide(view::MarketView, book::Book, settings::Dict{String,Any}, state::Dict{String,Any})::Vector{Order}
            state["weights"] = [1.0 2.0; 3.0 4.0];
            return Order[];
        end
    end)
    fund = merge(pr_fund_b, (name = "fund_expert", design = "expert", equity = "none", equity_weight = 0.0,
        tickers = String[], options = "none", option_tickers = String[], fixed_income = "SGOV", fixed_income_weight = 0.0,
        expert_settings = Dict{String,Any}()))
    caught = pr_run(pr, fund, dir, pr_client)
    @test caught isa ArgumentError
    @test occursin("weights", pr_message(caught)) && occursin("state.toml", pr_message(caught))
    @test !any(name -> startswith(name, "ticket-"), readdir(dir))
    @test !isfile(joinpath(dir, "books.csv")) && !isfile(joinpath(dir, "state.toml"))

    # check_state names the type of each entry that state.toml can hold -
    @test pr.check_state(Dict{String,Any}("ξ_history" => [0.1], "wheel_stage" => Dict("KO" => "sell put"))) ==
        Dict{String,Any}("ξ_history" => "Vector{Float64}", "wheel_stage" => "Dict{String, String}")
    @test_throws ArgumentError pr.check_state(Dict{String,Any}("weights" => [1.0 2.0; 3.0 4.0]))
end

# ---------------------------------------------------------------------------------------------------------
# Fix c: the docstring of load_server_configuration in the MCP server names its refuse_inside keyword.
# ---------------------------------------------------------------------------------------------------------

@testset "mcp docstring" begin
    text = read(joinpath(_ROOT, "alpaca-mcp", "src", "Utility.jl"), String)
    @test occursin("load_server_configuration(path::String; refuse_inside::String = \"\") -> Dict{String,Any}", text)
end

finally
    with_logger(NullLogger()) do
        close(pr_server)
    end
end
