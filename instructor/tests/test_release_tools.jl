# Release 2026.2 tests of the tools: the rows that the MCP order tools add to logs/paper/sent.csv, the New York time of
# the MCP server, replace_order with a credit price and a practicum tag, submit.jl and the fund report, sent.csv in the
# submission and in nightly grading, the known SHA-256 values of config/defaults.toml, and the new allowances of the
# grading lint. No test calls Alpaca: the order tools talk to a local mock of the Alpaca orders endpoints.
import Alpaca
using Test, Dates, Logging, Pkg, CSV, DataFrames;

if !isdefined(Main, :AlpacaMCP)
    include(joinpath(_ROOT, "alpaca-mcp", "src", "AlpacaMCP.jl"))
end
if !isdefined(Main, :lint_submission)
    include(joinpath(_ROOT, "instructor", "grading", "grade_night.jl"))
end

# The fund settings of the lint and submission tests, so that this file runs on its own -
const TOOLS_FUNDS = Dict(
    "standard" => """
        deploy = "fund_a"

        [fund_a]
        equity = "minimum_variance"
        equity_weight = 0.4
        tickers = ["AAPL", "APH"]
        options = "covered_calls"
        option_tickers = ["APH"]
        fixed_income = "SGOV"
        fixed_income_weight = 0.4
        """,
    "expert" => """
        deploy = "fund_a"

        [fund_a]
        design = "expert"
        [fund_a.expert_settings]
        spy_weight = 0.60
        """);

"""Stage one track file and the fund settings in a working copy, then lint them, as grade_night.jl does."""
function tools_lint(work::String, track::String, text::String, lint_names::Dict{String,Set{String}})::String
    mkpath(joinpath(work, "src"))
    mkpath(joinpath(work, "config"))
    write(joinpath(work, "src", "$(titlecase(track)).jl"), text)
    write(joinpath(work, "config", "funds.toml"), TOOLS_FUNDS[track])
    return lint_submission(work, track, lint_names)
end

"""Return an Expert helper function whose body holds `code`, for the lint tests."""
function tools_body(code::String; signature::String = "spy_share(settings::Dict)::Float64")::String
    return "\nfunction $(signature)\n    $(code);\n    return 0.0;\nend\n"
end

"""Return the JSON text of one order as Alpaca writes it, for the mock of the Alpaca orders endpoints."""
function tools_order_text(id::String, tag::String, symbol::String; side::String = "buy", qty::String = "1",
    type::String = "limit", limit_price = "1", status::String = "accepted", order_class::String = "",
    legs = nothing, filled_qty::String = "0")::String
    order = Dict{String,Any}("id" => id, "client_order_id" => tag, "created_at" => "2026-12-03T15:00:00.000000Z",
        "updated_at" => "2026-12-03T15:00:00.000000Z", "submitted_at" => "2026-12-03T15:00:00.000000Z",
        "filled_at" => nothing, "asset_id" => "00000000-0000-0000-0000-000000000000", "symbol" => symbol,
        "asset_class" => "us_equity", "notional" => nothing, "qty" => qty, "filled_qty" => filled_qty,
        "filled_avg_price" => nothing, "order_class" => order_class, "order_type" => type, "type" => type,
        "side" => side, "position_intent" => nothing, "time_in_force" => "day", "limit_price" => limit_price,
        "stop_price" => nothing, "status" => status, "extended_hours" => false, "legs" => legs)
    return Alpaca.JSON3.write(order)
end

"""Return one leg of a multi-leg order as Alpaca writes it."""
function tools_leg(id::String, symbol::String, side::String)::Dict{String,Any}
    return Dict{String,Any}("id" => id, "client_order_id" => "leg-" * id, "symbol" => symbol, "asset_class" => "us_option",
        "qty" => "2", "filled_qty" => "0", "order_class" => "mleg", "type" => "limit", "order_type" => "limit",
        "side" => side, "position_intent" => side * "_to_open", "time_in_force" => "day", "limit_price" => nothing,
        "status" => "new", "ratio_qty" => "1", "legs" => nothing)
end

"""Call one tool of an MCP server and return the result."""
function tools_call(server, name::String, arguments::AbstractDict)::Dict{String,Any}
    message = Dict{String,Any}("jsonrpc" => "2.0", "id" => 1, "method" => "tools/call",
        "params" => Dict{String,Any}("name" => name, "arguments" => arguments))
    return AlpacaMCP.process_message(server, Alpaca.JSON3.write(message))["result"]
end

"""Return the error text of a tool result, or "" when the tool did not fail."""
function tools_error(result::Dict{String,Any})::String
    if result["isError"] == true
        return result["content"][1]["text"]
    end
    return ""
end

"""The order fields of a tool result, without the times, to compare two results of the same order."""
function tools_order_fields(result::Dict{String,Any})::Dict{String,Any}
    order = copy(result["structuredContent"]["order"])
    delete!(order, "id")
    return order
end

# The state of the mock: the bodies it received, the orders it knows by id, the orders it lists, and the tags and the
# prices it refuses -
tools_posts = Dict{String,Any}[];
tools_patches = Dict{String,Any}[];
tools_list_targets = String[];
tools_known = Dict{String,String}();
tools_listed = String[];
tools_refused_tags = Set{String}(["prac-20261203-06"]);

# A mock of the Alpaca orders endpoints: submit, read one order, list the orders, and replace an order -
function tools_respond(request)
    HTTP = Alpaca.HTTP
    JSON3 = Alpaca.JSON3
    path = String(split(request.target, "?")[1])
    if request.method == "POST" && path == "/v2/orders"
        body = JSON3.read(String(request.body), Dict{String,Any})
        push!(tools_posts, body)
        tag = string(get(body, "client_order_id", "alpaca-made-id"))
        if tag ∈ tools_refused_tags
            return HTTP.Response(403, """{"code":40310000,"message":"insufficient buying power, \\"cash\\" is short"}""")
        end
        return HTTP.Response(200, tools_order_text("posted-$(length(tools_posts))", tag, string(get(body, "symbol", ""))))
    elseif request.method == "GET" && path == "/v2/orders"
        push!(tools_list_targets, request.target)
        return HTTP.Response(200, "[" * join(tools_listed, ",") * "]")
    elseif request.method == "GET" && startswith(path, "/v2/orders/")
        id = path[(length("/v2/orders/") + 1):end]
        if haskey(tools_known, id)
            return HTTP.Response(200, tools_known[id])
        end
        return HTTP.Response(404, """{"code":40410000,"message":"order not found"}""")
    elseif request.method == "PATCH" && startswith(path, "/v2/orders/")
        body = JSON3.read(String(request.body), Dict{String,Any})
        push!(tools_patches, body)
        if get(body, "limit_price", "") == "-9.99"
            return HTTP.Response(422, """{"code":42210000,"message":"order is not open, it filled"}""")
        end
        tag = string(get(body, "client_order_id", "alpaca-made-id"))
        return HTTP.Response(200, tools_order_text("replaced-$(length(tools_patches))", tag, "", status = "pending_new"))
    end
    return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
end

"""Start the mock, and return the server and a client of it."""
function tools_mock()
    HTTP = Alpaca.HTTP
    server = with_logger(NullLogger()) do
        HTTP.serve!(tools_respond, "127.0.0.1", 0; listenany = true)
    end
    url = "http://127.0.0.1:$(HTTP.port(server))/v2"
    return (server, Alpaca.AlpacaClient(url, url, "TEST", "TEST"))
end

"""The ticket of the paper test on 2026-12-03 that the mock orders come from, as run.jl paper writes it."""
const TOOLS_TICKET = """
    date = 2026-12-03
    number = 1
    notes = []

    [[orders]]
    tag = "prac-20261203-03"
    asset = "option"
    symbol = "AAPL"
    side = "sell"
    qty = 2
    type = "limit"
    limit_price = -2.84
    time_in_force = "day"
    tool = "submit_option_order"
    reason = "bear call spread"
    intent = "open"

    [[orders.legs]]
    symbol = "AAPL261218C00355000"
    side = "sell"
    ratio = 1

    [[orders.legs]]
    symbol = "AAPL261218C00360000"
    side = "buy"
    ratio = 1

    [[orders]]
    tag = "prac-20261203-05"
    asset = "option"
    symbol = "AAPL"
    side = "buy"
    qty = 1
    type = "market"
    time_in_force = "day"
    tool = "submit_option_order"
    reason = "close the bear call spread"
    intent = "close"

    [[orders.legs]]
    symbol = "AAPL261218C00360000"
    side = "sell"
    ratio = 1

    [[orders.legs]]
    symbol = "AAPL261218C00355000"
    side = "buy"
    ratio = 1
    """;

@testset "The New York time of the MCP server" begin
    # Both sides of the two daylight time changes of 2026, a summer day, and a winter evening, when the New York date
    # is the day before the UTC date -
    @test AlpacaMCP.new_york_time(DateTime(2026, 3, 8, 6, 59, 59)) == DateTime(2026, 3, 8, 1, 59, 59)
    @test AlpacaMCP.new_york_time(DateTime(2026, 3, 8, 7, 0, 0)) == DateTime(2026, 3, 8, 3, 0, 0)
    @test AlpacaMCP.new_york_time(DateTime(2026, 11, 1, 5, 59, 59)) == DateTime(2026, 11, 1, 1, 59, 59)
    @test AlpacaMCP.new_york_time(DateTime(2026, 11, 1, 6, 0, 0)) == DateTime(2026, 11, 1, 1, 0, 0)
    @test AlpacaMCP.new_york_time(DateTime(2026, 7, 1, 12, 0, 0)) == DateTime(2026, 7, 1, 8, 0, 0)
    @test AlpacaMCP.new_york_time(DateTime(2026, 12, 4, 2, 30, 0)) == DateTime(2026, 12, 3, 21, 30, 0)
    @test AlpacaMCP.new_york_time(DateTime(2027, 1, 1, 3, 0, 0)) == DateTime(2026, 12, 31, 22, 0, 0)

    # 2027 changes on March 14 and November 7 -
    @test AlpacaMCP.new_york_time(DateTime(2027, 3, 14, 6, 59, 0)) == DateTime(2027, 3, 14, 1, 59, 0)
    @test AlpacaMCP.new_york_time(DateTime(2027, 3, 14, 7, 0, 0)) == DateTime(2027, 3, 14, 3, 0, 0)
    @test AlpacaMCP.new_york_time(DateTime(2027, 11, 7, 6, 0, 0)) == DateTime(2027, 11, 7, 1, 0, 0)

    # The clock functions follow the rule, whatever the time zone of the computer -
    before = AlpacaMCP.new_york_time(Dates.now(Dates.UTC))
    found = AlpacaMCP.new_york_now()
    after = AlpacaMCP.new_york_time(Dates.now(Dates.UTC))
    @test before <= found <= after
    @test AlpacaMCP.new_york_today() ∈ (Date(before), Date(after))
end

@testset "The server finds logs/paper/sent.csv from its own folder" begin
    # The practicum configs start the server from the practicum folder, and the copies in alpaca-mcp/ start it from
    # there. The path of sent.csv is the same for both, whatever the working folder -
    expected = joinpath(_ROOT, "logs", "paper", "sent.csv")
    @test normpath(AlpacaMCP.sent_log_path(joinpath(_ROOT, "alpaca-mcp"))) == normpath(expected)
    @test normpath(AlpacaMCP.sent_log_path(joinpath(_ROOT, "alpaca-mcp", ""))) == normpath(expected)
    elsewhere = cd(mktempdir()) do
        AlpacaMCP.sent_log_path(joinpath(_ROOT, "alpaca-mcp"))
    end
    @test normpath(elsewhere) == normpath(expected)
    root_config = read(joinpath(_ROOT, ".mcp.json"), String)
    nested_config = read(joinpath(_ROOT, "alpaca-mcp", ".mcp.json"), String)
    @test occursin("\"--project=.\"", root_config) && occursin("\"alpaca-mcp/server.jl\"", root_config)
    @test occursin("\"--project=..\"", nested_config) && occursin("\"server.jl\"", nested_config)
    @test occursin("configuration[\"sent_log\"] = AlpacaMCP.sent_log_path(ALPACA_MCP_ROOT);",
        read(joinpath(_ROOT, "alpaca-mcp", "server.jl"), String))

    # A replacement tag gives its ticket tag, and any other tag is unchanged -
    @test AlpacaMCP._ticket_tag("prac-20261203-02-1") == "prac-20261203-02"
    @test AlpacaMCP._ticket_tag("prac-20261203-02-12") == "prac-20261203-02"
    @test AlpacaMCP._ticket_tag("prac-20261203-02") == "prac-20261203-02"
    @test AlpacaMCP._ticket_tag("my-order-1") == "my-order-1"

    # A field with a comma or a double quote is quoted -
    @test AlpacaMCP._csv_field("accepted") == "accepted"
    @test AlpacaMCP._csv_field("a, b") == "\"a, b\""
    @test AlpacaMCP._csv_field("say \"no\"") == "\"say \"\"no\"\"\""
end

@testset "An empty ALPACA_CREDENTIALS reads the default credentials file" begin
    # The host configurations pass "${ALPACA_CREDENTIALS:-}", which is empty when the variable is not set. The
    # server then uses ~/.alpaca/apidata.toml, as for a variable that is not set. The test builds paths only and
    # reads no credentials file -
    root = joinpath(_ROOT, "alpaca-mcp")
    home = mktempdir()
    default = joinpath(home, ".alpaca", "apidata.toml")
    withenv("ALPACA_CREDENTIALS" => "", "HOME" => home) do
        @test AlpacaMCP.credentials_path(root) == default
    end
    withenv("ALPACA_CREDENTIALS" => nothing, "HOME" => home) do
        @test AlpacaMCP.credentials_path(root) == default
    end
    withenv("ALPACA_CREDENTIALS" => "~/elsewhere/apidata.toml", "HOME" => home) do
        @test AlpacaMCP.credentials_path(root) == joinpath(home, "elsewhere", "apidata.toml")
    end
    @test !ispath(joinpath(home, ".alpaca"))
    for config ∈ (joinpath(_ROOT, ".mcp.json"), joinpath(_ROOT, "alpaca-mcp", ".mcp.json"))
        hosts = Alpaca.JSON3.read(read(config, String), Dict{String,Any})
        @test hosts["mcpServers"]["alpaca"]["env"]["ALPACA_CREDENTIALS"] == "\${ALPACA_CREDENTIALS:-}"
    end
end

@testset "The MCP order tools add a row to logs/paper/sent.csv for each practicum order" begin
    (mock, client) = tools_mock()
    try
        # A practicum folder with logs/paper and the ticket of the orders -
        folder = mktempdir()
        paper = joinpath(folder, "logs", "paper")
        mkpath(paper)
        write(joinpath(paper, "ticket-2026-12-03.toml"), TOOLS_TICKET)
        log = joinpath(paper, "sent.csv")
        configuration = Dict{String,Any}("client" => client, "key" => "TEST", "secret" => "TEST", "sent_log" => log)
        server = AlpacaMCP.build_alpaca_server(configuration)
        unlogged = AlpacaMCP.build_alpaca_server(Dict{String,Any}("client" => client, "key" => "TEST", "secret" => "TEST"))
        empty!(tools_posts)

        # A stock order, a one-leg option order, a credit spread, a USDG order, a market close of the spread, and a
        # spread whose tag is in no ticket -
        stock = Dict{String,Any}("symbol" => "SPY", "side" => "buy", "qty" => 3, "type" => "limit",
            "limit_price" => 716.89, "time_in_force" => "day", "client_order_id" => "prac-20261203-01")
        put = Dict{String,Any}("symbol" => "SPY261218P00575000", "side" => "sell", "qty" => 1, "type" => "limit",
            "limit_price" => 1.11, "position_intent" => "sell_to_open", "client_order_id" => "prac-20261203-02")
        spread_legs = Any[Dict{String,Any}("symbol" => "AAPL261218C00355000", "side" => "sell"),
            Dict{String,Any}("symbol" => "AAPL261218C00360000", "side" => "buy")]
        spread = Dict{String,Any}("legs" => spread_legs, "qty" => 2, "type" => "limit", "limit_price" => -2.84,
            "client_order_id" => "prac-20261203-03")
        usdg = Dict{String,Any}("symbol" => "USDG/USD", "side" => "buy", "qty" => 10, "type" => "limit",
            "limit_price" => 1.0, "time_in_force" => "gtc", "client_order_id" => "prac-20261203-04")
        close_legs = Any[Dict{String,Any}("symbol" => "AAPL261218C00360000", "side" => "sell", "position_intent" => "sell_to_close"),
            Dict{String,Any}("symbol" => "AAPL261218C00355000", "side" => "buy", "position_intent" => "buy_to_close")]
        market_close = Dict{String,Any}("legs" => close_legs, "qty" => 1, "type" => "market",
            "client_order_id" => "prac-20261203-05")
        untracked = Dict{String,Any}("legs" => spread_legs, "qty" => 1, "type" => "limit", "limit_price" => -0.5,
            "client_order_id" => "prac-20261203-09")
        calls = [("submit_order", stock), ("submit_order", put), ("submit_option_order", spread),
            ("submit_crypto_order", usdg), ("submit_option_order", market_close), ("submit_option_order", untracked)]
        for (name, arguments) ∈ calls
            @test tools_error(tools_call(server, name, arguments)) == ""
        end

        # Orders that are not practicum orders get no row: another tag, and no tag -
        @test tools_error(tools_call(server, "submit_order", merge(stock, Dict{String,Any}("client_order_id" => "my-order-1")))) == ""
        no_tag = copy(stock)
        delete!(no_tag, "client_order_id")
        @test tools_error(tools_call(server, "submit_order", no_tag)) == ""

        # Alpaca refuses an order. The tool fails with Alpaca's reason, and the order gets a row -
        refused = merge(stock, Dict{String,Any}("client_order_id" => "prac-20261203-06"))
        message = tools_error(tools_call(server, "submit_order", refused))
        @test occursin("insufficient buying power", message)

        # Each call sent its order. The record changes neither the request nor the tool result -
        @test length(tools_posts) == 9
        logged_result = tools_call(server, "submit_order", merge(stock, Dict{String,Any}("client_order_id" => "prac-20261203-07")))
        plain_result = tools_call(unlogged, "submit_order", merge(stock, Dict{String,Any}("client_order_id" => "prac-20261203-07")))
        @test tools_order_fields(logged_result) == tools_order_fields(plain_result)
        @test tools_posts[end] == tools_posts[end - 1]

        # The file: the header once, then one row for each practicum order, in order -
        lines = readlines(log)
        @test lines[1] == "date,time,tag,symbol,side,qty,type,limit_price,route,status,message"
        @test count(line -> startswith(line, "date,"), lines) == 1
        rows = CSV.read(log, DataFrame; types = String, missingstring = nothing)
        @test names(rows) == AlpacaMCP.SENT_LOG_COLUMNS
        @test rows.tag == ["prac-20261203-0$(k)" for k ∈ (1, 2, 3, 4, 5, 9, 6, 7)]
        @test rows.symbol == ["SPY", "SPY261218P00575000", "AAPL", "USDG/USD", "AAPL", "AAPL", "SPY", "SPY"]
        @test rows.side == ["buy", "sell", "sell", "buy", "buy", "sell", "buy", "buy"]
        @test rows.qty == ["3", "1", "2", "10", "1", "1", "3", "3"]
        @test rows.type == ["limit", "limit", "limit", "limit", "market", "limit", "limit", "limit"]
        @test rows.limit_price == ["716.89", "1.11", "-2.84", "1", "", "-0.5", "716.89", "716.89"]
        @test all(rows.route .== "assistant")
        @test rows.status == ["sent", "sent", "sent", "sent", "sent", "sent", "refused", "sent"]
        @test rows.message[[1, 2, 3, 4, 5, 6, 8]] == fill("accepted", 7)
        @test rows.message[7] == "insufficient buying power, \"cash\" is short"
        @test occursin(",\"insufficient buying power, \"\"cash\"\" is short\"", lines[8])

        # Every date and time is New York time -
        today = AlpacaMCP.new_york_today()
        @test all(d -> d ∈ (string(today), string(today - Day(1))), rows.date)
        @test all(t -> occursin(r"^\d{2}:\d{2}:\d{2}$", t), rows.time)

        # A practicum folder without logs/paper gets no row and no folder, and the order still goes out -
        bare = joinpath(mktempdir(), "logs", "paper", "sent.csv")
        bare_server = AlpacaMCP.build_alpaca_server(merge(configuration, Dict{String,Any}("sent_log" => bare)))
        posted = length(tools_posts)
        @test tools_error(tools_call(bare_server, "submit_order", stock)) == ""
        @test length(tools_posts) == posted + 1 && !ispath(dirname(bare))

        # A file that cannot be written leaves the order as it is, and the server prints a warning -
        blocked = joinpath(mktempdir(), "logs", "paper")
        mkpath(joinpath(blocked, "sent.csv")) # a folder where the file should be
        blocked_server = AlpacaMCP.build_alpaca_server(merge(configuration,
            Dict{String,Any}("sent_log" => joinpath(blocked, "sent.csv"))))
        warning_path = tempname()
        result = open(warning_path, "w") do io
            redirect_stderr(io) do
                tools_call(blocked_server, "submit_order", merge(stock, Dict{String,Any}("client_order_id" => "prac-20261203-08")))
            end
        end
        @test tools_error(result) == "" && result["structuredContent"]["order"]["status"] == "accepted"
        @test tools_posts[end]["client_order_id"] == "prac-20261203-08"
        warning = read(warning_path, String)
        @test occursin("Warning: logs/paper/sent.csv has no row for the order prac-20261203-08", warning)
        @test !occursin("TEST", warning)
    finally
        with_logger(NullLogger()) do
            close(mock)
        end
    end
end

@testset "replace_order takes a credit price and keeps the practicum tag" begin
    (mock, client) = tools_mock()
    try
        folder = mktempdir()
        paper = joinpath(folder, "logs", "paper")
        mkpath(paper)
        write(joinpath(paper, "ticket-2026-12-03.toml"), TOOLS_TICKET)
        log = joinpath(paper, "sent.csv")
        server = AlpacaMCP.build_alpaca_server(Dict{String,Any}("client" => client, "key" => "TEST", "secret" => "TEST",
            "sent_log" => log))

        # The open orders: the first replacement of the credit spread, a stock order, and an order of the student's own -
        legs = [tools_leg("leg-1", "AAPL261218C00355000", "sell"), tools_leg("leg-2", "AAPL261218C00360000", "buy")]
        tools_known["mleg-1"] = tools_order_text("mleg-1", "prac-20261203-03-1", ""; side = "", qty = "2",
            limit_price = "-2.84", status = "new", order_class = "mleg", legs = legs)
        tools_known["stock-1"] = tools_order_text("stock-1", "prac-20261203-01", "SPY"; qty = "3", limit_price = "716.89",
            status = "new")
        tools_known["plain-1"] = tools_order_text("plain-1", "my-order", "KO"; qty = "5", limit_price = "60", status = "new")

        # The account's orders: the spread, replaced once, and the stock order -
        empty!(tools_listed)
        push!(tools_listed, tools_order_text("mleg-0", "prac-20261203-03", ""; status = "replaced", order_class = "mleg"))
        push!(tools_listed, tools_known["mleg-1"])
        push!(tools_listed, tools_known["stock-1"])
        empty!(tools_patches)
        empty!(tools_list_targets)

        # A credit spread takes a negative price, and its replacement gets the next free number of its ticket tag -
        result = tools_call(server, "replace_order", Dict{String,Any}("order_id" => "mleg-1", "limit_price" => -2.5))
        @test tools_error(result) == ""
        @test tools_patches[end]["limit_price"] == "-2.5" && tools_patches[end]["client_order_id"] == "prac-20261203-03-2"
        @test result["structuredContent"]["order"]["client_order_id"] == "prac-20261203-03-2"
        @test occursin("status=all", tools_list_targets[end]) && occursin("2026-12-02", tools_list_targets[end])

        # A stock order gets its first replacement tag, with its own quantity and a new price -
        result = tools_call(server, "replace_order", Dict{String,Any}("order_id" => "stock-1", "qty" => 3,
            "limit_price" => 717.0))
        @test tools_error(result) == "" && tools_patches[end]["client_order_id"] == "prac-20261203-01-1"

        # A negative price for an order that is not a multi-leg order fails before any replacement -
        sent = length(tools_patches)
        message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "stock-1",
            "limit_price" => -1.0)))
        @test occursin("greater than zero", message) && occursin("multi-leg", message)
        @test length(tools_patches) == sent

        # An order of the student's own gets no tag from the server, and a client_order_id of the call is kept -
        @test tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "plain-1",
            "limit_price" => 61.0))) == ""
        @test !haskey(tools_patches[end], "client_order_id")
        @test tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "plain-1",
            "limit_price" => 62.0, "client_order_id" => "my-new-tag"))) == ""
        @test tools_patches[end]["client_order_id"] == "my-new-tag"

        # Alpaca refuses a replacement. The tool fails with Alpaca's reason, and the replacement gets a row -
        message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "mleg-1",
            "limit_price" => -9.99)))
        @test occursin("order is not open", message)

        # The rows: the spread with the symbol and side of its ticket order, the stock order, and the refusal. The
        # refused replacement gets -3, because the row of -2 in sent.csv puts -2 in use. The orders that are not
        # practicum orders get no row -
        rows = CSV.read(log, DataFrame; types = String, missingstring = nothing)
        @test rows.tag == ["prac-20261203-03-2", "prac-20261203-01-1", "prac-20261203-03-3"]
        @test rows.symbol == ["AAPL", "SPY", "AAPL"] && rows.side == ["sell", "buy", "sell"]
        @test rows.qty == ["2", "3", "2"] && rows.type == ["limit", "limit", "limit"]
        @test rows.limit_price == ["-2.5", "717", "-9.99"]
        @test rows.status == ["sent", "sent", "refused"]
        @test rows.message == ["pending_new", "pending_new", "order is not open, it filled"]
        @test all(rows.route .== "assistant")
    finally
        with_logger(NullLogger()) do
            close(mock)
        end
    end
end

@testset "replace_order refuses a practicum order with a fill" begin
    (mock, client) = tools_mock()
    try
        folder = mktempdir()
        paper = joinpath(folder, "logs", "paper")
        mkpath(paper)
        write(joinpath(paper, "ticket-2026-12-03.toml"), TOOLS_TICKET)
        log = joinpath(paper, "sent.csv")
        configuration = Dict{String,Any}("client" => client, "key" => "TEST", "secret" => "TEST", "sent_log" => log)
        server = AlpacaMCP.build_alpaca_server(configuration)

        # The stock order prac-20261203-01 was replaced three times. Alpaca refused -1, never saw -2, and -3 is open
        # with 30 of 100 shares filled. sent.csv holds -1 and -3 -
        write(log, "date,time,tag,symbol,side,qty,type,limit_price,route,status,message\n" *
            "2026-12-03,10:01:00,prac-20261203-01-1,SPY,buy,100,limit,716,assistant,refused,insufficient buying power\n" *
            "2026-12-03,10:05:00,prac-20261203-01-3,SPY,buy,100,limit,716.5,assistant,sent,pending_new\n")
        tools_known["part-1"] = tools_order_text("part-1", "prac-20261203-01-3", "SPY"; qty = "100", filled_qty = "30",
            limit_price = "716.5", status = "partially_filled")

        # The credit spread's first replacement, with 1 of 2 filled, a USDG order that filled, and an order of the
        # student's own, with 2 of 5 filled -
        legs = [tools_leg("leg-1", "AAPL261218C00355000", "sell"), tools_leg("leg-2", "AAPL261218C00360000", "buy")]
        tools_known["mleg-part"] = tools_order_text("mleg-part", "prac-20261203-03-1", ""; side = "", qty = "2",
            filled_qty = "1", limit_price = "-2.84", status = "partially_filled", order_class = "mleg", legs = legs)
        tools_known["full-1"] = tools_order_text("full-1", "prac-20261203-04", "USDG/USD"; qty = "10", filled_qty = "10",
            status = "filled")
        tools_known["plain-part"] = tools_order_text("plain-part", "my-order", "KO"; qty = "5", filled_qty = "2",
            limit_price = "60", status = "partially_filled")
        empty!(tools_listed)
        push!(tools_listed, tools_order_text("stock-0", "prac-20261203-01", "SPY"; status = "replaced"))
        push!(tools_listed, tools_known["part-1"])
        push!(tools_listed, tools_order_text("mleg-0", "prac-20261203-03", ""; status = "replaced", order_class = "mleg"))
        push!(tools_listed, tools_known["mleg-part"])
        empty!(tools_patches)

        # The next tag of the stock order comes after the largest number in use, -3, as run.jl orders price picks it -
        @test AlpacaMCP._replacement_tag(client, "prac-20261203-01-3", configuration) == "prac-20261203-01-4"

        # The partly filled stock order: the message gives the fill and the run.jl orders command for the order. No
        # replacement goes to Alpaca -
        message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "part-1",
            "limit_price" => 717.25)))
        reason = "the order prac-20261203-01-3 has 30 filled, and replacing a partly filled order can buy or sell " *
            "more than the ticket asks. In the practicum folder, run julia --project=. --startup-file=no run.jl " *
            "orders price prac-20261203-01-3 <limit price>, which cancels the order, waits for the cancel, and sends " *
            "the quantity that has not filled as a new limit order."
        @test message == "ArgumentError: " * reason
        @test isempty(tools_patches)

        # The partly filled spread, a quantity change included: the fill is checked first -
        message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "mleg-part",
            "qty" => 1, "limit_price" => -2.5)))
        spread_reason = "the order prac-20261203-03-1 has 1 filled, and replacing a partly filled order can buy or " *
            "sell more than the ticket asks. In the practicum folder, run julia --project=. --startup-file=no run.jl " *
            "orders price prac-20261203-03-1 <limit price>, which cancels the order, waits for the cancel, and sends " *
            "the quantity that has not filled as a new limit order."
        @test message == "ArgumentError: " * spread_reason
        @test isempty(tools_patches)

        # A practicum order that filled in full has nothing left to replace -
        message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "full-1",
            "limit_price" => 1.0001)))
        @test message == "ArgumentError: the order prac-20261203-04 has filled all 10, so it has nothing left to replace."
        @test isempty(tools_patches)

        # An order of the student's own is replaced as before, with no row -
        @test tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "plain-part",
            "limit_price" => 61.0))) == ""
        @test length(tools_patches) == 1 && parse(Float64, tools_patches[1]["limit_price"]) == 61.0

        # Each refusal gets a row under the order's own tag, with the asked-for quantity and price, and the reason -
        rows = CSV.read(log, DataFrame; types = String, missingstring = nothing)
        @test nrow(rows) == 5
        refused = rows[3:5, :]
        @test refused.tag == ["prac-20261203-01-3", "prac-20261203-03-1", "prac-20261203-04"]
        @test refused.symbol == ["SPY", "AAPL", "USDG/USD"] && refused.side == ["buy", "sell", "buy"]
        @test refused.qty == ["100", "1", "10"] && refused.limit_price == ["717.25", "-2.5", "1.0001"]
        @test all(refused.route .== "assistant") && all(refused.status .== "refused")
        @test refused.message == [reason, spread_reason,
            "the order prac-20261203-04 has filled all 10, so it has nothing left to replace."]
    finally
        with_logger(NullLogger()) do
            close(mock)
        end
    end
end

@testset "replace_order keeps the quantity of a practicum order" begin
    (mock, client) = tools_mock()
    try
        folder = mktempdir()
        paper = joinpath(folder, "logs", "paper")
        mkpath(paper)
        write(joinpath(paper, "ticket-2026-12-03.toml"), TOOLS_TICKET)
        log = joinpath(paper, "sent.csv")
        server = AlpacaMCP.build_alpaca_server(Dict{String,Any}("client" => client, "key" => "TEST", "secret" => "TEST",
            "sent_log" => log))

        # An open stock order of the ticket for 3 shares, and an order of the student's own for 5 shares -
        tools_known["stock-2"] = tools_order_text("stock-2", "prac-20261203-02", "SPY"; qty = "3", limit_price = "716.89",
            status = "new")
        tools_known["plain-2"] = tools_order_text("plain-2", "my-order", "KO"; qty = "5", limit_price = "60",
            status = "new")
        empty!(tools_listed)
        push!(tools_listed, tools_known["stock-2"])
        empty!(tools_patches)

        # Another quantity is refused before any replacement, a larger one and a smaller one -
        reason = "the order prac-20261203-02 is a practicum order, so its replacement keeps the order's quantity, 3. " *
            "Leave out qty."
        for qty ∈ (5, 1)
            message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "stock-2",
                "qty" => qty, "limit_price" => 717.5)))
            @test message == "ArgumentError: " * reason
        end
        @test isempty(tools_patches)

        # The order's own quantity is accepted. An order of the student's own takes a new quantity, as before -
        @test tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "stock-2", "qty" => 3,
            "limit_price" => 717.5))) == ""
        @test tools_patches[end]["client_order_id"] == "prac-20261203-02-1"
        @test tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "plain-2", "qty" => 7))) == ""
        @test length(tools_patches) == 2 && parse(Float64, string(tools_patches[end]["qty"])) == 7.0

        # Each refusal gets a row under the order's own tag, with the asked-for quantity, and the replacement gets its
        # row. The order of the student's own gets no row -
        rows = CSV.read(log, DataFrame; types = String, missingstring = nothing)
        @test rows.tag == ["prac-20261203-02", "prac-20261203-02", "prac-20261203-02-1"]
        @test rows.qty == ["5", "1", "3"] && rows.status == ["refused", "refused", "sent"]
        @test rows.message == [reason, reason, "pending_new"]
        @test all(rows.route .== "assistant")
    finally
        with_logger(NullLogger()) do
            close(mock)
        end
    end
end

@testset "replace_order: a partly filled market order, an order of the remainder, and a practicum tag on another order" begin
    (mock, client) = tools_mock()
    try
        folder = mktempdir()
        paper = joinpath(folder, "logs", "paper")
        mkpath(paper)
        write(joinpath(paper, "ticket-2026-12-03.toml"), TOOLS_TICKET)
        log = joinpath(paper, "sent.csv")
        server = AlpacaMCP.build_alpaca_server(Dict{String,Any}("client" => client, "key" => "TEST", "secret" => "TEST",
            "sent_log" => log))

        # A practicum market order with 4 of 10 shares filled, the open replacement of a 10-share ticket order for the
        # 6 shares that had not filled, and two orders from the Alpaca dashboard, one without a client order id -
        tools_known["market-part"] = tools_order_text("market-part", "prac-20261203-08", "SPY"; qty = "10",
            filled_qty = "4", type = "market", limit_price = nothing, status = "partially_filled")
        tools_known["remainder-1"] = tools_order_text("remainder-1", "prac-20261203-09-1", "SPY"; qty = "6",
            limit_price = "716.89", status = "new")
        tools_known["dashboard-1"] = tools_order_text("dashboard-1", "dashboard-order", "SPY"; qty = "10",
            limit_price = "716", status = "new")
        tools_known["dashboard-2"] = tools_order_text("dashboard-2", "", "SPY"; qty = "10", limit_price = "716",
            status = "new")
        empty!(tools_listed)
        push!(tools_listed, tools_known["market-part"])
        push!(tools_listed, tools_known["remainder-1"])
        empty!(tools_patches)

        # The partly filled market order gets the run.jl orders market command. No replacement goes to Alpaca -
        market_reason = "the order prac-20261203-08 has 4 filled, and replacing a partly filled order can buy or sell " *
            "more than the ticket asks. In the practicum folder, run julia --project=. --startup-file=no run.jl orders " *
            "market prac-20261203-08, which cancels the order, waits for the cancel, and sends the quantity that has " *
            "not filled as a new market order."
        message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "market-part",
            "time_in_force" => "gtc")))
        @test message == "ArgumentError: " * market_reason
        @test isempty(tools_patches)

        # The replacement of the remainder keeps its own 6 shares, not the 10 of its ticket order -
        remainder_reason = "the order prac-20261203-09-1 is a practicum order, so its replacement keeps the order's " *
            "quantity, 6. Leave out qty."
        for qty ∈ (10, 4)
            message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "remainder-1",
                "qty" => qty, "limit_price" => 717.0)))
            @test message == "ArgumentError: " * remainder_reason
        end
        @test isempty(tools_patches)
        @test tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "remainder-1",
            "qty" => 6, "limit_price" => 717.0))) == ""
        @test length(tools_patches) == 1 && tools_patches[1]["client_order_id"] == "prac-20261203-09-2"

        # An order that is not a practicum order cannot take a practicum tag. The refusal writes no row -
        rows_before = length(readlines(log))
        message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "dashboard-1",
            "limit_price" => 717.0, "client_order_id" => "prac-20261203-01-5")))
        @test message == "ArgumentError: the order dashboard-order is not a practicum order, so its replacement " *
            "cannot take a tag that starts with prac-. Choose another client_order_id, or leave it out."
        message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "dashboard-2",
            "limit_price" => 717.0, "client_order_id" => "prac-20261203-01")))
        @test message == "ArgumentError: the order dashboard-2 is not a practicum order, so its replacement " *
            "cannot take a tag that starts with prac-. Choose another client_order_id, or leave it out."
        @test length(tools_patches) == 1 && length(readlines(log)) == rows_before

        # The same order takes a tag of the student's own, or none, as before -
        @test tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "dashboard-1",
            "limit_price" => 717.0, "client_order_id" => "my-dashboard-tag"))) == ""
        @test tools_patches[end]["client_order_id"] == "my-dashboard-tag"
        @test tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "dashboard-1",
            "limit_price" => 717.5))) == ""
        @test !haskey(tools_patches[end], "client_order_id")

        # The rows: the market refusal with no limit price, the two quantity refusals, and the replacement -
        rows = CSV.read(log, DataFrame; types = String, missingstring = nothing)
        @test rows.tag == ["prac-20261203-08", "prac-20261203-09-1", "prac-20261203-09-1", "prac-20261203-09-2"]
        @test rows.type == ["market", "limit", "limit", "limit"] && rows.limit_price == ["", "717", "717", "717"]
        @test rows.qty == ["10", "10", "4", "6"] && rows.status == ["refused", "refused", "refused", "sent"]
        @test rows.message == [market_reason, remainder_reason, remainder_reason, "pending_new"]
        @test all(rows.route .== "assistant")
    finally
        with_logger(NullLogger()) do
            close(mock)
        end
    end
end

@testset "replace_order refuses a tag of the call for a practicum order" begin
    (mock, client) = tools_mock()
    try
        folder = mktempdir()
        paper = joinpath(folder, "logs", "paper")
        mkpath(paper)
        write(joinpath(paper, "ticket-2026-12-03.toml"), TOOLS_TICKET)
        log = joinpath(paper, "sent.csv")
        server = AlpacaMCP.build_alpaca_server(Dict{String,Any}("client" => client, "key" => "TEST", "secret" => "TEST",
            "sent_log" => log))

        # An open stock order of the ticket, never replaced -
        tools_known["stock-7"] = tools_order_text("stock-7", "prac-20261203-07", "SPY"; qty = "3", limit_price = "716.89",
            status = "new")
        empty!(tools_listed)
        push!(tools_listed, tools_known["stock-7"])
        empty!(tools_patches)

        # A tag of the student's own, the tag of another ticket order, and a tag of this ticket order with another
        # number are refused before any replacement -
        reason = "the order prac-20261203-07 is a practicum order, so its replacement gets the tag prac-20261203-07-1, " *
            "which counts with its ticket order. Leave out client_order_id."
        for tag ∈ ("my-tag", "prac-20261203-02-1", "prac-20261203-07-5")
            message = tools_error(tools_call(server, "replace_order", Dict{String,Any}("order_id" => "stock-7",
                "limit_price" => 717.5, "client_order_id" => tag)))
            @test message == "ArgumentError: " * reason
        end
        @test isempty(tools_patches)

        # The tag that the server gives is accepted when the call names it -
        result = tools_call(server, "replace_order", Dict{String,Any}("order_id" => "stock-7", "limit_price" => 717.5,
            "client_order_id" => "prac-20261203-07-1"))
        @test tools_error(result) == ""
        @test length(tools_patches) == 1 && tools_patches[1]["client_order_id"] == "prac-20261203-07-1"

        # Each refusal gets a row under the order's own tag, and the replacement gets its row -
        rows = CSV.read(log, DataFrame; types = String, missingstring = nothing)
        @test rows.tag == ["prac-20261203-07", "prac-20261203-07", "prac-20261203-07", "prac-20261203-07-1"]
        @test rows.status == ["refused", "refused", "refused", "sent"]
        @test rows.message == [reason, reason, reason, "pending_new"]
        @test all(rows.route .== "assistant") && all(rows.symbol .== "SPY") && all(rows.qty .== "3")
        @test all(rows.limit_price .== "717.5")
    finally
        with_logger(NullLogger()) do
            close(mock)
        end
    end
end

@testset "A one-leg option order records its contracts in sent.csv" begin
    (mock, client) = tools_mock()
    try
        folder = mktempdir()
        paper = joinpath(folder, "logs", "paper")
        mkpath(paper)
        log = joinpath(paper, "sent.csv")
        server = AlpacaMCP.build_alpaca_server(Dict{String,Any}("client" => client, "key" => "TEST", "secret" => "TEST",
            "sent_log" => log))
        empty!(tools_posts)

        # One leg of ratio 3, twice: 6 contracts. Two legs of ratio 1 and 2, twice: 2 structures -
        one_leg = Dict{String,Any}("legs" => Any[Dict{String,Any}("symbol" => "SPY261218P00575000", "side" => "sell",
            "ratio" => 3)], "qty" => 2, "type" => "limit", "limit_price" => 1.11, "client_order_id" => "prac-20261203-11")
        two_legs = Dict{String,Any}("legs" => Any[Dict{String,Any}("symbol" => "AAPL261218C00355000", "side" => "sell",
            "ratio" => 1), Dict{String,Any}("symbol" => "AAPL261218C00360000", "side" => "buy", "ratio" => 2)],
            "qty" => 2, "type" => "limit", "limit_price" => -0.5, "client_order_id" => "prac-20261203-12")
        @test tools_error(tools_call(server, "submit_option_order", one_leg)) == ""
        one_leg_body = tools_posts[end]
        @test tools_error(tools_call(server, "submit_option_order", two_legs)) == ""

        # The row of the one-leg order holds the contracts that Alpaca received -
        rows = CSV.read(log, DataFrame; types = String, missingstring = nothing)
        @test rows.tag == ["prac-20261203-11", "prac-20261203-12"]
        @test rows.symbol == ["SPY261218P00575000", "AAPL"] && rows.side == ["sell", "sell"]
        @test rows.qty == ["6", "2"]
        @test string(one_leg_body["qty"]) == "6"
    finally
        with_logger(NullLogger()) do
            close(mock)
        end
    end
end

@testset "submit.jl needs the fund report and ships sent.csv" begin
    temporary = mktempdir()
    try
        # A submission folder without results/FundReport.html -
        files = ["TRACK.txt", "config/funds.toml", "src/Standard.jl", "responses/Standard.md", "logs/paper/fills.csv",
            "logs/paper/sent.csv"]
        for path ∈ files
            destination = joinpath(temporary, path)
            mkpath(dirname(destination))
            write(destination, "starter file\n")
        end
        write(joinpath(temporary, "TRACK.txt"), "standard\n")
        write(joinpath(temporary, "config", "funds.toml"), TOOLS_FUNDS["standard"])
        cp(joinpath(_ROOT, "src", "Standard.jl"), joinpath(temporary, "src", "Standard.jl"); force = true)
        write(joinpath(temporary, "logs", "paper", "sent.csv"),
            "date,time,tag,symbol,side,qty,type,limit_price,route,status,message\n" *
            "2026-12-03,10:15:02,prac-20261203-01,SPY,buy,3,limit,716.89,assistant,sent,accepted\n")
        script = joinpath(temporary, "submit.jl")
        cp(joinpath(_ROOT, "submit.jl"), script)
        command = `$(Base.julia_cmd()) --project=$(_ROOT) --startup-file=no $script`

        # The build stops with the command that writes the report, and writes no ZIP -
        error_path = joinpath(temporary, "errors.txt")
        process = run(pipeline(ignorestatus(command); stdout = devnull, stderr = error_path))
        archive = joinpath(temporary, "dist", "practicum-submission.zip")
        @test process.exitcode == 1 && !isfile(archive)
        @test read(error_path, String) == "ArgumentError: The submission is missing results/FundReport.html. Run " *
            "julia --project=. --startup-file=no run.jl report to write the report, then run " *
            "julia --project=. --startup-file=no submit.jl again.\n"

        # With the report, the ZIP holds the report and sent.csv -
        mkpath(joinpath(temporary, "results"))
        write(joinpath(temporary, "results", "FundReport.html"), "<html></html>\n")
        run(pipeline(command; stdout = devnull))
        zipper = Pkg.PlatformEngines.exe7z()
        listing = read(`$zipper l -slt $archive`, String)
        archived = String[]
        for block ∈ split(listing, "\n\n")
            if occursin("Folder = -", block)
                entry = match(r"(?m)^Path = (.+)$", block)
                push!(archived, replace(entry.captures[1], '\\' => '/'))
            end
        end
        @test sort(archived) == sort(vcat(files, ["results/FundReport.html", "RELEASE.txt"]))

        # The grading extractor accepts the ZIP, reads its release, and copies sent.csv into the working copy -
        work = mktempdir()
        extractor = joinpath(_ROOT, "instructor", "grading", "extract_submission.py")
        response = read(`python3 -I $extractor $archive $work`, String)
        @test Base.strip(response) == "track=standard"
        release = read(`python3 -I $extractor --release $archive`, String)
        @test Base.strip(release) == "release=2026.3"
        @test read(joinpath(work, "logs", "paper", "sent.csv"), String) ==
            read(joinpath(temporary, "logs", "paper", "sent.csv"), String)
        rm(work; recursive = true, force = true)
    finally
        rm(temporary; recursive = true, force = true)
    end
end

@testset "submit.jl, the grader, and the release notes name the same release" begin
    # The grader sends a ZIP to the grader of another release when RELEASE.txt names one -
    submit = read(joinpath(_ROOT, "submit.jl"), String)
    grader = read(joinpath(_ROOT, "instructor", "grading", "grade_night.jl"), String)
    notes = read(joinpath(_ROOT, "instructor", "release-notes.md"), String)
    written = match(r"const PRACTICUM_RELEASE = \"(\d{4}\.\d+)\";", submit)
    graded = match(r"const GRADING_RELEASE = \"(\d{4}\.\d+)\";", grader)
    released = match(r"(?m)^## Release (\d{4}\.\d+)$", notes)
    @test !isnothing(written) && !isnothing(graded) && !isnothing(released)
    @test written.captures[1] == graded.captures[1] == released.captures[1]
end

@testset "The checker accepts each supplied config/defaults.toml" begin
    # The checker's functions, in a module of their own -
    rubric = Module()
    Base.include(rubric, joinpath(_ROOT, "test", "Rubric.jl"))
    shipped = joinpath(_ROOT, "config", "defaults.toml")
    found = bytes2hex(open(rubric.sha256, shipped))

    # The shipped file is a supplied copy, and its SHA-256 is on the list, whether it is the old file or the new one -
    @test rubric.supplied_defaults(shipped)
    @test found ∈ rubric.PRACTICUM_DEFAULTS_SHA256_LIST
    @test rubric.PRACTICUM_DEFAULTS_SHA256 == "1046cd514180127e4f00be0e9d79177b61cc785b840f65b9eed04f1da42d9e45"
    @test rubric.PRACTICUM_DEFAULTS_SHA256 ∈ rubric.PRACTICUM_DEFAULTS_SHA256_LIST
    @test rubric.PRACTICUM_DEFAULTS_SHA256_NEW ∈ rubric.PRACTICUM_DEFAULTS_SHA256_LIST
    new_value = rubric.PRACTICUM_DEFAULTS_SHA256_NEW
    @test occursin(r"^[0-9a-f]{64}$", new_value)
    @test new_value == found

    # An edited file and a missing file are not supplied copies -
    folder = mktempdir()
    edited = joinpath(folder, "defaults.toml")
    write(edited, read(shipped, String) * "# an edit\n")
    @test !rubric.supplied_defaults(edited)
    @test !rubric.supplied_defaults(joinpath(folder, "missing.toml"))

    # A placeholder never matches a file, even a file that holds the placeholder's text. A SHA-256 that is set matches
    # its file, so the old file and the new file both pass -
    write(edited, "TO-BE-SET")
    @test !rubric.supplied_defaults(edited)
    write(edited, "# the comments of the new file\n")
    text = replace(read(joinpath(_ROOT, "test", "Rubric.jl"), String),
        "PRACTICUM_DEFAULTS_SHA256_NEW = \"$(new_value)\"" => "PRACTICUM_DEFAULTS_SHA256_NEW = \"$(bytes2hex(open(rubric.sha256, edited)))\"")
    released = Module()
    Base.include_string(released, text, "Rubric.jl")
    @test released.supplied_defaults(edited)
    @test released.supplied_defaults(shipped) == (found ∈ released.PRACTICUM_DEFAULTS_SHA256_LIST)
    old_copy = joinpath(folder, "old-defaults.toml")
    write(old_copy, read(shipped, String))
    if found == rubric.PRACTICUM_DEFAULTS_SHA256
        @test released.supplied_defaults(old_copy)
    end

    # check_submission.jl writes its note from supplied_defaults -
    checker = read(joinpath(_ROOT, "check_submission.jl"), String)
    @test occursin("defaults_changed = !supplied_defaults(joinpath(root, \"config\", \"defaults.toml\"));", checker)
    @test !occursin("PRACTICUM_DEFAULTS_SHA256", checker)
end

@testset "The grading lint allows the supplied helpers, @assert, and Dates." begin
    project = normpath(joinpath(@__DIR__, "..", ".."))
    lint_names = lint_name_lists(project)
    lint_names["supplied"] = supplied_names(project)
    expert = read(joinpath(project, "instructor", "reference", "Expert.jl"), String)
    standard = read(joinpath(project, "instructor", "reference", "Standard.jl"), String)
    work = mktempdir()
    try
        # The reference Expert.jl with Dates. names, an @assert, a using Dates line, and a supplied helper -
        variant = replace(expert,
            "if year(view.date) == year(last_rebalance) && month(view.date) == month(last_rebalance)" =>
                "if Dates.year(view.date) == Dates.year(last_rebalance) && Dates.month(view.date) == Dates.month(last_rebalance)",
            "        spy_weight = Float64(settings[\"spy_weight\"]);\n" =>
                "        spy_weight = Float64(settings[\"spy_weight\"]);\n" *
                "        @assert 0.0 <= spy_weight <= 1.0 \"spy_weight must be from 0.0 to 1.0\";\n",
            "        equity = book.cash + stocks.long - stocks.short;\n" =>
                "        equity = book.cash + stocks.long - stocks.short + usdg_value(book, view);\n")
        variant = "using Dates\n\n" * variant
        @test occursin("Dates.month(view.date)", variant) && occursin("@assert 0.0", variant)
        @test occursin("usdg_value(book, view)", variant)
        @test tools_lint(work, "expert", variant, lint_names) == ""

        # Each supplied read-only helper passes in a helper function -
        helpers = ["book_equity(book, view, settings)", "usdg_value(book, view)", "book_option_value(book, view, settings)",
            "view_option_value(\"TLT\", :call, 90.0, Date(2026, 12, 18), view, settings)",
            "option_value(:put, 100.0, 95.0, 0.1, 0.2, 0.04, settings)", "ticker_index(view, \"TLT\")",
            "listed_expirations(view.date, [view.date])", "realized_volatility([1.0, 1.1, 1.2], 2)",
            "path_volatility([1.0, 1.1, 1.2], settings)", "net_short_calls(book, \"TLT\")",
            "net_short_contracts(book, \"TLT\", :call, Date(2026, 12, 18))", "collateral_requirement(book)",
            "fixed_income_value(book, view)"]
        @test length(helpers) == 13
        for call ∈ helpers
            body = tools_body("q = $(call)"; signature = "spy_share(view::MarketView, book::Book, settings)::Float64")
            @test tools_lint(work, "expert", expert * body, lint_names) == ""
        end

        # @assert passes with a condition and with a message, also on Standard. Its condition and its message are
        # checked like any code, and another macro still fails -
        for code ∈ ("@assert length(settings) > 0", "@assert haskey(settings, \"spy_weight\") \"set spy_weight\"",
            "@assert(1 + 1 == 2, \"arithmetic\")")
            @test tools_lint(work, "expert", expert * tools_body(code), lint_names) == ""
        end
        for code ∈ ("@assert exit(0) == 0", "@assert true read(\"x\", String)", "@assert true \"a\" \"b\"", "@show 1",
            "Base.@assert true")
            @test tools_lint(work, "expert", expert * tools_body(code), lint_names) != ""
        end
        asserted = replace(standard, r"(?m)^(function \w+\(.*\n)" => SubstitutionString("\\1    @assert true;\n"); count = 1)
        @test occursin("@assert true;", asserted)
        @test tools_lint(work, "standard", asserted, lint_names) == ""

        # Dates.name passes for the Dates names and Dates.value, in code and in types. Other Dates names, other
        # module prefixes, and value alone fail -
        for code ∈ ("q = Dates.month(Date(2026, 1, 1))", "q = Dates.value(Date(2026, 1, 2) - Dates.Date(2026, 1, 1))",
            "q = length(Dates.year.([Date(2026, 1, 1)]))", "d = Dates.Day(1)")
            @test tools_lint(work, "expert", expert * tools_body(code), lint_names) == ""
        end
        typed = tools_body("q = 1.0"; signature = "spy_share(date::Dates.Date)::Float64")
        @test tools_lint(work, "expert", expert * typed, lint_names) == ""
        for code ∈ ("q = Dates.now()", "q = Dates.today()", "q = Dates.eval(1)", "q = Statistics.mean([1.0])",
            "q = value(Day(1))", "q = Dates")
            @test tools_lint(work, "expert", expert * tools_body(code), lint_names) != ""
        end

        # A using Dates line passes on every track. Other using and import lines fail -
        @test tools_lint(work, "standard", "using Dates\n" * standard, lint_names) == ""
        for text ∈ ("import Dates\n", "using Statistics\n", "using Dates: month\n", "using Dates, Statistics\n")
            @test tools_lint(work, "expert", text * expert, lint_names) != ""
        end

        # Every Dates. name is a Dates function or type in the checker, and the checker binds Dates to the module -
        @test isdefined(Main, :Dates) && getglobal(Main, :Dates) === Dates
        for name ∈ sort(collect(LINT_DATES_PREFIXED_NAMES))
            @test isdefined(Dates, Symbol(name)) && !(getglobal(Dates, Symbol(name)) isa Module)
        end
    finally
        rm(work; recursive = true, force = true)
    end
end
