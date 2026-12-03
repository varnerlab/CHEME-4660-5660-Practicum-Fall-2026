# A local mock of Alpaca for test_release_paper.jl: the market data of a paper day, as in test_paper_run.jl, and an
# order book that answers each order request the paper run, run.jl paper --send, and run.jl orders make.
#
# The orders: a list (open or all), one order by its id or by its tag, a cancel, a replace (PATCH), and a new order
# (POST). A cancel moves an order to pending_cancel. Each read of a pending_cancel order by its id counts, and the cancel
# finishes after rp_mock["cancel_after"] reads (0 finishes at the first read, and -1 never finishes). An order in
# rp_mock["read_fills"] takes a fill at a given read of it by its id, as an order that fills while a question waits.
# A new order is accepted, or refused when its tag was seen before, when its symbol is in rp_mock["refuse_symbols"],
# or with no answer when rp_mock["drop_posts"] is true. A function in rp_mock["list_hook"] runs once, at the next list of
# all orders, as a paper run that writes a newer ticket while a command waits. With rp_mock["no_spy_trade"], the latest
# trades leave out SPY. The mock needs no network and no credentials, and every client holds the keys "TEST".
import Alpaca
using DataFrames, TOML, Logging, CSV

# The stored prices, three mock trading days after them, and the weekly expirations that the mock lists -
rp_prices = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
rp_stored = length(rp_prices.dates);
rp_days = trading_days(rp_prices.dates[end] + Day(1), rp_prices.dates[end] + Day(30))[1:3];
rp_weeklies = listed_expirations(rp_days[1], trading_days(rp_days[1], rp_days[1] + Day(420)));
rp_column = Dict(rp_prices.tickers[j] => j for j ∈ 1:length(rp_prices.tickers));
rp_done = ["filled", "canceled", "expired", "rejected", "replaced"];

# The latest trade of a ticker on mock day d, and the bar of mock day d that a later run reads -
rp_trade(j::Int, d::Int) = round(rp_prices.close[end, j] * (1.0 + 0.002 * (((j + 3 * d) % 7) - 3)); digits = 2)
rp_bar_close(j::Int, d::Int) = round(rp_trade(j, d) * 1.0004; digits = 2)

# The state of the mock -
rp_mock = Dict{String,Any}();
function rp_reset!(; cash::Float64 = 100000.0)
    rp_mock["day"] = 1
    rp_mock["cash"] = cash
    rp_mock["positions"] = Dict{String,Float64}()
    rp_mock["orders"] = Dict{String,Any}[]
    rp_mock["targets"] = String[]
    rp_mock["bodies"] = Dict{String,Any}[]
    rp_mock["patches"] = Dict{String,Any}[]
    rp_mock["polls"] = Dict{String,Int}()
    rp_mock["cancel_after"] = 0
    rp_mock["cancel_fills"] = Dict{String,Float64}()
    rp_mock["read_fills"] = Dict{String,Tuple{Int,Float64}}()
    rp_mock["refuse_cancel"] = String[]
    rp_mock["refuse_symbols"] = String[]
    rp_mock["refuse_replace"] = false
    rp_mock["drop_posts"] = false
    rp_mock["list_hook"] = nothing
    rp_mock["no_spy_trade"] = false
    return nothing
end
rp_reset!();

# The value of one position at the mock's prices: a stock at its latest trade, an option at its mid of 1.05, USDG at 1 -
function rp_value(symbol::String, quantity::Float64)::Float64
    if symbol == "USDGUSD"
        return quantity
    elseif haskey(rp_column, symbol)
        return quantity * rp_trade(rp_column[symbol], rp_mock["day"])
    end
    return quantity * 100.0 * 1.05
end

# The account, from the fresh-account fixture with the mock's cash and equity -
function rp_account_text()::String
    JSON3 = Alpaca.JSON3
    account = JSON3.read(read(joinpath(@__DIR__, "account_fresh.json"), String), Dict{String,Any})
    equity = rp_mock["cash"]
    for (symbol, quantity) ∈ rp_mock["positions"]
        equity += rp_value(symbol, quantity)
    end
    account["cash"] = string(rp_mock["cash"])
    account["equity"] = string(equity)
    account["last_equity"] = string(equity)
    account["portfolio_value"] = string(equity)
    return JSON3.write(account)
end

# The asset class of a symbol: a contract symbol ends in six digits, C or P, and eight digits -
function rp_asset_class(symbol::String)::String
    if occursin(r"\d{6}[CP]\d{8}$", symbol)
        return "us_option"
    elseif symbol == "USDGUSD" || occursin("/", symbol)
        return "crypto"
    end
    return "us_equity"
end

# The positions, in Alpaca's format -
function rp_positions_text()::String
    items = Dict{String,Any}[]
    for symbol ∈ sort(collect(keys(rp_mock["positions"])))
        quantity = rp_mock["positions"][symbol]
        push!(items, Dict{String,Any}("asset_id" => "00000000-0000-0000-0000-000000000000", "symbol" => symbol,
            "exchange" => "", "asset_class" => rp_asset_class(symbol), "qty" => string(quantity),
            "side" => quantity < 0.0 ? "short" : "long", "market_value" => string(rp_value(symbol, quantity))))
    end
    return Alpaca.JSON3.write(items)
end

# The listed contracts of one underlying: the weekly expirations in the window, and the strikes on the grid of the
# practicum's strike step in the window, or within 20% of the price -
function rp_contracts_text(query::Dict{String,String})::String
    underlying = query["underlying_symbols"]
    contracts = Dict{String,Any}[]
    price = rp_trade(rp_column[underlying], rp_mock["day"])
    step = strike_step(price)
    low = parse(Float64, get(query, "strike_price_gte", string(0.8 * price)))
    high = parse(Float64, get(query, "strike_price_lte", string(1.2 * price)))
    first_day = Date(query["expiration_date_gte"][1:10])
    last_day = Date(query["expiration_date_lte"][1:10])
    kinds = haskey(query, "type") ? [query["type"]] : ["call", "put"]
    for expiration ∈ rp_weeklies, kind ∈ kinds, k ∈ ceil(Int, low / step - 1e-9):floor(Int, high / step + 1e-9)
        if expiration < first_day || expiration > last_day
            continue
        end
        strike = k * step
        symbol = occ_symbol(Leg(underlying, Symbol(kind), strike, expiration, :sell, 1))
        push!(contracts, Dict{String,Any}("id" => "00000000-0000-0000-0000-000000000000", "symbol" => symbol,
            "status" => "active", "tradable" => true, "expiration_date" => string(expiration),
            "root_symbol" => replace(underlying, "." => ""), "underlying_symbol" => underlying, "type" => kind,
            "style" => "american", "strike_price" => string(strike), "multiplier" => "100", "size" => "100"))
    end
    return Alpaca.JSON3.write(Dict("option_contracts" => contracts, "next_page_token" => nothing))
end

# The daily bars of the requested symbols from the window: the last five stored days, and the mock days before today -
function rp_bars_text(symbols::Vector{String}, query::Dict{String,String})::String
    first_day = Date(query["start"][1:10])
    last_day = Date(query["end"][1:10])
    bars = Dict{String,Any}()
    for symbol ∈ symbols
        j = rp_column[symbol]
        rows = Dict{String,Any}[]
        for t ∈ (rp_stored - 4):rp_stored
            day = rp_prices.dates[t]
            if day >= first_day && day <= last_day
                c = rp_prices.close[t, j]
                push!(rows, Dict{String,Any}("t" => "$(day)T05:00:00Z", "o" => c, "h" => c, "l" => c, "c" => c, "v" => 1000,
                    "n" => 10, "vw" => c))
            end
        end
        for d ∈ 1:(rp_mock["day"] - 1)
            if rp_days[d] >= first_day && rp_days[d] <= last_day
                c = rp_bar_close(j, d)
                push!(rows, Dict{String,Any}("t" => "$(rp_days[d])T05:00:00Z", "o" => c, "h" => c, "l" => c, "c" => c,
                    "v" => 1000, "n" => 10, "vw" => c))
            end
        end
        bars[symbol] = rows
    end
    return Alpaca.JSON3.write(Dict("bars" => bars, "next_page_token" => nothing))
end

# A new order of the mock, from the body of a POST request, with its legs for a multi-leg order -
function rp_order_from_body(body::Dict{String,Any})::Dict{String,Any}
    stamp = "$(rp_days[rp_mock["day"]])T19:30:00.000000Z"
    id = "00000000-0000-0000-0000-" * lpad(string(length(rp_mock["orders"]) + 1), 12, "0")
    symbol = string(get(body, "symbol", ""))
    order = Dict{String,Any}("id" => id, "client_order_id" => body["client_order_id"], "created_at" => stamp,
        "updated_at" => stamp, "submitted_at" => stamp, "filled_at" => nothing, "expired_at" => nothing,
        "canceled_at" => nothing, "failed_at" => nothing, "asset_id" => "00000000-0000-0000-0000-000000000000",
        "symbol" => symbol, "asset_class" => symbol == "" ? "" : rp_asset_class(symbol), "notional" => nothing,
        "qty" => string(body["qty"]), "filled_qty" => "0", "filled_avg_price" => nothing,
        "order_class" => string(get(body, "order_class", "")), "order_type" => body["type"], "type" => body["type"],
        "side" => string(get(body, "side", "")), "position_intent" => get(body, "position_intent", nothing),
        "time_in_force" => body["time_in_force"], "limit_price" => get(body, "limit_price", nothing),
        "stop_price" => nothing, "status" => "accepted", "extended_hours" => false, "legs" => nothing)
    if haskey(body, "legs") && !isnothing(body["legs"])
        legs = Dict{String,Any}[]
        for (i, leg) ∈ enumerate(body["legs"])
            push!(legs, Dict{String,Any}("id" => id * "-leg$(i)", "client_order_id" => id * "-leg$(i)",
                "created_at" => stamp, "updated_at" => stamp, "submitted_at" => stamp, "filled_at" => nothing,
                "asset_id" => "00000000-0000-0000-0000-000000000000", "symbol" => leg["symbol"],
                "asset_class" => "us_option", "notional" => nothing, "qty" => string(body["qty"]), "filled_qty" => "0",
                "filled_avg_price" => nothing, "order_class" => "mleg", "order_type" => body["type"],
                "type" => body["type"], "side" => leg["side"], "position_intent" => get(leg, "position_intent", nothing),
                "time_in_force" => body["time_in_force"], "limit_price" => nothing, "stop_price" => nothing,
                "status" => "accepted", "extended_hours" => false, "ratio_qty" => string(get(leg, "ratio_qty", "1")),
                "legs" => nothing))
        end
        order["legs"] = legs
    end
    return order
end

# An order of the mock, placed directly: a stock, crypto, or one-leg option order when legs is empty, and a multi-leg
# order otherwise -
function rp_add_order!(tag::String, symbol::String, side::String, qty::Float64; status::String = "new",
    filled::Float64 = 0.0, type::String = "limit", limit_price = 1.0, legs::Vector{Tuple{String,String}} = Tuple{String,String}[],
    intent::String = "")::Dict{String,Any}
    body = Dict{String,Any}("client_order_id" => tag, "qty" => string(qty), "type" => type, "time_in_force" => "day",
        "symbol" => symbol, "side" => side)
    if !isnothing(limit_price)
        body["limit_price"] = string(limit_price)
    end
    if intent != ""
        body["position_intent"] = intent
    end
    if !isempty(legs)
        body["order_class"] = "mleg"
        body["symbol"] = ""
        body["side"] = ""
        body["legs"] = [Dict{String,Any}("symbol" => leg[1], "side" => leg[2], "ratio_qty" => "1",
            "position_intent" => leg[2] * "_to_open") for leg ∈ legs]
    end
    order = rp_order_from_body(body)
    order["status"] = status
    order["filled_qty"] = string(filled)
    push!(rp_mock["orders"], order)
    return order
end

# The order of an id, or nothing -
function rp_find(id::String)
    for order ∈ rp_mock["orders"]
        if order["id"] == id
            return order
        end
    end
    return nothing
end

# The mock of Alpaca: one answer for each request -
function rp_respond(request)
    HTTP = Alpaca.HTTP
    JSON3 = Alpaca.JSON3
    push!(rp_mock["targets"], request.method * " " * request.target)
    path = String(split(request.target, "?")[1])
    query = Dict{String,String}(String(k) => String(v) for (k, v) ∈ HTTP.URIs.queryparams(HTTP.URI(request.target)))
    stamp = "$(rp_days[rp_mock["day"]])T19:25:00Z"
    symbols = String[String(s) for s ∈ split(get(query, "symbols", ""), ",") if !isempty(s)]

    # The orders -
    if path == "/v2/orders" && request.method == "GET"
        if get(query, "status", "open") == "all" && !isnothing(rp_mock["list_hook"])
            hook = rp_mock["list_hook"]
            rp_mock["list_hook"] = nothing
            hook()
        end
        listed = [o for o ∈ rp_mock["orders"] if get(query, "status", "open") == "all" || !(o["status"] in rp_done)]
        return HTTP.Response(200, JSON3.write(listed))
    elseif path == "/v2/orders" && request.method == "POST"
        body = JSON3.read(String(request.body), Dict{String,Any})
        push!(rp_mock["bodies"], body)
        if rp_mock["drop_posts"]
            return HTTP.Response(504, "gateway timeout")
        end
        for order ∈ rp_mock["orders"]
            if order["client_order_id"] == body["client_order_id"]
                return HTTP.Response(422, """{"code":40010001,"message":"client_order_id must be unique"}""")
            end
        end
        if string(get(body, "symbol", "")) in rp_mock["refuse_symbols"]
            return HTTP.Response(403, """{"code":40310000,"message":"insufficient buying power, the order needs more cash"}""")
        end
        order = rp_order_from_body(body)
        push!(rp_mock["orders"], order)
        return HTTP.Response(200, JSON3.write(order))
    elseif path == "/v2/orders:by_client_order_id"
        for order ∈ rp_mock["orders"]
            if order["client_order_id"] == get(query, "client_order_id", "")
                return HTTP.Response(200, JSON3.write(order))
            end
        end
        return HTTP.Response(404, """{"code":40410000,"message":"order not found"}""")
    elseif startswith(path, "/v2/orders/")
        id = String(split(path, "/")[end])
        order = rp_find(id)
        if isnothing(order)
            return HTTP.Response(404, """{"code":40410000,"message":"order not found"}""")
        end
        if request.method == "DELETE"
            if order["client_order_id"] in rp_mock["refuse_cancel"]
                return HTTP.Response(422, """{"code":42210000,"message":"order is already in filled state"}""")
            end
            order["status"] = "pending_cancel"
            return HTTP.Response(204, "")
        elseif request.method == "PATCH"
            body = JSON3.read(String(request.body), Dict{String,Any})
            push!(rp_mock["patches"], body)
            if rp_mock["refuse_replace"]
                return HTTP.Response(422, """{"code":42210000,"message":"order is not replaceable"}""")
            end
            order["status"] = "replaced"
            new_order = deepcopy(order)
            new_order["id"] = "00000000-0000-0000-0000-" * lpad(string(length(rp_mock["orders"]) + 1), 12, "0")
            new_order["client_order_id"] = body["client_order_id"]
            new_order["limit_price"] = body["limit_price"]
            new_order["status"] = "accepted"
            new_order["filled_qty"] = "0"
            push!(rp_mock["orders"], new_order)
            return HTTP.Response(200, JSON3.write(new_order))
        end

        # A read of one order. A pending cancel finishes after cancel_after reads, with the fill the test set -
        rp_mock["polls"][id] = get(rp_mock["polls"], id, 0) + 1
        if haskey(rp_mock["read_fills"], order["client_order_id"]) && !(order["status"] in rp_done)
            (read_number, filled) = rp_mock["read_fills"][order["client_order_id"]]
            if rp_mock["polls"][id] >= read_number && order["status"] != "pending_cancel"
                order["filled_qty"] = string(filled)
                order["status"] = "partially_filled"
            end
        end
        if order["status"] == "pending_cancel" && rp_mock["cancel_after"] >= 0 && rp_mock["polls"][id] > rp_mock["cancel_after"]
            order["status"] = "canceled"
            if haskey(rp_mock["cancel_fills"], order["client_order_id"])
                order["filled_qty"] = string(rp_mock["cancel_fills"][order["client_order_id"]])
            end
        end
        return HTTP.Response(200, JSON3.write(order))
    end

    # The account, the positions, the activities, and the corporate actions -
    if path == "/v2/account"
        return HTTP.Response(200, rp_account_text())
    elseif path == "/v2/positions"
        return HTTP.Response(200, rp_positions_text())
    elseif startswith(path, "/v2/account/activities/")
        return HTTP.Response(200, "[]")
    elseif path == "/v1/corporate-actions"
        return HTTP.Response(200, """{"corporate_actions":{},"next_page_token":null}""")
    end

    # The market data -
    if path == "/v2/stocks/trades/latest"
        trades = Dict{String,Any}()
        for symbol ∈ symbols
            if symbol == "SPY" && rp_mock["no_spy_trade"]
                continue
            end
            trades[symbol] = Dict{String,Any}("p" => rp_trade(rp_column[symbol], rp_mock["day"]), "s" => 100, "t" => stamp,
                "x" => "V", "c" => ["@"], "i" => 0, "z" => "C")
        end
        return HTTP.Response(200, JSON3.write(Dict("trades" => trades)))
    elseif path == "/v2/stocks/quotes/latest"
        quotes = Dict{String,Any}()
        for symbol ∈ symbols
            p = rp_trade(rp_column[symbol], rp_mock["day"])
            quotes[symbol] = Dict{String,Any}("ap" => p + 0.01, "as" => 100, "ax" => "V", "bp" => p - 0.01, "bs" => 100,
                "bx" => "V", "c" => ["R"], "t" => stamp, "z" => "C")
        end
        return HTTP.Response(200, JSON3.write(Dict("quotes" => quotes)))
    elseif path == "/v2/stocks/bars"
        return HTTP.Response(200, rp_bars_text(symbols, query))
    elseif path == "/v2/options/contracts"
        return HTTP.Response(200, rp_contracts_text(query))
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

# Alpaca's record of the orders of a ticket: each order whose tag is not in skip fills in full at its limit price, or
# at the mock's price for a market order. A fill changes the mock's positions and cash -
function rp_place_ticket!(toml_path::String; skip::Vector{String} = String[])
    ticket = TOML.parsefile(toml_path)
    for entry ∈ get(ticket, "orders", [])
        if entry["tag"] in skip
            continue
        end
        quantity = Float64(entry["qty"])
        (symbol, side, multiplier, position) = (entry["symbol"], entry["side"], 1.0, entry["symbol"])
        if entry["asset"] == "option"
            leg = entry["legs"][1]
            (symbol, side, multiplier, position) = (leg["symbol"], leg["side"], 100.0, leg["symbol"])
            quantity = quantity * leg["ratio"]
        elseif entry["asset"] == "crypto"
            position = "USDGUSD"
        end
        price = haskey(entry, "limit_price") ? abs(Float64(entry["limit_price"])) : rp_value(position, 1.0) / multiplier
        body = Dict{String,Any}("client_order_id" => entry["tag"], "qty" => string(quantity), "type" => get(entry, "type", "limit"),
            "time_in_force" => entry["time_in_force"], "symbol" => symbol, "side" => side)
        order = rp_order_from_body(body)
        order["status"] = "filled"
        order["filled_qty"] = string(quantity)
        order["filled_avg_price"] = string(price)
        sign = side == "buy" ? 1.0 : -1.0
        rp_mock["positions"][position] = get(rp_mock["positions"], position, 0.0) + sign * quantity
        if rp_mock["positions"][position] == 0.0
            delete!(rp_mock["positions"], position)
        end
        rp_mock["cash"] -= sign * quantity * multiplier * price
        push!(rp_mock["orders"], order)
    end
    return nothing
end

# The server and its client -
(rp_server, rp_client) = let
    server = with_logger(NullLogger()) do
        Alpaca.HTTP.serve!(rp_respond, "127.0.0.1", 0; listenany = true)
    end
    url = "http://127.0.0.1:$(Alpaca.HTTP.port(server))/v2"
    (server, Alpaca.AlpacaClient(url, url, "TEST", "TEST"))
end;
