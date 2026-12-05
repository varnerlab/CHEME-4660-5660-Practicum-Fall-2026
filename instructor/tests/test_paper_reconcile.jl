# Offline tests of the paper mode, part 2 (src/Paper.jl and alpaca-mcp/): reconcile!, update_ledger!, the fresh-account
# refusal, the weekly-options refusal of a wheel fund, the state file, paper_run up to the fund's orders, and the
# position_intent arguments of the bundled MCP server.
#
# The tests need no network and no credentials. The order, account, position, activity, and corporate-action fixtures
# in fixtures/ are hand-written in Alpaca's format, with zeros for every identifier and account number. Each fixture
# becomes the same DataFrame that api returns, through Alpaca.jl's own response handler, or a local mock server
# answers with it. The end-to-end run of paper_run through fund_orders and check_orders is in test_paper_run.jl.
import Alpaca
using DataFrames, TOML, Logging, CSV

# The fixtures, as text and as the DataFrame that api returns for a model type -
reconcile_fixtures = joinpath(@__DIR__, "fixtures");
function reconcile_text(name::String)::String
    return read(joinpath(reconcile_fixtures, name), String);
end
function reconcile_fixture(model::Type, name::String)::DataFrame
    return Alpaca._default_handler(model, reconcile_text(name));
end

# Start a mock of Alpaca that answers each request with respond(request), and return the server and a client -
function reconcile_mock(respond::Function)
    HTTP = Alpaca.HTTP
    server = with_logger(NullLogger()) do
        HTTP.serve!(respond, "127.0.0.1", 0; listenany = true)
    end
    url = "http://127.0.0.1:$(HTTP.port(server))/v2"
    return (server, Alpaca.AlpacaClient(url, url, "TEST", "TEST"))
end
function reconcile_stop(server)
    with_logger(NullLogger()) do
        close(server)
    end
end

# The path of a request without its query -
reconcile_path(request) = String(split(request.target, "?")[1])

# The message of the error that f() throws, or "" when it throws none -
function reconcile_message(f::Function)::String
    try
        f()
    catch e
        return sprint(showerror, e)
    end
    return ""
end

reconcile_empty_positions = Alpaca._default_handler(Alpaca.MyPositionsEndpointModel, "[]");
reconcile_no_orders = Alpaca._default_handler(Alpaca.MyOrdersEndpointModel, "[]");
reconcile_universe = load_universe(joinpath(_ROOT, "data", "universe.csv"));

# A ticket of seven orders on November 24, in the format write_ticket writes. Alpaca's fixtures hold six of them: a
# stock order that filled 4 of 10 shares, a stock order that filled, a put still open, a spread that filled, a USDG
# order that filled while the run tried to cancel it, and a sale whose quantity the assistant changed from 100 to 120.
# The seventh order (XLE) never reached Alpaca -
function reconcile_ticket(dir::String)
    stock(tag, symbol, side, qty) = Dict{String,Any}("tag" => tag, "asset" => "stock", "symbol" => symbol, "side" => side,
        "qty" => qty, "type" => "limit", "limit_price" => 1.0, "time_in_force" => "day", "tool" => "submit_order",
        "reason" => "equity sleeve")
    put = Dict{String,Any}("tag" => "prac-20261124-03", "asset" => "option", "symbol" => "SPY", "side" => "sell", "qty" => 1,
        "type" => "limit", "limit_price" => 1.11, "time_in_force" => "day", "tool" => "submit_option_order",
        "reason" => "cash-secured put", "intent" => "open",
        "legs" => [Dict{String,Any}("symbol" => "SPY261218P00575000", "side" => "sell", "ratio" => 1)])
    spread = Dict{String,Any}("tag" => "prac-20261124-04", "asset" => "option", "symbol" => "AAPL", "side" => "sell",
        "qty" => 1, "type" => "limit", "limit_price" => -2.84, "time_in_force" => "day", "tool" => "submit_option_order",
        "reason" => "bear call spread", "intent" => "open",
        "legs" => [Dict{String,Any}("symbol" => "AAPL261218C00355000", "side" => "sell", "ratio" => 1),
            Dict{String,Any}("symbol" => "AAPL261218C00360000", "side" => "buy", "ratio" => 1)])
    usdg = Dict{String,Any}("tag" => "prac-20261124-05", "asset" => "crypto", "symbol" => "USDG/USD", "side" => "buy",
        "qty" => 10, "type" => "limit", "limit_price" => 1.0, "time_in_force" => "gtc", "tool" => "submit_crypto_order",
        "reason" => "fixed income sleeve")
    orders = [stock("prac-20261124-01", "SPY", "buy", 10), stock("prac-20261124-02", "TLT", "buy", 50), put, spread, usdg,
        stock("prac-20261124-06", "AAPL", "sell", 100), stock("prac-20261124-07", "XLE", "buy", 3)]
    ticket = Dict{String,Any}("date" => Date(2026, 11, 24), "number" => 1, "notes" => String[], "orders" => orders)
    open(joinpath(dir, "ticket-2026-11-24.toml"), "w") do io
        TOML.print(io, ticket; sorted = true)
    end

    # A ticket of November 25 that has not been placed yet -
    later = Dict{String,Any}("date" => Date(2026, 11, 25), "number" => 1, "notes" => String[],
        "orders" => [stock("prac-20261125-01", "SPY", "buy", 2)])
    open(joinpath(dir, "ticket-2026-11-25.toml"), "w") do io
        TOML.print(io, later; sorted = true)
    end
end

# ---------------------------------------------------------------------------------------------------------
# reconcile!: cancel the open practicum orders, record partial fills, and mark untagged fills.
# ---------------------------------------------------------------------------------------------------------

@testset "reconcile" begin
    HTTP = Alpaca.HTTP
    open_text = reconcile_text("orders_open.json")
    all_text = reconcile_text("orders_all.json")
    cancel_complete = Ref(false)
    targets = String[]
    deletes = String[]

    # The mock lists the open orders and all orders, cancels any order, and refuses the cancel of the USDG order, which
    # filled before the cancel arrived -
    (server, client) = reconcile_mock() do request
        push!(targets, request.target)
        path = reconcile_path(request)
        if request.method == "DELETE" && startswith(path, "/v2/orders/")
            id = String(split(path, "/")[end])
            push!(deletes, id)
            if endswith(id, "a5")
                return HTTP.Response(422, """{"code":42210000,"message":"order is already in \\"filled\\" state"}""")
            end
            return HTTP.Response(204, "")
        elseif path == "/v2/orders" && occursin("status=open", request.target)
            return HTTP.Response(200, open_text)
        elseif path == "/v2/orders" && occursin("status=all", request.target)
            return HTTP.Response(200, cancel_complete[] ? replace(all_text, "pending_cancel" => "canceled") : all_text)
        end
        return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
    end
    try
        dir = mktempdir()
        reconcile_ticket(dir)
        rows = redirect_stdout(devnull) do
            reconcile!(client, dir; today = Date(2026, 11, 25))
        end
        @test names(rows) == ["date", "tag", "symbol", "side", "ordered", "filled", "average_price", "status",
            "matched", "received", "filled_at"]
        @test eltype(rows.matched) == Bool
        @test nrow(rows) == 7
        row(tag) = rows[findfirst(==(tag), rows.tag), :]

        # 4 of 10 shares filled. The rest is canceled, and the row records the partial fill -
        r = row("prac-20261124-01")
        @test r.status == "partially_filled" && r.ordered == 10.0 && r.filled == 4.0 && r.average_price == 716.85
        @test r.matched == true && r.symbol == "SPY" && r.side == "buy" && r.date == Date(2026, 11, 24)

        # Every open order with a prac- tag is canceled. The untagged MSFT order is not, and it is not recorded while it
        # works. The refused cancel of the USDG order is no error -
        @test sort(deletes) == ["00000000-0000-0000-0000-0000000000a1", "00000000-0000-0000-0000-0000000000a3",
            "00000000-0000-0000-0000-0000000000a5"]
        @test !("00000000-0000-0000-0000-0000000000c2" in rows.tag)
        r = row("prac-20261124-05")
        @test r.status == "filled" && r.filled == 10.0 && r.matched == true && r.symbol == "USDG/USD"

        # The unfilled put has a cancel pending. Its final row waits for Alpaca -
        @test !("prac-20261124-03" in rows.tag)

        # The spread: the contract symbols and the sides of its legs, and the net price of one structure -
        r = row("prac-20261124-04")
        @test r.symbol == "AAPL261218C00355000 AAPL261218C00360000" && r.side == "sell buy"
        @test r.status == "filled" && r.ordered == 1.0 && r.filled == 1.0 && r.average_price == -2.86 && r.matched == true

        # The assistant changed the quantity: the row keeps the ticket's quantity and is not matched -
        r = row("prac-20261124-06")
        @test r.matched == false && r.ordered == 100.0 && r.filled == 120.0 && r.status == "filled"

        # The order that never reached Alpaca, and the filled order without a prac- tag -
        r = row("prac-20261124-07")
        @test r.status == "not placed" && r.matched == false && r.filled == 0.0 && r.symbol == "XLE"
        r = row("00000000-0000-0000-0000-0000000000c1")
        @test r.matched == false && r.symbol == "KO" && r.side == "buy" && r.filled == 5.0 && r.ordered == 5.0
        @test r.status == "filled" && r.date == Date(2026, 11, 24)
        @test row("prac-20261124-02").matched == true

        # The New York times Alpaca received each order and filled it, in Eastern standard time on November 24. The
        # USDG order filled the next morning, the partial fill has no fill time, and the order not placed has neither -
        r = row("prac-20261124-02")
        @test r.received == "2026-11-24 10:00:30" && r.filled_at == "2026-11-24 10:00:31"
        @test row("prac-20261124-05").filled_at == "2026-11-25 09:30:00"
        @test row("prac-20261124-01").received == "2026-11-24 10:00:00" && row("prac-20261124-01").filled_at == ""
        @test row("prac-20261124-07").received == "" && row("prac-20261124-07").filled_at == ""

        # The ticket of today is not placed yet, so it gets no row -
        @test !("prac-20261125-01" in rows.tag)

        # The second run logs the canceled put and the order of November 25, which never reached Alpaca -
        saved = CSV.read(joinpath(dir, "fills.csv"), DataFrame)
        @test nrow(saved) == 7 && names(saved) == names(rows) && eltype(saved.matched) == Bool
        cancel_complete[] = true
        again = redirect_stdout(devnull) do
            reconcile!(client, dir; today = Date(2026, 11, 26))
        end
        @test again.tag == ["prac-20261124-03", "prac-20261125-01"] && again.status == ["canceled", "not placed"]
        r = again[1, :]
        @test r.filled == 0.0 && r.average_price == 0.0 && r.matched
        @test r.symbol == "SPY261218P00575000" && r.side == "sell" && r.ordered == 1.0
        @test nrow(CSV.read(joinpath(dir, "fills.csv"), DataFrame)) == 9
        @test any(t -> occursin("status=all", t) && occursin("after=2026-11-23", t), targets)
    finally
        reconcile_stop(server)
    end
end

# Alpaca's list of orders may give a multi-leg order without its legs, with each leg as its own order or without it.
# reconcile! reads such an order by its ID, which returns the legs, and matches the spread as before.
@testset "a spread listed without its legs" begin
    HTTP = Alpaca.HTTP
    JSON3 = Alpaca.JSON3
    open_text = reconcile_text("orders_open.json")
    records = JSON3.read(reconcile_text("orders_all.json"), Vector{Dict{String,Any}})
    spread_index = findfirst(r -> r["client_order_id"] == "prac-20261124-04", records)
    spread = records[spread_index]
    by_id_text = JSON3.write(spread)
    legless = copy(spread)
    legless["legs"] = nothing
    for separate_legs ∈ (false, true)
        listed = copy(records)
        listed[spread_index] = legless
        if separate_legs
            for leg ∈ spread["legs"]
                push!(listed, Dict{String,Any}(leg))
            end
        end
        listed_text = JSON3.write(listed)
        by_id = String[]
        (server, client) = reconcile_mock() do request
            path = reconcile_path(request)
            if request.method == "DELETE"
                return HTTP.Response(204, "")
            elseif path == "/v2/orders" && occursin("status=open", request.target)
                return HTTP.Response(200, open_text)
            elseif path == "/v2/orders"
                return HTTP.Response(200, listed_text)
            elseif path == "/v2/orders/" * spread["id"]
                push!(by_id, path)
                return HTTP.Response(200, by_id_text)
            end
            return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
        end
        try
            dir = mktempdir()
            reconcile_ticket(dir)
            rows = redirect_stdout(devnull) do
                reconcile!(client, dir; today = Date(2026, 11, 25))
            end
            r = rows[findfirst(==("prac-20261124-04"), rows.tag), :]
            @test r.symbol == "AAPL261218C00355000 AAPL261218C00360000" && r.side == "sell buy"
            @test r.status == "filled" && r.filled == 1.0 && r.average_price == -2.86 && r.matched == true
            @test length(by_id) == 1

            # A leg listed as its own order gets no row of its own -
            @test nrow(rows) == 7
            @test !("00000000-0000-0000-0000-0000000000d1" in rows.tag) && !("00000000-0000-0000-0000-0000000000d2" in rows.tag)
        finally
            reconcile_stop(server)
        end
    end
end

# The legs of a multi-leg order match in any order.
@testset "leg order" begin
    @test leg_pairs("AAPL261218C00355000 AAPL261218C00360000", "sell buy") ==
        leg_pairs("AAPL261218C00360000 AAPL261218C00355000", "buy sell")
    @test leg_pairs("AAPL261218C00355000 AAPL261218C00360000", "sell buy") ==
        ["AAPL261218C00355000 sell", "AAPL261218C00360000 buy"]
    @test leg_pairs("AAPL261218C00355000 AAPL261218C00360000", "sell buy") !=
        leg_pairs("AAPL261218C00355000 AAPL261218C00360000", "buy sell")
    @test leg_pairs("USDG/USD", "buy") == leg_pairs("USDGUSD", "buy")

    # The ticket lists the spread's legs in the other order than Alpaca does: the spread still matches. A ticket whose
    # legs have the other sides does not -
    HTTP = Alpaca.HTTP
    all_text = reconcile_text("orders_all.json")
    (server, client) = reconcile_mock() do request
        path = reconcile_path(request)
        if path == "/v2/orders" && occursin("status=open", request.target)
            return HTTP.Response(200, "[]")
        elseif path == "/v2/orders"
            return HTTP.Response(200, all_text)
        end
        return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
    end
    try
        for (legs, expected) ∈ [((("AAPL261218C00360000", "buy"), ("AAPL261218C00355000", "sell")), true),
                (( ("AAPL261218C00360000", "sell"), ("AAPL261218C00355000", "buy")), false)]
            dir = mktempdir()
            reconcile_ticket(dir)
            path = joinpath(dir, "ticket-2026-11-24.toml")
            ticket = TOML.parsefile(path)
            for order ∈ ticket["orders"]
                if order["tag"] == "prac-20261124-04"
                    order["legs"] = [Dict{String,Any}("symbol" => l[1], "side" => l[2], "ratio" => 1) for l ∈ legs]
                end
            end
            open(path, "w") do io
                TOML.print(io, ticket; sorted = true)
            end
            rows = redirect_stdout(devnull) do
                reconcile!(client, dir; today = Date(2026, 11, 25))
            end
            r = rows[findfirst(==("prac-20261124-04"), rows.tag), :]
            @test r.matched == expected && r.symbol == "AAPL261218C00355000 AAPL261218C00360000" && r.side == "sell buy"
        end
    finally
        reconcile_stop(server)
    end
end

# ---------------------------------------------------------------------------------------------------------
# update_ledger!: distributions, dividends owed, the USDG reward, and margin interest.
# ---------------------------------------------------------------------------------------------------------

@testset "ledger" begin
    HTTP = Alpaca.HTTP
    targets = String[]

    # The account has a margin loan of USD 2,000 and holds 500 SGOV, 50 KO short, and 1,000 USDG. Alpaca lists an
    # INT activity on December 2 -
    (server, client) = reconcile_mock() do request
        push!(targets, request.target)
        path = reconcile_path(request)
        if path == "/v2/account"
            return HTTP.Response(200, reconcile_text("account_margin.json"))
        elseif path == "/v2/positions"
            return HTTP.Response(200, reconcile_text("positions_ledger.json"))
        elseif path == "/v1/corporate-actions"
            return HTTP.Response(200, reconcile_text("corporate_actions.json"))
        elseif path == "/v2/account/activities/INT"
            return HTTP.Response(200, reconcile_text("activities_int.json"))
        elseif path == "/v2/account/activities/DIV"
            return HTTP.Response(200, "[]")
        end
        return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
    end
    try
        dir = mktempdir()

        # A first run (no books.csv) books nothing and asks Alpaca for nothing -
        first_run = update_ledger!(client, dir, _SETTINGS; today = Date(2026, 12, 3))
        @test nrow(first_run) == 0 && names(first_run) == ["date", "kind", "symbol", "amount"] && isempty(targets)

        # The last run was on December 1, so the ledger books December 2 and 3 -
        CSV.write(joinpath(dir, "books.csv"), DataFrame(date = [Date(2026, 12, 1)], alpaca_equity = [46200.0],
            income = [0.0], interest = [0.0], fund_value = [46200.0]))
        rows = redirect_stdout(devnull) do
            update_ledger!(client, dir, _SETTINGS; today = Date(2026, 12, 3))
        end
        @test names(rows) == ["date", "kind", "symbol", "amount"]

        # 500 SGOV shares and a distribution of USD 0.35 per share on its ex-date -
        sgov = rows[rows.kind .== "distribution", :]
        @test nrow(sgov) == 1 && sgov.symbol[1] == "SGOV" && sgov.date[1] == Date(2026, 12, 2)
        @test isapprox(sgov.amount[1], 175.00; atol = 1e-9)

        # The short KO position owes the dividend. TLT pays, but the fund holds none, and the November SGOV payment
        # and the split fall outside the window or are not cash -
        owed = rows[rows.kind .== "dividend owed", :]
        @test nrow(owed) == 1 && owed.symbol[1] == "KO" && owed.date[1] == Date(2026, 12, 3)
        @test isapprox(owed.amount[1], -25.50; atol = 1e-9)
        @test !("TLT" in rows.symbol)

        # The USDG reward for each calendar day, and margin interest only on the day without an INT activity -
        usdg = rows[rows.kind .== "usdg reward", :]
        @test usdg.date == [Date(2026, 12, 2), Date(2026, 12, 3)] && all(usdg.symbol .== "USDG")
        @test all(isapprox.(usdg.amount, 1000.0 * 0.07 / 365.0; rtol = 1e-12))
        interest = rows[rows.kind .== "margin interest", :]
        @test interest.date == [Date(2026, 12, 3)] && isapprox(interest.amount[1], 2000.0 * 0.065 / 360.0; rtol = 1e-12)
        @test nrow(rows) == 5

        # The file, and the books that alpaca_book builds from it -
        ledger = CSV.read(joinpath(dir, "ledger.csv"), DataFrame)
        @test nrow(ledger) == 5
        book = alpaca_book(reconcile_fixture(Alpaca.MyAccountEndpointModel, "account_margin.json"),
            reconcile_fixture(Alpaca.MyPositionsEndpointModel, "positions_ledger.json"), ledger, reconcile_universe.ticker)
        @test isapprox(book.income, 175.0 - 25.5 + 2 * 1000.0 * 0.07 / 365.0; rtol = 1e-12)
        @test isapprox(book.interest, 2000.0 * 0.065 / 360.0; rtol = 1e-12)

        # The request names the held stocks and the cash dividends. A second run on the same day books nothing -
        @test any(t -> startswith(t, "/v1/corporate-actions") && occursin("SGOV", t) && occursin("cash_dividend", t), targets)
        again = redirect_stdout(devnull) do
            update_ledger!(client, dir, _SETTINGS; today = Date(2026, 12, 3))
        end
        @test nrow(again) == 0
        @test nrow(CSV.read(joinpath(dir, "ledger.csv"), DataFrame)) == 5
    finally
        reconcile_stop(server)
    end
end

# The ledger counts each day of interest and each distribution once, when Alpaca books some of them itself.
# Each case runs update_ledger! day after day, as paper_run does, while the mock's INT and DIV activities change.
# ---------------------------------------------------------------------------------------------------------

# The INT activities on the given dates, and the DIV activities of the given (date, symbol) pairs, as Alpaca lists them -
function guard_interest_text(dates::Vector{String})::String
    items = ["""{"id":"$(replace(d, "-" => ""))000000000::00000000-0000-0000-0000-000000000000","activity_type":"INT",""" *
        """"date":"$(d)","net_amount":"-0.36","description":"Margin interest","status":"executed"}""" for d ∈ dates]
    return "[" * join(items, ",") * "]"
end
function guard_dividend_text(entries::Vector{Tuple{String,String}})::String
    items = ["""{"id":"$(replace(d, "-" => ""))000000000::00000000-0000-0000-0000-000000000000","activity_type":"DIV",""" *
        """"date":"$(d)","net_amount":"175.00","symbol":"$(symbol)","qty":"500","per_share_amount":"0.35",""" *
        """"description":"Cash dividend","status":"executed"}""" for (d, symbol) ∈ entries]
    return "[" * join(items, ",") * "]"
end

# One run of the ledger on a day, followed by the books row that paper_run adds. Returns the new rows and the printed lines -
function guard_run!(client, dir::String, today::Date)
    out = joinpath(dir, "printed.txt")
    rows = open(out, "w") do io
        redirect_stdout(io) do
            update_ledger!(client, dir, _SETTINGS; today = today)
        end
    end
    CSV.write(joinpath(dir, "books.csv"), DataFrame(date = [today], alpaca_equity = [0.0], income = [0.0],
        interest = [0.0], fund_value = [0.0]); append = isfile(joinpath(dir, "books.csv")))
    return (rows, read(out, String))
end

# The total of the ledger rows of some kinds, and of one symbol when it is given -
function guard_total(dir::String, kinds::Vector{String}; symbol::String = "")::Float64
    ledger = CSV.read(joinpath(dir, "ledger.csv"), DataFrame; stringtype = String)
    total = 0.0
    for k ∈ 1:nrow(ledger)
        if ledger.kind[k] in kinds && (symbol == "" || ledger.symbol[k] == symbol)
            total += ledger.amount[k]
        end
    end
    return total
end

@testset "ledger guard" begin
    HTTP = Alpaca.HTTP
    interest_kinds = ["margin interest", "margin interest reversed"]
    charged = String[]
    paid = Tuple{String,String}[]
    cash = Ref("-2000.00")

    # The account of the ledger test (500 SGOV, 50 KO short, 1,000 USDG), with the cash of each case -
    (server, client) = reconcile_mock() do request
        path = reconcile_path(request)
        if path == "/v2/account"
            return HTTP.Response(200, replace(reconcile_text("account_margin.json"), "\"cash\":\"-2000.00\"" => "\"cash\":\"$(cash[])\""))
        elseif path == "/v2/positions"
            return HTTP.Response(200, reconcile_text("positions_ledger.json"))
        elseif path == "/v1/corporate-actions"
            return HTTP.Response(200, reconcile_text("corporate_actions.json"))
        elseif path == "/v2/account/activities/INT"
            return HTTP.Response(200, guard_interest_text(charged))
        elseif path == "/v2/account/activities/DIV"
            return HTTP.Response(200, guard_dividend_text(paid))
        end
        return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
    end
    day_interest = 2000.0 * 0.065 / 360.0
    try
        # Daily INT: Alpaca posts the interest of each day after the run of that day. Each run reverses the day before,
        # so the ledger keeps only the last day, which Alpaca has not charged yet -
        dir = mktempdir(); empty!(charged); empty!(paid)
        guard_run!(client, dir, Date(2026, 11, 30))                                   # the first run books nothing
        guard_run!(client, dir, Date(2026, 12, 1))
        @test guard_total(dir, interest_kinds) ≈ day_interest
        push!(charged, "2026-12-01")
        (rows, printed) = guard_run!(client, dir, Date(2026, 12, 2))
        @test occursin("Alpaca charged interest on 2026-12-01 (INT) for 2026-12-01 through 2026-12-01", printed)
        @test nrow(rows[rows.kind .== "margin interest reversed", :]) == 1
        push!(charged, "2026-12-02")
        guard_run!(client, dir, Date(2026, 12, 3))
        @test guard_total(dir, interest_kinds) ≈ day_interest                         # December 3 only
        (rows, printed) = guard_run!(client, dir, Date(2026, 12, 3))                  # a second run that day
        @test nrow(rows) == 0 && guard_total(dir, interest_kinds) ≈ day_interest

        # The reviewer's case: a Monday INT that covers the weekend leaves no weekend row -
        book = new_book(-2000.0)
        @test nrow(daily_rows(book, _SETTINGS, Date(2026, 12, 5), Date(2026, 12, 7), Date(2026, 12, 7))) == 0
        @test nrow(daily_rows(book, _SETTINGS, Date(2026, 12, 5), Date(2026, 12, 7), Date(2026, 12, 4))) == 3

        # Monday INT: Alpaca posts on business days, and the Monday activity covers Saturday, Sunday, and Monday. The
        # run of Tuesday reverses the 3 days that the run of Monday booked -
        dir = mktempdir(); empty!(charged); empty!(paid)
        guard_run!(client, dir, Date(2026, 12, 3))
        guard_run!(client, dir, Date(2026, 12, 4))                                    # Friday
        push!(charged, "2026-12-04")
        guard_run!(client, dir, Date(2026, 12, 7))                                    # Monday: books Saturday to Monday
        @test guard_total(dir, interest_kinds) ≈ 3 * day_interest
        push!(charged, "2026-12-07")
        (rows, printed) = guard_run!(client, dir, Date(2026, 12, 8))
        @test occursin("for 2026-12-05 through 2026-12-07", printed)
        @test rows.amount[rows.kind .== "margin interest reversed"] ≈ [-3 * day_interest]
        @test guard_total(dir, interest_kinds) ≈ day_interest                         # December 8 only

        # The Monday INT is already listed when the run of Monday books the weekend: no row for those days -
        dir = mktempdir(); empty!(charged); empty!(paid)
        guard_run!(client, dir, Date(2026, 12, 4))
        push!(charged, "2026-12-07")
        (rows, printed) = guard_run!(client, dir, Date(2026, 12, 7))
        @test nrow(rows[rows.kind .== "margin interest", :]) == 0 && guard_total(dir, interest_kinds) == 0.0
        @test occursin("Alpaca charged interest through 2026-12-07 (INT), so the ledger books no margin interest for " *
            "2026-12-05 through 2026-12-07.", printed)

        # Monthly INT on a USD 10,000 debit: the ledger books December 1 to 17 (USD 30.69), then Alpaca posts the month
        # on December 31. The run of January 4 reverses those 17 days and books January 1 to 4 only -
        cash[] = "-10000.00"
        month_interest = 10000.0 * 0.065 / 360.0
        dir = mktempdir(); empty!(charged); empty!(paid)
        guard_run!(client, dir, Date(2026, 11, 30))
        guard_run!(client, dir, Date(2026, 12, 17))
        @test round(guard_total(dir, interest_kinds); digits = 2) == 30.69
        push!(charged, "2026-12-31")
        (rows, printed) = guard_run!(client, dir, Date(2027, 1, 4))
        @test occursin("reverses the USD 30.69 of margin interest", printed)
        @test rows.date[rows.kind .== "margin interest"] == [Date(2027, 1, 1), Date(2027, 1, 2), Date(2027, 1, 3), Date(2027, 1, 4)]
        @test guard_total(dir, interest_kinds) ≈ 4 * month_interest
        guard_run!(client, dir, Date(2027, 1, 5))
        @test guard_total(dir, interest_kinds) ≈ 5 * month_interest                   # no second reversal
        cash[] = "-2000.00"

        # DIV after the credit: the ledger credits the SGOV distribution of December 2 and debits the KO dividend owed of
        # December 3. Then Alpaca lists both payments, and the ledger reverses each once. A DIV of November 5 pays an
        # earlier SGOV distribution, not the one of December 2 -
        dir = mktempdir(); empty!(charged); empty!(paid)
        push!(paid, ("2026-11-05", "SGOV"))
        guard_run!(client, dir, Date(2026, 12, 1))
        guard_run!(client, dir, Date(2026, 12, 3))
        @test guard_total(dir, ["distribution", "distribution reversed"]; symbol = "SGOV") ≈ 175.0
        @test guard_total(dir, ["dividend owed", "dividend owed reversed"]; symbol = "KO") ≈ -25.5
        push!(paid, ("2026-12-04", "SGOV"), ("2026-12-04", "KO"))
        (rows, printed) = guard_run!(client, dir, Date(2026, 12, 7))
        @test occursin("Alpaca paid the SGOV distribution of 2026-12-02 itself (DIV), so the ledger reverses the USD " *
            "175.00 it booked.", printed)
        @test occursin("Alpaca charged the KO dividend owed of 2026-12-03 itself (DIV)", printed)
        r = rows[rows.kind .== "distribution reversed", :]
        @test nrow(r) == 1 && r.symbol[1] == "SGOV" && r.date[1] == Date(2026, 12, 2) && r.amount[1] ≈ -175.0
        @test rows.amount[rows.kind .== "dividend owed reversed"] ≈ [25.5]
        @test guard_total(dir, ["distribution", "distribution reversed"]; symbol = "SGOV") ≈ 0.0
        @test guard_total(dir, ["dividend owed", "dividend owed reversed"]; symbol = "KO") ≈ 0.0
        (rows, printed) = guard_run!(client, dir, Date(2026, 12, 8))
        @test !any(occursin.("reversed", rows.kind)) && guard_total(dir, ["distribution", "distribution reversed"]) ≈ 0.0

        # The books read the reversed kinds: the SGOV and KO payments cancel, and the USDG reward is left -
        ledger = CSV.read(joinpath(dir, "ledger.csv"), DataFrame; stringtype = String)
        book = alpaca_book(reconcile_fixture(Alpaca.MyAccountEndpointModel, "account_margin.json"),
            reconcile_fixture(Alpaca.MyPositionsEndpointModel, "positions_ledger.json"), ledger, reconcile_universe.ticker)
        @test book.income ≈ guard_total(dir, ["usdg reward"])
        @test book.interest ≈ guard_total(dir, interest_kinds)

        # A DIV that is listed before the ledger books the distribution: the ledger books none -
        dir = mktempdir(); empty!(charged); empty!(paid)
        push!(paid, ("2026-12-02", "SGOV"))
        guard_run!(client, dir, Date(2026, 12, 1))
        (rows, printed) = guard_run!(client, dir, Date(2026, 12, 3))
        @test !("SGOV" in rows.symbol) && occursin("Alpaca paid the SGOV distribution of 2026-12-02 itself (DIV), so the " *
            "ledger books none.", printed)
        @test guard_total(dir, ["dividend owed"]; symbol = "KO") ≈ -25.5
    finally
        reconcile_stop(server)
    end
end

# ---------------------------------------------------------------------------------------------------------
# The first run needs a fresh account, and a wheel ticker needs weekly options.
# ---------------------------------------------------------------------------------------------------------

@testset "fresh account" begin
    fresh = reconcile_fixture(Alpaca.MyAccountEndpointModel, "account_fresh.json")
    ko = reconcile_fixture(Alpaca.MyPositionsEndpointModel, "positions_ko.json")
    @test fresh_account_check(fresh, reconcile_empty_positions, reconcile_no_orders, _SETTINGS) === nothing
    @test_throws ArgumentError fresh_account_check(fresh, ko, reconcile_no_orders, _SETTINGS)
    message = reconcile_message(() -> fresh_account_check(fresh, ko, reconcile_no_orders, _SETTINGS))
    @test occursin("KO", message) && occursin("PAPER-TRADING.md", message)
    @test occursin("Open a new paper account", message)
    @test occursin("100,000", message) && occursin("julia --project=. --startup-file=no run.jl paper", message)
    @test !occursin("Cancel", message)

    # Equity of at least 99% of USD 100,000 is fresh, equity above USD 100,000 is fresh, and equity 1.1% below is not -
    near = copy(fresh); near.equity .= 99_100.0
    @test fresh_account_check(near, reconcile_empty_positions, reconcile_no_orders, _SETTINGS) === nothing
    floor_equity = copy(fresh); floor_equity.equity .= 99_000.0
    @test fresh_account_check(floor_equity, reconcile_empty_positions, reconcile_no_orders, _SETTINGS) === nothing
    above = copy(fresh); above.equity .= 103_000.0
    @test fresh_account_check(above, reconcile_empty_positions, reconcile_no_orders, _SETTINGS) === nothing
    far = copy(fresh); far.equity .= 98_900.0
    @test_throws ArgumentError fresh_account_check(far, reconcile_empty_positions, reconcile_no_orders, _SETTINGS)
    @test occursin("98,900.00", reconcile_message(() -> fresh_account_check(far, reconcile_empty_positions,
        reconcile_no_orders, _SETTINGS)))

    # Open orders. An otherwise fresh account with one open MSFT order is refused, and the message says
    # to cancel it. Four open orders (one of them a put, one USDG) are counted and named, and with the KO shares the
    # message says to open a new paper account -
    open_orders = reconcile_fixture(Alpaca.MyOrdersEndpointModel, "orders_open.json")
    msft_text = Alpaca.JSON3.write([o for o ∈ Alpaca.JSON3.read(reconcile_text("orders_open.json")) if o["symbol"] == "MSFT"])
    msft_order = Alpaca._default_handler(Alpaca.MyOrdersEndpointModel, msft_text)
    @test_throws ArgumentError fresh_account_check(fresh, reconcile_empty_positions, msft_order, _SETTINGS)
    message = reconcile_message(() -> fresh_account_check(fresh, reconcile_empty_positions, msft_order, _SETTINGS))
    @test occursin("it has 1 open order (MSFT)", message) && occursin("no open orders", message)
    @test occursin("Cancel the open orders on Alpaca's paper dashboard, and run " *
        "julia --project=. --startup-file=no run.jl paper again.", message)
    @test !occursin("new paper account", message) && occursin("PAPER-TRADING.md", message)
    message = reconcile_message(() -> fresh_account_check(fresh, ko, open_orders, _SETTINGS))
    @test occursin("it holds KO, it has 4 open orders (SPY, SPY261218P00575000, USDG/USD, MSFT), and its equity", message)
    @test !occursin("Cancel the open orders", message) && occursin("Open a new paper account", message)

    # The exact message for one, two, and three problems: the equity alone, KO and the equity, and KO, the open orders,
    # and the equity -
    function fresh_text(account, positions, orders)
        try
            fresh_account_check(account, positions, orders, _SETTINGS)
        catch e
            return e.msg
        end
        return ""
    end
    needs = "The first paper run needs an account with no positions, no open orders, and equity of at least USD " *
        "99,000.00. "
    new_account = "Open a new paper account on Alpaca's paper dashboard, which starts with USD 100,000, copy its API " *
        "keys into your credentials file, and run julia --project=. --startup-file=no run.jl paper again. " *
        "PAPER-TRADING.md shows each step."
    @test fresh_text(far, reconcile_empty_positions, reconcile_no_orders) ==
        "The paper account is not fresh: its equity is USD 98,900.00. " * needs * new_account
    @test fresh_text(fresh, ko, reconcile_no_orders) ==
        "The paper account is not fresh: it holds KO, and its equity is USD 100,000.00. " * needs * new_account
    @test fresh_text(fresh, reconcile_empty_positions, msft_order) ==
        "The paper account is not fresh: it has 1 open order (MSFT), and its equity is USD 100,000.00. " * needs *
        "Cancel the open orders on Alpaca's paper dashboard, and run " *
        "julia --project=. --startup-file=no run.jl paper again. " *
        "PAPER-TRADING.md shows each step."
    @test fresh_text(fresh, ko, open_orders) ==
        "The paper account is not fresh: it holds KO, it has 4 open orders (SPY, SPY261218P00575000, USDG/USD, MSFT), " *
        "and its equity is USD 100,000.00. " * needs * new_account

    # paper_run on a first run, with the KO shares of an earlier demo still in the account, stops with the steps to
    # open a new paper account before it writes a ticket or the books -
    HTTP = Alpaca.HTTP
    (server, client) = reconcile_mock() do request
        path = reconcile_path(request)
        if path == "/v2/orders"
            return HTTP.Response(200, "[]")
        elseif path == "/v2/account"
            return HTTP.Response(200, reconcile_text("account_fresh.json"))
        elseif path == "/v2/positions"
            return HTTP.Response(200, reconcile_text("positions_ko.json"))
        end
        return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
    end
    try
        dir = mktempdir()
        fund = (name = "test fund", options = "covered_calls", option_tickers = ["KO"], estimates = "fixed")
        caught = nothing
        try
            redirect_stdout(devnull) do
                paper_run(fund, _SETTINGS; send = false, client = client, dir = dir, today = Date(2026, 11, 30))
            end
        catch e
            caught = e
        end
        @test caught isa ArgumentError && occursin("PAPER-TRADING.md", caught.msg) && occursin("KO", caught.msg)
        @test !isfile(joinpath(dir, "books.csv"))
        @test !any(name -> startswith(name, "ticket-"), readdir(dir))
    finally
        reconcile_stop(server)
    end

    # paper_run on a first run in a fresh account with an open MSFT order stops with the cancel step -
    (server, client) = reconcile_mock() do request
        path = reconcile_path(request)
        if path == "/v2/orders" && occursin("status=open", request.target)
            return HTTP.Response(200, msft_text)
        elseif path == "/v2/account"
            return HTTP.Response(200, reconcile_text("account_fresh.json"))
        elseif path == "/v2/positions"
            return HTTP.Response(200, "[]")
        end
        return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
    end
    try
        dir = mktempdir()
        fund = (name = "test fund", options = "none", option_tickers = String[], estimates = "fixed")
        caught = nothing
        try
            redirect_stdout(devnull) do
                paper_run(fund, _SETTINGS; send = false, client = client, dir = dir, today = Date(2026, 11, 30))
            end
        catch e
            caught = e
        end
        @test caught isa ArgumentError && occursin("open order (MSFT)", caught.msg) && occursin("Cancel", caught.msg)
        @test !isfile(joinpath(dir, "books.csv")) && !any(name -> startswith(name, "ticket-"), readdir(dir))
    finally
        reconcile_stop(server)
    end
end

@testset "weekly options" begin
    HTTP = Alpaca.HTTP
    targets = String[]
    weekly = """{"option_contracts":[{"id":"00000000-0000-0000-0000-000000000000","symbol":"SPY261127P00575000",""" *
        """"status":"active","tradable":true,"expiration_date":"2026-11-27","underlying_symbol":"SPY","type":"put",""" *
        """"strike_price":"575"}],"next_page_token":null}"""
    none = """{"option_contracts":[],"next_page_token":null}"""

    # SPY lists a contract that expires in 2 days, and KO lists none in the next 10 days -
    (server, client) = reconcile_mock() do request
        push!(targets, request.target)
        path = reconcile_path(request)
        if path == "/v2/options/contracts" && occursin("underlying_symbols=SPY", request.target)
            return HTTP.Response(200, weekly)
        elseif path == "/v2/options/contracts"
            return HTTP.Response(200, none)
        elseif path == "/v2/orders"
            return HTTP.Response(200, "[]")
        elseif path == "/v2/account"
            return HTTP.Response(200, reconcile_text("account_fresh.json"))
        elseif path == "/v2/positions"
            return HTTP.Response(200, "[]")
        end
        return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
    end
    try
        spy_wheel = (name = "spy wheel", options = "wheel", option_tickers = ["SPY"], estimates = "fixed")
        ko_wheel = (name = "ko wheel", options = "wheel", option_tickers = ["SPY", "KO"], estimates = "fixed")
        calls = (name = "covered calls", options = "covered_calls", option_tickers = ["KO"], estimates = "fixed")
        @test weekly_options_check(client, spy_wheel, Date(2026, 11, 25)) === nothing
        @test any(t -> occursin("expiration_date_gte=2026-11-25", t) && occursin("expiration_date_lte=2026-12-05", t), targets)
        @test_throws ArgumentError weekly_options_check(client, ko_wheel, Date(2026, 11, 25))
        message = reconcile_message(() -> weekly_options_check(client, ko_wheel, Date(2026, 11, 25)))
        @test occursin("choose a ticker with true in the weekly_options column", message) && occursin("KO", message)

        # A fund without the wheel asks Alpaca for nothing -
        count = length(targets)
        @test weekly_options_check(client, calls, Date(2026, 11, 25)) === nothing && length(targets) == count

        # paper_run refuses the KO wheel on a fresh account, before it writes a ticket -
        dir = mktempdir()
        caught = nothing
        try
            redirect_stdout(devnull) do
                paper_run(ko_wheel, _SETTINGS; send = false, client = client, dir = dir, today = Date(2026, 11, 25))
            end
        catch e
            caught = e
        end
        @test caught isa ArgumentError && occursin("choose a ticker with true in the weekly_options column", caught.msg)
        @test !isfile(joinpath(dir, "books.csv")) && !any(name -> startswith(name, "ticket-"), readdir(dir))
    finally
        reconcile_stop(server)
    end
end

# The paper view leaves out a ticker for which Alpaca returns no data, unless the fund needs that ticker.
@testset "paper view drops" begin
    HTTP = Alpaca.HTTP
    JSON3 = Alpaca.JSON3
    trades = JSON3.read(reconcile_text("latest_trades.json"), Dict{String,Any})["trades"]
    bars = JSON3.read(reconcile_text("bars.json"), Dict{String,Any})["bars"]
    contracts = reconcile_text("spy_contracts.json")
    refused = String[]
    status = Ref(400)
    targets = String[]

    # The mock answers with the recorded market data of the requested symbols (AAPL, SPY, TLT, SGOV), and has no data
    # for KO. A request that names a refused symbol is refused whole, as Alpaca refuses an invalid symbol -
    (server, client) = reconcile_mock() do request
        push!(targets, request.target)
        path = reconcile_path(request)
        query = HTTP.URIs.queryparams(HTTP.URI(request.target))
        symbols = split(get(query, "symbols", ""), ",")
        for symbol ∈ symbols
            if symbol in refused
                return HTTP.Response(status[], """{"code":40010001,"message":"invalid symbol: $(symbol)"}""")
            end
        end
        if path == "/v2/stocks/trades/latest"
            return HTTP.Response(200, JSON3.write(Dict("trades" => Dict(s => trades[s] for s ∈ symbols if haskey(trades, s)))))
        elseif path == "/v2/stocks/bars"
            return HTTP.Response(200, JSON3.write(Dict("bars" => Dict(s => bars[s] for s ∈ symbols if haskey(bars, s)),
                "next_page_token" => nothing)))
        elseif path == "/v2/options/contracts"
            return HTTP.Response(200, contracts)
        end
        return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
    end
    try
        # MSFT is refused and KO has no data: the view leaves both out with one note, and the run goes on -
        push!(refused, "MSFT")
        notes = String[]
        v = paper_view(client, _SETTINGS, "fixed", ["AAPL", "KO", "MSFT"]; required = ["AAPL"], notes = notes)
        @test v.tickers == ["AAPL", "SPY", "TLT", "SGOV", "USDG"] && v.date == Date(2026, 11, 25)
        @test v.close[1] == 355.47 && v.close[2] == 716.92
        @test notes == ["Alpaca returned no data for 2 tickers, so today's view leaves them out: KO, MSFT."]
        @test any(t -> startswith(t, "/v2/stocks/trades/latest") && occursin("symbols=MSFT&", t * "&"), targets)

        # One ticker left out gets a note of its own -
        empty!(notes)
        v = paper_view(client, _SETTINGS, "fixed", ["AAPL", "KO"]; required = ["AAPL"], notes = notes)
        @test v.tickers == ["AAPL", "SPY", "TLT", "SGOV", "USDG"]
        @test notes == ["Alpaca returned no data for KO, so today's view leaves KO out."]

        # A ticker the fund needs stops the run with a message that names it: KO has no bar, MSFT is refused -
        message = reconcile_message(() -> paper_view(client, _SETTINGS, "fixed", ["AAPL", "KO"]; required = ["KO"]))
        @test occursin("The paper view needs KO", message) && occursin("no daily bar of KO", message)
        message = reconcile_message(() -> paper_view(client, _SETTINGS, "fixed", ["MSFT"]; required = ["MSFT"]))
        @test occursin("The paper view needs MSFT", message) && occursin("invalid symbol: MSFT", message)

        # An overlapping bar cannot supply today's price when the ticker has no latest trade -
        aapl_trade = pop!(trades, "AAPL")
        empty!(notes)
        v = paper_view(client, _SETTINGS, "fixed", ["AAPL"]; notes = notes)
        @test !("AAPL" in v.tickers)
        @test notes == ["Alpaca returned no data for AAPL, so today's view leaves AAPL out."]
        message = reconcile_message(() -> paper_view(client, _SETTINGS, "fixed", ["AAPL"]; required = ["AAPL"]))
        @test occursin("no latest trade of AAPL", message)
        trades["AAPL"] = aapl_trade

        # SPY is always needed, for the market signals -
        push!(refused, "SPY")
        message = reconcile_message(() -> paper_view(client, _SETTINGS, "fixed", ["AAPL"]))
        @test occursin("The paper view needs SPY", message) && occursin("invalid symbol: SPY", message)

        # A refusal that is not about a ticker, such as the keys (401), stops the run as before -
        empty!(refused); push!(refused, "MSFT"); status[] = 401
        @test_throws PaperRequestError paper_view(client, _SETTINGS, "fixed", ["AAPL", "MSFT"])
        status[] = 400

        # A ticker outside the universe is refused before any request -
        count = length(targets)
        @test_throws ArgumentError paper_view(client, _SETTINGS, "fixed", ["AAPL", "NOPE"])
        @test length(targets) == count
    finally
        reconcile_stop(server)
    end

    # The tickers the view cannot leave out: SPY, the fund's tickers, its option tickers, its fixed income ticker, and
    # the stocks and ETFs the account holds. USDG has no stock data -
    held = reconcile_fixture(Alpaca.MyPositionsEndpointModel, "positions_ledger.json")
    fund = (tickers = ["AAPL", "SPY"], option_tickers = ["MSFT"], fixed_income = "TLT")
    @test required_tickers(fund, held) == ["SPY", "AAPL", "MSFT", "TLT", "SGOV", "KO"]
    fund = (tickers = String[], option_tickers = String[], fixed_income = "USDG")
    @test required_tickers(fund, reconcile_empty_positions) == ["SPY"]
end

# ---------------------------------------------------------------------------------------------------------
# A log of an earlier release, without the time columns, gets them when the paper command adds a row.
# ---------------------------------------------------------------------------------------------------------

@testset "log of an earlier release" begin
    dir = mktempdir()

    # books.csv of release 2026.2: five columns, and a fund value written with many digits -
    path = joinpath(dir, "books.csv")
    write(path, "date,alpaca_equity,income,interest,fund_value\n2026-12-03,100000.0,0.0,0.0,100000.123456789\n")
    append_log(path, DataFrame(date = [Date(2026, 12, 4)], alpaca_equity = [100100.0], income = [1.5],
        interest = [0.0], fund_value = [100101.5], written = ["2026-12-04 10:42:13"]))
    lines = readlines(path)
    @test lines == ["date,alpaca_equity,income,interest,fund_value,written",
        "2026-12-03,100000.0,0.0,0.0,100000.123456789,", "2026-12-04,100100.0,1.5,0.0,100101.5,2026-12-04 10:42:13"]
    books = read_log(path)
    @test books.written == ["", "2026-12-04 10:42:13"] && books.date == [Date(2026, 12, 3), Date(2026, 12, 4)]

    # A second row goes at the end without a second rewrite -
    append_log(path, DataFrame(date = [Date(2026, 12, 5)], alpaca_equity = [100200.0], income = [1.5],
        interest = [0.0], fund_value = [100201.5], written = ["2026-12-05 11:00:00"]))
    @test length(readlines(path)) == 4 && readlines(path)[1:3] == lines

    # A column added by hand stops the command with a message that names the column -
    hand = joinpath(dir, "fills.csv")
    write(hand, "date,tag,note\n2026-12-03,prac-20261203-01,mine\n")
    @test_throws ArgumentError append_log(hand, DataFrame(date = [Date(2026, 12, 4)], tag = ["prac-20261204-01"]))
    message = reconcile_message(() -> append_log(hand, DataFrame(date = [Date(2026, 12, 4)], tag = ["x"])))
    @test occursin("has the column note, which the paper command does not write", message)
    @test readlines(hand) == ["date,tag,note", "2026-12-03,prac-20261203-01,mine"]
end

# ---------------------------------------------------------------------------------------------------------
# The state file of the fund between runs.
# ---------------------------------------------------------------------------------------------------------

@testset "state file" begin
    dir = mktempdir()
    @test load_state(dir) == Dict{String,Any}()

    # The keys of the menu composer, the running estimates (six sums for each ticker), and other values. Each
    # entry comes back with the same value and the same Julia type -
    state = Dict{String,Any}("ξ_history" => [0.12, -0.05, 0.31], "wheel_stage" => Dict{String,String}("KO" => "sell put",
            "SPY" => "hold call"), "ewls" => Dict{String,Vector{Float64}}("AAPL" => [1.0, 0.1, 0.2, 0.3, 0.4, 0.5]),
        "pick_days" => [Date(2026, 11, 30), Date(2026, 12, 29)], "count" => 3, "weight" => 0.5, "turned" => true,
        "name" => "fund A", "empty" => Float64[], "no_stages" => Dict{String,String}(), "day" => Date(2026, 11, 30),
        "mixed" => Dict{String,Any}("a" => 1, "b" => "two", "c" => [3.0]), "nan" => NaN)
    save_state(dir, state)
    @test isfile(joinpath(dir, "state.toml"))
    back = load_state(dir)
    @test sort(collect(keys(back))) == sort(collect(keys(state)))
    for name ∈ keys(state)
        @test typeof(back[name]) == typeof(state[name]) && isequal(back[name], state[name])
    end
    @test back["ξ_history"] isa Vector{Float64} && back["wheel_stage"] isa Dict{String,String}

    # The fund adds a value, and the next run reads it back -
    push!(back["ξ_history"], 0.07)
    back["wheel_stage"]["AAPL"] = "sell call"
    save_state(dir, back)
    again = load_state(dir)
    @test again["ξ_history"] == [0.12, -0.05, 0.31, 0.07] && again["wheel_stage"]["AAPL"] == "sell call"

    # A value that the file cannot hold is refused with its name, and the old file stays -
    @test_throws ArgumentError save_state(dir, Dict{String,Any}("count" => 4, "weights" => [1.0 2.0; 3.0 4.0]))
    @test occursin("weights", reconcile_message(() -> save_state(dir, Dict{String,Any}("weights" => [1.0 2.0; 3.0 4.0]))))
    @test load_state(dir)["count"] == 3

    # An entry edited by hand so that it no longer fits its type is refused with its name -
    text = replace(read(joinpath(dir, "state.toml"), String), "count = 3" => "count = \"three\"")
    write(joinpath(dir, "state.toml"), text)
    @test occursin("count", reconcile_message(() -> load_state(dir)))
end

# ---------------------------------------------------------------------------------------------------------
# Every option order of the ticket names the position_intent of each leg, and the bundled MCP
# server sends the same Alpaca request bodies as run.jl paper --send.
# ---------------------------------------------------------------------------------------------------------

# The bundled server, loaded once, from this repository's environment -
if !isdefined(Main, :AlpacaMCP)
    include(joinpath(_ROOT, "alpaca-mcp", "src", "AlpacaMCP.jl"))
end

# The tool name and the JSON arguments of each order section of a ticket's Markdown file -
function reconcile_tool_calls(md::String)::Vector{Tuple{String,String}}
    calls = Tuple{String,String}[]
    for m ∈ eachmatch(r"Tool: `(\w+)`\n\n```json\n(.*?)\n```"s, md)
        push!(calls, (String(m.captures[1]), String(m.captures[2])))
    end
    return calls
end

@testset "ticket intents" begin
    quotes = quote_table(Alpaca._default_handler(Alpaca.MyStockLatestQuotesEndpointModel, reconcile_text("latest_quotes.json")),
        Alpaca._default_handler(Alpaca.MyStockLatestTradesEndpointModel, reconcile_text("latest_trades.json")),
        Alpaca._default_handler(Alpaca.MyOptionSnapshotsEndpointModel, reconcile_text("option_snapshots.json")))
    d18 = Date(2026, 12, 18)

    # The books are short one SPY put and short the AAPL spread, so the ticket buys back the put and closes the spread -
    book = new_book(100_000.0)
    push!(book.options, OptionPosition("SPY", :put, 575.0, d18, -1))
    push!(book.options, OptionPosition("AAPL", :call, 355.0, d18, -2))
    push!(book.options, OptionPosition("AAPL", :call, 360.0, d18, 2))
    orders = [Order(:option, "SPY", :buy, 1.0, [Leg("SPY", :put, 575.0, d18, :buy, 1)], "", "buy back the put"),
        Order(:option, "AAPL", :buy, 2.0, [Leg("AAPL", :call, 360.0, d18, :sell, 1), Leg("AAPL", :call, 355.0, d18, :buy, 1)],
            "", "close the bear call spread")]
    (toml_path, md_path) = write_ticket(orders, Date(2026, 11, 27), mktempdir(), book, quotes)
    entries = TOML.parsefile(toml_path)["orders"]
    @test [e["tool"] for e ∈ entries] == ["submit_option_order", "submit_option_order"]
    @test [e["intent"] for e ∈ entries] == ["close", "close"]
    md = read(md_path, String)
    @test occursin("\"position_intent\": \"buy_to_close\"", md) && occursin("\"position_intent\": \"sell_to_close\"", md)
    @test !occursin("--send", md) && length(reconcile_tool_calls(md)) == 2
    @test !occursin("only opens", md) && !occursin("only open", md)
end

@testset "mcp position_intent" begin
    HTTP = Alpaca.HTTP
    JSON3 = Alpaca.JSON3
    template = reconcile_text("order.json")
    bodies = Dict{String,Any}[]

    # The mock records each order body and answers with the order fixture -
    (server, client) = reconcile_mock() do request
        if request.method == "POST" && reconcile_path(request) == "/v2/orders"
            body = JSON3.read(String(request.body), Dict{String,Any})
            push!(bodies, body)
            return HTTP.Response(200, replace(template, "CLIENT_ORDER_ID" => string(get(body, "client_order_id", "none")),
                "SYMBOL" => string(get(body, "symbol", ""))))
        end
        return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
    end
    try
        mcp = AlpacaMCP.build_alpaca_server(Dict{String,Any}("client" => client, "key" => "TEST", "secret" => "TEST"))
        function call_tool(name::String, arguments::AbstractDict)
            message = Dict{String,Any}("jsonrpc" => "2.0", "id" => 1, "method" => "tools/call",
                "params" => Dict{String,Any}("name" => name, "arguments" => arguments))
            return AlpacaMCP.process_message(mcp, JSON3.write(message))["result"]
        end
        tool_error(result) = result["isError"] == true ? result["content"][1]["text"] : ""

        # Two tickets. The first opens: a stock, a put, a spread, and USDG. The second closes: it buys back the put,
        # and it closes the spread -
        quotes = quote_table(Alpaca._default_handler(Alpaca.MyStockLatestQuotesEndpointModel, reconcile_text("latest_quotes.json")),
            Alpaca._default_handler(Alpaca.MyStockLatestTradesEndpointModel, reconcile_text("latest_trades.json")),
            Alpaca._default_handler(Alpaca.MyOptionSnapshotsEndpointModel, reconcile_text("option_snapshots.json")))
        d18 = Date(2026, 12, 18)
        opening = [Order(:stock, "SPY", :buy, 3.0, Leg[], "", "equity sleeve"),
            Order(:option, "SPY", :sell, 1.0, [Leg("SPY", :put, 575.0, d18, :sell, 1)], "", "cash-secured put"),
            Order(:option, "AAPL", :sell, 2.0, [Leg("AAPL", :call, 355.0, d18, :sell, 1), Leg("AAPL", :call, 360.0, d18, :buy, 1)],
                "", "bear call spread"),
            Order(:crypto, "USDG/USD", :buy, 10.0, Leg[], "", "fixed income sleeve")]
        held = new_book(100_000.0)
        push!(held.options, OptionPosition("SPY", :put, 575.0, d18, -1))
        push!(held.options, OptionPosition("AAPL", :call, 355.0, d18, -2))
        push!(held.options, OptionPosition("AAPL", :call, 360.0, d18, 2))
        closing = [Order(:option, "SPY", :buy, 1.0, [Leg("SPY", :put, 575.0, d18, :buy, 1)], "", "buy back the put"),
            Order(:option, "AAPL", :buy, 2.0, [Leg("AAPL", :call, 355.0, d18, :buy, 1), Leg("AAPL", :call, 360.0, d18, :sell, 1)],
                "", "close the bear call spread")]
        dir = mktempdir()
        tickets = [write_ticket(opening, Date(2026, 11, 27), dir, new_book(100_000.0), quotes),
            write_ticket(closing, Date(2026, 11, 27), dir, held, quotes)]

        # Send each ticket with --send, then place it through the MCP tools with the ticket's own arguments. Both
        # paths send the same request bodies to Alpaca. The server reads a stock or USDG quantity as a number, so it
        # sends "3.0" where the sender sends "3"; Alpaca reads both as the same decimal -
        same_quantity(body) = merge(body, Dict{String,Any}("qty" => parse(Float64, body["qty"])))
        for (toml_path, md_path) ∈ tickets
            empty!(bodies)
            redirect_stdout(devnull) do
                send_ticket(client, toml_path; confirm = false)
            end
            sent = copy(bodies)
            empty!(bodies)
            calls = reconcile_tool_calls(read(md_path, String))
            @test length(calls) == length(sent)
            for (name, arguments) ∈ calls
                @test tool_error(call_tool(name, JSON3.read(arguments, Dict{String,Any}))) == ""
            end
            @test same_quantity.(bodies) == same_quantity.(sent)
        end
        @test bodies[1]["position_intent"] == "buy_to_close" && bodies[1]["side"] == "buy" && bodies[1]["qty"] == "1"
        @test [leg["position_intent"] for leg ∈ bodies[2]["legs"]] == ["buy_to_close", "sell_to_close"]
        @test [leg["side"] for leg ∈ bodies[2]["legs"]] == ["buy", "sell"] && bodies[2]["qty"] == "2"

        # submit_option_order: a leg that closes and a leg that opens go out as one mleg order -
        empty!(bodies)
        roll = Dict{String,Any}("legs" => [
                Dict{String,Any}("symbol" => "SPY261218P00575000", "side" => "buy", "position_intent" => "buy_to_close"),
                Dict{String,Any}("symbol" => "SPY261224P00575000", "side" => "sell", "position_intent" => "sell_to_open")],
            "qty" => 1, "type" => "limit", "limit_price" => -0.25, "client_order_id" => "roll-1")
        @test tool_error(call_tool("submit_option_order", roll)) == ""
        @test bodies[1]["order_class"] == "mleg" && [leg["position_intent"] for leg ∈ bodies[1]["legs"]] == ["buy_to_close", "sell_to_open"]
        @test [leg["side"] for leg ∈ bodies[1]["legs"]] == ["buy", "sell"]

        # submit_order with a contract symbol and a position_intent sends a single option order with that intent -
        empty!(bodies)
        single = Dict{String,Any}("symbol" => "SPY261218P00575000", "side" => "buy", "qty" => 1, "type" => "limit",
            "limit_price" => 1.11, "position_intent" => "buy_to_close", "client_order_id" => "close-1")
        @test tool_error(call_tool("submit_order", single)) == ""
        @test bodies[1]["symbol"] == "SPY261218P00575000" && bodies[1]["side"] == "buy" && bodies[1]["qty"] == "1"
        @test bodies[1]["position_intent"] == "buy_to_close" && bodies[1]["limit_price"] == "1.11"

        # Arguments that do not fit are refused before any request -
        empty!(bodies)
        stock_intent = merge(single, Dict{String,Any}("symbol" => "SPY"))
        @test occursin("option contract", tool_error(call_tool("submit_order", stock_intent)))
        wrong_side = merge(single, Dict{String,Any}("position_intent" => "sell_to_close"))
        @test occursin("position_intent", tool_error(call_tool("submit_order", wrong_side)))
        notional = merge(delete!(copy(single), "qty"), Dict{String,Any}("notional" => 100.0))
        @test tool_error(call_tool("submit_order", notional)) != ""
        bad_leg = Dict{String,Any}("legs" => [Dict{String,Any}("symbol" => "SPY261218P00575000", "side" => "buy",
            "position_intent" => "sell_to_open")], "qty" => 1, "type" => "limit", "limit_price" => 1.0)
        @test occursin("position_intent", tool_error(call_tool("submit_option_order", bad_leg)))
        roll_extended = merge(roll, Dict{String,Any}("extended_hours" => true))
        @test occursin("extended_hours", tool_error(call_tool("submit_option_order", roll_extended)))
        @test isempty(bodies)

        # The schemas list the new arguments -
        listing = AlpacaMCP.process_message(mcp, JSON3.write(Dict("jsonrpc" => "2.0", "id" => 2, "method" => "tools/list")))
        tools = Dict(t["name"] => t for t ∈ listing["result"]["tools"])
        @test haskey(tools["submit_order"]["inputSchema"]["properties"], "position_intent")
        @test haskey(tools["submit_option_order"]["inputSchema"]["properties"]["legs"]["items"]["properties"], "position_intent")
    finally
        reconcile_stop(server)
    end
end

# ---------------------------------------------------------------------------------------------------------
# The bundled server reads the credentials from outside the practicum folder.
# ---------------------------------------------------------------------------------------------------------

@testset "mcp credentials" begin
    saved = get(ENV, "ALPACA_CREDENTIALS", nothing)
    try
        # The default path is ~/.alpaca/apidata.toml, the same file as paper_client -
        delete!(ENV, "ALPACA_CREDENTIALS")
        @test AlpacaMCP.credentials_path(joinpath(_ROOT, "alpaca-mcp")) == joinpath(homedir(), ".alpaca", "apidata.toml")
        ENV["ALPACA_CREDENTIALS"] = "~/elsewhere/apidata.toml"
        @test AlpacaMCP.credentials_path(joinpath(_ROOT, "alpaca-mcp")) == joinpath(homedir(), "elsewhere", "apidata.toml")

        # A file inside the practicum folder is refused before it is read -
        inside = AlpacaMCP.load_server_configuration(joinpath(_ROOT, "alpaca-mcp", "conf", "apidata.toml"); refuse_inside = _ROOT)
        @test haskey(inside, "setup_error") && occursin("inside the practicum folder", inside["setup_error"])
        @test !haskey(inside, "client")

        # A missing file names the default path and the template -
        missing_file = AlpacaMCP.load_server_configuration(joinpath(mktempdir(), "apidata.toml"); refuse_inside = _ROOT)
        @test occursin("~/.alpaca/apidata.toml", missing_file["setup_error"]) && occursin("apidata-template.toml", missing_file["setup_error"])
    finally
        if saved === nothing
            delete!(ENV, "ALPACA_CREDENTIALS")
        else
            ENV["ALPACA_CREDENTIALS"] = saved
        end
    end

    # The host configurations start the server with this repository's environment and pass ALPACA_CREDENTIALS -
    mcp_json = Alpaca.JSON3.read(read(joinpath(_ROOT, "alpaca-mcp", ".mcp.json"), String), Dict{String,Any})
    @test mcp_json["mcpServers"]["alpaca"]["args"] == ["--startup-file=no", "--project=..", "server.jl"]
    @test haskey(mcp_json["mcpServers"]["alpaca"]["env"], "ALPACA_CREDENTIALS")
    codex = TOML.parsefile(joinpath(_ROOT, "alpaca-mcp", ".codex", "config.toml"))
    @test codex["mcp_servers"]["alpaca"]["args"] == ["--startup-file=no", "--project=..", "server.jl"]
    @test codex["mcp_servers"]["alpaca"]["env_vars"] == ["ALPACA_CREDENTIALS"]
    @test !isfile(joinpath(_ROOT, "alpaca-mcp", "conf", "apidata.toml"))
    @test isfile(joinpath(_ROOT, "alpaca-mcp", "conf", "apidata-template.toml"))

    # The practicum folder has its own host configurations, so that an assistant opened there starts the
    # same server, with the same environment and the same ALPACA_CREDENTIALS -
    root_json = Alpaca.JSON3.read(read(joinpath(_ROOT, ".mcp.json"), String), Dict{String,Any})
    root_args = String.(root_json["mcpServers"]["alpaca"]["args"])
    @test root_args == ["--startup-file=no", "--project=.", "alpaca-mcp/server.jl"]
    @test root_json["mcpServers"]["alpaca"]["command"] == "julia"
    @test root_json["mcpServers"]["alpaca"]["env"] == mcp_json["mcpServers"]["alpaca"]["env"]
    root_codex = TOML.parsefile(joinpath(_ROOT, ".codex", "config.toml"))
    @test root_codex["mcp_servers"]["alpaca"]["args"] == root_args
    @test root_codex["mcp_servers"]["alpaca"]["env_vars"] == ["ALPACA_CREDENTIALS"]

    # The server starts from the practicum folder with that command, answers, and refuses a credentials file inside the
    # practicum folder. The path does not exist, and the server never reads it -
    messages = """{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18",""" *
        """"capabilities":{},"clientInfo":{"name":"test","version":"0"}}}\n""" *
        """{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_account","arguments":{}}}\n"""
    fixture_env = Dict("ALPACA_CREDENTIALS" => joinpath(_ROOT, "logs", "paper", "apidata.toml"))
    for key ∈ ("HOME", "PATH", "TMPDIR", "JULIA_DEPOT_PATH", "JULIA_LOAD_PATH", "JULIA_CPU_TARGET")
        if haskey(ENV, key)
            fixture_env[key] = ENV[key]
        end
    end
    command = setenv(Cmd(`$(Base.julia_cmd()) $(root_args)`; dir = _ROOT), fixture_env)
    output = try
        read(pipeline(command; stdin = IOBuffer(messages), stderr = devnull), String)
    catch error
        error isa InterruptException && rethrow()
        nothing
    end
    if output === nothing
        error("The MCP server subprocess failed during the offline stdio test.")
    end
    replies = [Alpaca.JSON3.read(line, Dict{String,Any}) for line ∈ split(Base.strip(output), "\n")]
    @test length(replies) == 2 && replies[1]["result"]["serverInfo"]["name"] == "alpaca-paper"
    @test replies[2]["result"]["isError"] == true
    @test occursin("inside the practicum folder", replies[2]["result"]["content"][1]["text"])
end
