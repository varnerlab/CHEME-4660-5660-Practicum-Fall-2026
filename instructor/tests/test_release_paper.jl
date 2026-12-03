# Tests of the paper changes of practicum release 2026.2 (RELEASE-PLAN.md items 1 to 6, 8 to 10, and 14):
#   1. a second paper run on the same day starts from the state before that day's first run;
#   2. run.jl paper --send <ticket> sends a ticket already written;
#   3. market orders, from the order_type line of config/funds.toml;
#   4. logs/paper/sent.csv, and the yes answer;
#   5. run.jl orders: list, cancel, cancel all, price, and market;
#   6. a replacement order <tag>-K counts as its ticket order in fills.csv, the report, and the paper check;
#   8. the paper run waits for its cancels;
#   9. a held position outside data/universe.csv gets a message that names it;
#  10. New York dates;
#  14. the report lists every error and dropped order, and its maintenance rule includes USDG.
#
# Every request goes to the local mock in fixtures/release_paper_mock.jl. The tests need no network and no credentials.
# A paper run runs inside a sandbox module with the supplied code and the Advanced references, as in
# test_paper_run.jl, so that the tests do not depend on TRACK.txt.
import Alpaca
using DataFrames, TOML, Logging, CSV, Dates

include(joinpath(@__DIR__, "fixtures", "release_paper_mock.jl"))
include(joinpath(@__DIR__, "fixtures", "report_results.jl"))
include(joinpath(_ROOT, "test", "paper_log_checks.jl"))

# The sandbox of the paper runs -
rp_files = ("Config.jl", "Pricing.jl", "Data.jl", "Types.jl", "Book.jl", "Estimates.jl", "Paper.jl", "Menu.jl", "Engine.jl",
    "Backtest.jl");
rp_box = let
    sandbox = Module(:ReleasePaperSandbox)
    Core.eval(sandbox, :(using Test, Dates, DataFrames, TOML, CSV))
    Core.eval(sandbox, :(const _ROOT = $(_ROOT)))
    for file ∈ rp_files
        Base.include(sandbox, joinpath(_ROOT, "src", file))
    end
    Base.include(sandbox, joinpath(_ROOT, "instructor", "reference", "Advanced.jl"))
    sandbox
end;
rp_settings = rp_box.load_config(joinpath(_ROOT, "config", "defaults.toml"));
rp_funds = rp_box.load_funds(joinpath(_ROOT, "config", "funds.toml"), "standard").funds;
rp_fund_a = rp_funds[1];
rp_fund_b = rp_funds[2];

# The recorded quotes of the offline tests, for tickets written outside a paper run -
rp_fixture(model::Type, name::String) = Alpaca._default_handler(model, read(joinpath(@__DIR__, "fixtures", name), String))
rp_quotes = quote_table(rp_fixture(Alpaca.MyStockLatestQuotesEndpointModel, "latest_quotes.json"),
    rp_fixture(Alpaca.MyStockLatestTradesEndpointModel, "latest_trades.json"),
    rp_fixture(Alpaca.MyOptionSnapshotsEndpointModel, "option_snapshots.json"));

# The five orders of the offline send test: a stock, a cash-secured put, a spread, USDG, and the buy-back of a put -
rp_expiration = Date(2026, 12, 18);
function rp_ticket_orders()::Vector{Order}
    return [Order(:stock, "SPY", :buy, 1.0, Leg[], "", "equity sleeve"),
        Order(:option, "SPY", :sell, 1.0, [Leg("SPY", :put, 575.0, rp_expiration, :sell, 1)], "", "cash-secured put"),
        Order(:option, "AAPL", :sell, 2.0, [Leg("AAPL", :call, 355.0, rp_expiration, :sell, 1),
            Leg("AAPL", :call, 360.0, rp_expiration, :buy, 1)], "", "bear call spread"),
        Order(:crypto, "USDG/USD", :buy, 10.0, Leg[], "", "fixed income sleeve"),
        Order(:option, "SPY", :buy, 1.0, [Leg("SPY", :put, 575.0, rp_expiration, :buy, 1)], "", "buy back the put")]
end
function rp_ticket_book()::Book
    book = new_book(100_000.0)
    push!(book.options, OptionPosition("SPY", :put, 575.0, rp_expiration, -1))
    return book
end

# Run f with the answers typed at the prompts, and return what f returns and what it printed -
function rp_with_answers(f::Function, answers::String)
    path = tempname()
    write(path, answers)
    printed = tempname()
    result = open(path) do input
        redirect_stdin(input) do
            open(printed, "w") do output
                redirect_stdout(output) do
                    f()
                end
            end
        end
    end
    return (result = result, printed = read(printed, String))
end

# What f printed -
function rp_printed(f::Function)::String
    printed = tempname()
    open(printed, "w") do output
        redirect_stdout(output) do
            f()
        end
    end
    return read(printed, String)
end

# The rows of sent.csv, read as text -
rp_sent(dir::String) = CSV.read(joinpath(dir, "sent.csv"), DataFrame; stringtype = String, missingstring = "",
    types = Dict(:time => String, :limit_price => Union{Missing,Float64}, :message => Union{Missing,String}))

try

# ---------------------------------------------------------------------------------------------------------
# Item 10: New York time, and no date from the computer's clock in the paper code.
# ---------------------------------------------------------------------------------------------------------

@testset "New York time" begin
    # Daylight time starts at 7:00 UTC on the second Sunday of March and ends at 6:00 UTC on the first Sunday of
    # November: 2026-03-08 and 2026-11-01, and 2027-03-14 and 2027-11-07 -
    @test new_york_time(DateTime(2026, 3, 8, 6, 59)) == DateTime(2026, 3, 8, 1, 59)
    @test new_york_time(DateTime(2026, 3, 8, 7, 0)) == DateTime(2026, 3, 8, 3, 0)
    @test new_york_time(DateTime(2026, 11, 1, 5, 59)) == DateTime(2026, 11, 1, 1, 59)
    @test new_york_time(DateTime(2026, 11, 1, 6, 0)) == DateTime(2026, 11, 1, 1, 0)
    @test new_york_time(DateTime(2027, 3, 14, 7, 0)) == DateTime(2027, 3, 14, 3, 0)
    @test new_york_time(DateTime(2027, 3, 7, 12, 0)) == DateTime(2027, 3, 7, 7, 0)
    @test new_york_time(DateTime(2027, 11, 7, 6, 0)) == DateTime(2027, 11, 7, 1, 0)
    @test new_york_time(DateTime(2026, 7, 1, 3, 30)) == DateTime(2026, 6, 30, 23, 30)
    @test new_york_time(DateTime(2026, 12, 3, 4, 59)) == DateTime(2026, 12, 2, 23, 59)

    # Today in New York is the date of New York time now -
    before = Date(new_york_time(Dates.now(Dates.UTC)))
    today = new_york_today()
    after = Date(new_york_time(Dates.now(Dates.UTC)))
    @test today == before || today == after
    @test abs(new_york_now() - new_york_time(Dates.now(Dates.UTC))) < Dates.Second(5)

    # The paper code never reads the computer's date, and the Alpaca times convert to New York time -
    text = read(joinpath(_ROOT, "src", "Paper.jl"), String)
    @test !occursin("Dates.today()", text)
    @test occursin("function reconcile!(client::AlpacaClient, dir::String; today::Date = new_york_today(),", text)
    @test occursin("function update_ledger!(client::AlpacaClient, dir::String, settings::NamedTuple; today::Date = new_york_today())", text)
    @test occursin("    today::Date = new_york_today(), cancel_wait::Real = 20.0)::Nothing", text)
    @test !occursin("Hour(5))", text)
    @test occursin("Date(new_york_time(received))", text)

    # Without a latest trade of SPY, the message gives the full command and when to run it -
    message = try
        latest_trade_date(DataFrame(symbol = String[], timestamp = DateTime[]))
        ""
    catch e
        sprint(showerror, e)
    end
    @test message == "ArgumentError: Alpaca returned no latest trade of SPY, so the paper command cannot date the " *
        "ticket. Run julia --project=. --startup-file=no run.jl paper again during market hours, after 10:00 AM ET."
end

# ---------------------------------------------------------------------------------------------------------
# The tags of replacement orders.
# ---------------------------------------------------------------------------------------------------------

@testset "replacement tags" begin
    @test ticket_tag("prac-20261203-02") == "prac-20261203-02"
    @test ticket_tag("prac-20261203-02-1") == "prac-20261203-02"
    @test ticket_tag("prac-20261203-102-15") == "prac-20261203-102"
    @test ticket_tag("") == "" && ticket_tag("dashboard-7") == "dashboard-7" && ticket_tag("prac-2026120-02-1") == "prac-2026120-02-1"
    @test replacement_number("prac-20261203-02-3") == 3 && replacement_number("prac-20261203-02") == 0
    @test next_replacement_tag("prac-20261203-02", String[]) == "prac-20261203-02-1"
    @test next_replacement_tag("prac-20261203-02-1", String[]) == "prac-20261203-02-2"
    @test next_replacement_tag("prac-20261203-02", ["prac-20261203-02-1", "prac-20261203-02-4", "prac-20261203-12-9"]) ==
        "prac-20261203-02-5"
end

# ---------------------------------------------------------------------------------------------------------
# Item 3: a ticket of market orders, and its MCP arguments, summaries, Markdown, and sent orders.
# ---------------------------------------------------------------------------------------------------------

@testset "market ticket" begin
    rp_reset!()
    dir = mktempdir()
    (toml_path, md_path) = write_ticket(rp_ticket_orders(), Date(2026, 11, 25), dir, rp_ticket_book(), rp_quotes;
        order_type = "market")
    entries = TOML.parsefile(toml_path)["orders"]
    @test length(entries) == 5
    @test all(e -> e["type"] == "market" && !haskey(e, "limit_price"), entries)
    @test [e["time_in_force"] for e ∈ entries] == ["day", "day", "day", "gtc", "day"]
    @test [e["intent"] for e ∈ entries[[2, 3, 5]]] == ["open", "open", "close"]

    # The summaries, the MCP arguments, and the Markdown all name the market type and no price -
    @test entry_summary(entries[1]) == "buy 1 share of SPY at market"
    @test entry_summary(entries[4]) == "buy 10 USDG at market"
    @test endswith(entry_summary(entries[3]), "(strike 360.0, expiration 2026-12-18) at market")
    for e ∈ entries
        arguments = order_arguments(e)
        @test occursin("\"type\": \"market\"", arguments) && !occursin("limit_price", arguments)
    end
    md = read(md_path, String)
    @test occursin("Every order of this ticket is a market order", md)
    @test occursin("Do not change a quantity, do not add a price, and do not place any other order.", md)
    @test !occursin("Each limit price is the mid", md) && !occursin("\"limit_price\"", md) && !occursin("--send", md)

    # A limit ticket is unchanged, and a ticket entry of an earlier release, without a type, is a limit order -
    (limit_toml, limit_md) = write_ticket(rp_ticket_orders(), Date(2026, 11, 26), dir, rp_ticket_book(), rp_quotes)
    limit_entries = TOML.parsefile(limit_toml)["orders"]
    @test all(e -> e["type"] == "limit" && haskey(e, "limit_price"), limit_entries)
    @test entry_summary(limit_entries[1]) == "buy 1 share of SPY at a limit of 716.89"
    @test occursin("Each limit price is the mid", read(limit_md, String))
    old_entry = delete!(copy(limit_entries[1]), "type")
    @test entry_summary(old_entry) == entry_summary(limit_entries[1])
    @test occursin("\"type\": \"limit\"", order_arguments(old_entry))
    @test_throws ArgumentError ticket_entry(rp_ticket_orders()[1], "prac-20261125-01", rp_ticket_book(), rp_quotes;
        order_type = "stop")

    # The sender sends market orders without a price: day for the stock and the options, gtc for USDG -
    sent = redirect_stdout(devnull) do
        send_ticket(rp_client, toml_path; confirm = false)
    end
    @test nrow(sent) == 5 && all(sent.type .== "market") && all(isnan.(sent.limit_price))
    bodies = rp_mock["bodies"]
    @test length(bodies) == 5
    @test all(b -> b["type"] == "market" && !haskey(b, "limit_price"), bodies)
    @test [b["time_in_force"] for b ∈ bodies] == ["day", "day", "day", "gtc", "day"]
    @test bodies[3]["order_class"] == "mleg" && bodies[5]["position_intent"] == "buy_to_close"
    @test bodies[4]["symbol"] == "USDG/USD" && bodies[4]["qty"] == "10"

    # The report reads a market ticket, whose limit price is NaN -
    write(joinpath(dir, "books.csv"), "date,alpaca_equity,income,interest,fund_value\n2026-11-25,100000.0,0.0,0.0,100000.0\n")
    tickets = read_paper_log(dir).tickets
    @test nrow(tickets) == 10 && sum(isnan.(tickets.limit_price)) == 5
end

# ---------------------------------------------------------------------------------------------------------
# Items 2 and 4: run.jl paper --send <ticket>, sent.csv, and the yes answer.
# ---------------------------------------------------------------------------------------------------------

@testset "send a saved ticket, and sent.csv" begin
    rp_reset!()
    dir = mktempdir()
    day = Date(2026, 11, 25)
    (first_toml, first_md) = write_ticket(rp_ticket_orders(), day, dir, rp_ticket_book(), rp_quotes)
    (second_toml, second_md) = write_ticket(rp_ticket_orders(), day, dir, rp_ticket_book(), rp_quotes)
    @test basename(second_md) == "ticket-2026-11-25-2.md"
    @test newest_ticket(dir) == second_toml

    # The newest ticket is sent from its Markdown path, with y, yes, YES, n, and an empty answer. Nothing else runs: no
    # fund, no new ticket, no state, and no books row -
    rp_mock["refuse_symbols"] = ["SPY261218P00575000"]
    files_before = sort(readdir(dir))
    (sent, printed) = rp_with_answers("y\nyes\nYES\nn\n\n") do
        send_saved_ticket(second_md; client = rp_client, dir = dir)
    end
    @test sent.status == ["accepted", "rejected", "accepted", "skipped", "skipped"]
    @test occursin("insufficient buying power", sent.message[2])
    @test length(rp_mock["bodies"]) == 3
    @test sort(readdir(dir)) == sort(vcat(files_before, ["sent.csv"]))
    @test count("Send this order? [y/n]", printed) == 5

    # One row for each order of the ticket, with the columns of sent.csv in their order -
    rows = rp_sent(dir)
    @test names(rows) == ["date", "time", "tag", "symbol", "side", "qty", "type", "limit_price", "route", "status", "message"]
    @test rows.tag == ["prac-20261125-" * lpad(string(k), 2, "0") for k ∈ 6:10]
    @test rows.status == ["sent", "refused", "sent", "skipped", "skipped"]
    @test coalesce.(rows.message, "") == ["accepted", "insufficient buying power, the order needs more cash", "accepted", "", ""]
    @test all(rows.route .== "send") && all(rows.type .== "limit")
    @test rows.symbol == ["SPY", "SPY261218P00575000", "AAPL", "USDG/USD", "SPY261218P00575000"]
    @test rows.side == ["buy", "sell", "sell", "buy", "buy"] && rows.qty == [1.0, 1.0, 2.0, 10.0, 1.0]
    @test rows.limit_price == [716.89, 1.11, -2.84, 1.0, 1.11]
    @test all(rows.date .== new_york_today()) && all(occursin.(r"^\d{2}:\d{2}:\d{2}$", rows.time))

    # The TOML path works too. Alpaca refuses the tags it has seen, and the put again, and sent.csv keeps its reasons -
    again = rp_with_answers("y\ny\ny\ny\ny\n") do
        send_saved_ticket(second_toml; client = rp_client, dir = dir)
    end
    @test again.result.status == ["rejected", "rejected", "rejected", "accepted", "rejected"]
    rows = rp_sent(dir)
    @test nrow(rows) == 10 && rows.status[6:10] == ["refused", "refused", "refused", "sent", "refused"]
    @test rows.message[6] == "client_order_id must be unique" && rows.message[7] == "insufficient buying power, the order needs more cash"

    # An older ticket, and a path without a ticket, are refused with a message that gives the full command -
    message = try
        send_saved_ticket(first_md; client = rp_client, dir = dir)
        ""
    catch e
        sprint(showerror, e)
    end
    @test occursin("The ticket $(first_md) is not the newest ticket in logs/paper, so its orders are not sent.", message)
    @test occursin("julia --project=. --startup-file=no run.jl paper --send " * relpath(second_md, _ROOT), message)
    missing_message = try
        send_saved_ticket(joinpath(dir, "ticket-2026-11-30.md"); client = rp_client, dir = dir)
        ""
    catch e
        sprint(showerror, e)
    end
    @test occursin("There is no ticket at", missing_message)
    @test length(rp_mock["bodies"]) == 8

    # The newest ticket is the latest date, then the highest number -
    (later_toml, later_md) = write_ticket(rp_ticket_orders()[1:1], Date(2026, 11, 26), dir, rp_ticket_book(), rp_quotes)
    @test newest_ticket(dir) == later_toml
    for k ∈ 2:10
        write_ticket(rp_ticket_orders()[1:1], Date(2026, 11, 26), dir, rp_ticket_book(), rp_quotes)
    end
    @test basename(newest_ticket(dir)) == "ticket-2026-11-26-10.toml"
    @test newest_ticket(mktempdir()) == ""

    # A ticket of an earlier trading day is refused before any order is sent -
    rp_mock["day"] = 2
    stale_dir = mktempdir()
    (stale_toml, stale_md) = write_ticket(rp_ticket_orders()[1:1], rp_days[1], stale_dir, rp_ticket_book(), rp_quotes)
    stale_message = try
        send_saved_ticket(stale_md; client = rp_client, dir = stale_dir)
        ""
    catch e
        sprint(showerror, e)
    end
    @test occursin("The ticket $(stale_md) is for 2026-11-25, and the market's latest trading day is 2026-11-27, so " *
        "its orders are not sent. Write and send a new ticket with julia --project=. --startup-file=no run.jl paper " *
        "--send.", stale_message)
    @test length(rp_mock["bodies"]) == 8 && !isfile(joinpath(stale_dir, "sent.csv"))

    # A market ticket records an empty limit price -
    market_dir = mktempdir()
    (market_toml, market_md) = write_ticket(rp_ticket_orders()[1:1], Date(2026, 11, 27), market_dir, rp_ticket_book(),
        rp_quotes; order_type = "market")
    rp_with_answers("Yes\n") do
        send_saved_ticket(market_md; client = rp_client, dir = market_dir)
    end
    market_rows = rp_sent(market_dir)
    @test market_rows.type == ["market"] && ismissing(market_rows.limit_price[1]) && market_rows.status == ["sent"]
    @test occursin("prac-20261127-01,SPY,buy,1.0,market,,send,sent,accepted", read(joinpath(market_dir, "sent.csv"), String))
end

# ---------------------------------------------------------------------------------------------------------
# Item 5: run.jl orders.
# ---------------------------------------------------------------------------------------------------------

@testset "orders: list, usage, cancel, and cancel all" begin
    rp_reset!()
    dir = mktempdir()
    write_ticket(rp_ticket_orders(), Date(2026, 11, 25), dir, rp_ticket_book(), rp_quotes)
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "partially_filled", filled = 4.0, limit_price = 716.89)
    rp_add_order!("prac-20261125-04", "USDG/USD", "buy", 10.0; limit_price = 1.0)
    rp_add_order!("dashboard-order", "KO", "buy", 5.0; limit_price = 70.0)

    # The usage line for a command that is not valid, before any request -
    for words ∈ (String[], ["bogus"], ["price", "prac-20261125-01"], ["price", "prac-20261125-01", "Inf"],
        ["price", "prac-20261125-01", "abc"], ["cancel"], ["list", "all"])
        code = redirect_stderr(devnull) do
            orders_main(words; client = rp_client, dir = dir)
        end
        @test code == 1
    end
    @test isempty(rp_mock["targets"])
    @test occursin("run.jl orders list | orders cancel <tag> | orders cancel all | orders price <tag> <limit price> | " *
        "orders market <tag>", ORDERS_USAGE)

    # The list -
    printed = rp_printed() do
        @test orders_main(["list"]; client = rp_client, dir = dir) == 0
    end
    @test occursin("Tag", printed) && occursin("prac-20261125-01", printed) && occursin("dashboard-order", printed)
    @test occursin("716.89", printed)

    # A cancel answered n changes nothing. A cancel answered yes waits for Alpaca and prints its status -
    rp_with_answers("n\n") do
        orders_main(["cancel", "prac-20261125-01"]; client = rp_client, dir = dir)
    end
    @test rp_mock["orders"][1]["status"] == "partially_filled" && !isfile(joinpath(dir, "sent.csv"))
    rp_mock["cancel_after"] = 1
    rp_mock["cancel_fills"]["prac-20261125-01"] = 5.0
    out = rp_with_answers("yes\n") do
        orders_main(["cancel", "prac-20261125-01"]; client = rp_client, dir = dir)
    end
    @test out.result == 0
    @test occursin("Alpaca's status of prac-20261125-01: canceled, with 5 filled.", out.printed)
    rows = rp_sent(dir)
    @test rows.tag == ["prac-20261125-01"] && rows.status == ["canceled"] && rows.message == ["canceled"]
    @test rows.route == ["orders"] && rows.symbol == ["SPY"] && rows.qty == [10.0] && rows.limit_price == [716.89]

    # A tag with no open order says how to list the orders -
    out = rp_with_answers("") do
        orders_main(["cancel", "prac-20261125-09"]; client = rp_client, dir = dir)
    end
    @test occursin("No open order has the tag prac-20261125-09. To see the open orders, run julia --project=. " *
        "--startup-file=no run.jl orders list.", out.printed)

    # Cancel all cancels only the practicum orders. A refused cancel is recorded with Alpaca's reason -
    rp_add_order!("prac-20261125-05", "SPY261218P00575000", "buy", 1.0; limit_price = 1.11, intent = "buy_to_close")
    push!(rp_mock["refuse_cancel"], "prac-20261125-05")
    out = rp_with_answers("y\n") do
        orders_main(["cancel", "all"]; client = rp_client, dir = dir)
    end
    @test occursin("Cancel all 2 open practicum orders? [y/n]", out.printed)
    @test rp_mock["orders"][2]["status"] == "canceled" && rp_mock["orders"][3]["status"] == "new"
    rows = rp_sent(dir)
    @test rows.tag[2:3] == ["prac-20261125-05", "prac-20261125-04"]
    @test rows.status[2:3] == ["refused", "canceled"] && rows.message[2] == "order is already in filled state"
    @test rows.symbol[3] == "USDG/USD"
end

@testset "orders: price" begin
    rp_reset!()
    dir = mktempdir()
    write_ticket(rp_ticket_orders(), Date(2026, 11, 25), dir, rp_ticket_book(), rp_quotes)
    rp_add_order!("prac-20261125-01", "SPY", "buy", 1.0; limit_price = 716.89)
    rp_add_order!("prac-20261125-02", "AAPL261218P00200000", "sell", 1.0; limit_price = 3.10, intent = "sell_to_open")
    rp_add_order!("prac-20261125-03", "", "sell", 2.0; limit_price = -2.84,
        legs = [("AAPL261218C00355000", "sell"), ("AAPL261218C00360000", "buy")])
    rp_add_order!("prac-20261125-04", "USDG/USD", "buy", 10.0; limit_price = 1.0)
    rp_add_order!("dashboard-order", "KO", "buy", 5.0; limit_price = 70.0)

    # A stock price rounds to USD 0.01, and the new order takes the next tag and Alpaca's status -
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-01", "716.123"]; client = rp_client, dir = dir)
    end
    @test rp_mock["patches"][1]["limit_price"] == "716.12" && rp_mock["patches"][1]["client_order_id"] == "prac-20261125-01-1"
    @test occursin("The price 716.123 was rounded to 716.12 to fit the price step of this order.", out.printed)
    @test occursin("Alpaca replaced prac-20261125-01 with prac-20261125-01-1 at a limit of 716.12. Alpaca's status of " *
        "prac-20261125-01-1: accepted.", out.printed)

    # A second change of the replacement takes the next number -
    rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-01-1", "716.5"]; client = rp_client, dir = dir)
    end
    @test rp_mock["patches"][2]["client_order_id"] == "prac-20261125-01-2"

    # One option leg at or above USD 3.00 on AAPL rounds to USD 0.10, a credit spread keeps its negative net price, and
    # USDG rounds to USD 0.0001 -
    rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-02", "3.04"]; client = rp_client, dir = dir)
    end
    @test rp_mock["patches"][3]["limit_price"] == "3.0"
    rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-03", "-2.904"]; client = rp_client, dir = dir)
    end
    @test rp_mock["patches"][4]["limit_price"] == "-2.9"
    rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-04", "0.99996"]; client = rp_client, dir = dir)
    end
    @test rp_mock["patches"][5]["limit_price"] == "1.0"
    rows = rp_sent(dir)
    @test rows.tag == ["prac-20261125-01-1", "prac-20261125-01-2", "prac-20261125-02-1", "prac-20261125-03-1",
        "prac-20261125-04-1"]
    @test all(rows.status .== "sent") && all(rows.message .== "accepted") && all(rows.route .== "orders")
    @test rows.limit_price == [716.12, 716.5, 3.0, -2.9, 1.0]
    @test rows.symbol[4] == "AAPL" && rows.side[4] == "sell" && rows.qty[4] == 2.0

    # A negative price of one leg, a USDG price that rounds to zero, a dashboard order, and a market order are refused
    # before any request. An n answer sends nothing -
    rp_add_order!("prac-20261125-05", "SPY", "buy", 1.0; type = "market", limit_price = nothing)
    for (words, text) ∈ ((["price", "prac-20261125-02-1", "-1.0"], "must be above zero"),
        (["price", "prac-20261125-04-1", "0.00001"], "The new limit price of prac-20261125-04-1 rounds to zero at the " *
            "price step of this order. Run julia --project=. --startup-file=no run.jl orders price prac-20261125-04-1 " *
            "<limit price> again with a larger price."),
        (["price", "dashboard-order", "71"], "is not a practicum order"),
        (["price", "prac-20261125-05", "700"], "is a market order, which has no limit price to change"))
        out = rp_with_answers("y\n") do
            orders_main(words; client = rp_client, dir = dir)
        end
        @test occursin(text, out.printed)
    end
    rp_with_answers("n\n") do
        orders_main(["price", "prac-20261125-02-1", "3.5"]; client = rp_client, dir = dir)
    end
    @test length(rp_mock["patches"]) == 5

    # A replace that Alpaca refuses is recorded with Alpaca's reason, and the order keeps its price -
    rp_mock["refuse_replace"] = true
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-02-1", "3.5"]; client = rp_client, dir = dir)
    end
    @test occursin("The price of prac-20261125-02-1 did not change.", out.printed)
    rows = rp_sent(dir)
    @test rows.tag[end] == "prac-20261125-02-2" && rows.status[end] == "refused" && rows.message[end] == "order is not replaceable"

    # The refused tag is in use, so the next change takes the number after it -
    rp_mock["refuse_replace"] = false
    rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-02-1", "3.5"]; client = rp_client, dir = dir)
    end
    @test rp_mock["patches"][end]["client_order_id"] == "prac-20261125-02-3"
end

# The ticket of the tests of a price change on an order with a fill: a stock, USDG, a credit spread, a put buy-back,
# and two more stock orders -
function rp_fill_ticket_orders()::Vector{Order}
    return [Order(:stock, "SPY", :buy, 10.0, Leg[], "", "equity sleeve"),
        Order(:crypto, "USDG/USD", :buy, 10.0, Leg[], "", "fixed income sleeve"),
        Order(:option, "AAPL", :sell, 4.0, [Leg("AAPL", :call, 355.0, rp_expiration, :sell, 1),
            Leg("AAPL", :call, 360.0, rp_expiration, :buy, 1)], "", "bear call spread"),
        Order(:option, "SPY", :buy, 3.0, [Leg("SPY", :put, 575.0, rp_expiration, :buy, 1)], "", "buy back the puts"),
        Order(:stock, "SPY", :buy, 2.0, Leg[], "", "equity sleeve"),
        Order(:stock, "SPY", :buy, 4.0, Leg[], "", "equity sleeve")]
end
function rp_fill_ticket(dir::String)
    book = new_book(100_000.0)
    push!(book.options, OptionPosition("SPY", :put, 575.0, rp_expiration, -3))
    write_ticket(rp_fill_ticket_orders(), Date(2026, 11, 25), dir, book, rp_quotes)
    return nothing
end

@testset "orders: price of an order with a fill" begin
    rp_reset!()
    dir = mktempdir()
    rp_fill_ticket(dir)
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "partially_filled", filled = 4.0, limit_price = 716.89)
    rp_add_order!("prac-20261125-02", "USDG/USD", "buy", 10.0; status = "partially_filled", filled = 3.0, limit_price = 1.0)
    rp_add_order!("prac-20261125-03", "", "sell", 4.0; status = "partially_filled", filled = 1.0, limit_price = -2.84,
        legs = [("AAPL261218C00355000", "sell"), ("AAPL261218C00360000", "buy")])
    rp_add_order!("prac-20261125-04", "SPY261218P00575000", "buy", 3.0; status = "partially_filled", filled = 1.0,
        limit_price = 1.11, intent = "buy_to_close")
    rp_add_order!("prac-20261125-05", "SPY", "buy", 2.0; limit_price = 716.89)
    rp_add_order!("prac-20261125-06", "SPY", "buy", 4.0; limit_price = 716.89)

    # An order without a fill still gets the replacement, and no cancel -
    rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-05", "716.5"]; client = rp_client, dir = dir)
    end
    @test length(rp_mock["patches"]) == 1 && rp_mock["patches"][1]["client_order_id"] == "prac-20261125-05-1"
    @test !any(startswith.(rp_mock["targets"], "DELETE"))

    # A stock order with 4 of 10 filled is canceled. The cancel finishes with 5 filled, and the 5 that did not fill go
    # out as a new limit order at the new price -
    rp_mock["cancel_after"] = 1
    rp_mock["cancel_fills"]["prac-20261125-01"] = 5.0
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-01", "716.5"]; client = rp_client, dir = dir)
    end
    @test occursin("The order prac-20261125-01, buy 10 of SPY, has 4 filled, so the price change cancels " *
        "prac-20261125-01 and sends " *
        "the unfilled quantity, 6, as a new limit order at 716.5 with the tag prac-20261125-01-1.", out.printed)
    @test occursin("Sent prac-20261125-01-1: buy 5 of SPY at a limit of 716.5. Alpaca's status: accepted.", out.printed)
    @test length(rp_mock["patches"]) == 1
    @test count(startswith.(rp_mock["targets"], "DELETE /v2/orders/" * rp_mock["orders"][1]["id"])) == 1
    body = rp_mock["bodies"][end]
    @test body["client_order_id"] == "prac-20261125-01-1" && body["type"] == "limit" && body["qty"] == "5"
    @test parse(Float64, string(body["limit_price"])) == 716.5 && body["symbol"] == "SPY"
    rows = rp_sent(dir)
    @test rows.tag[2:3] == ["prac-20261125-01", "prac-20261125-01-1"] && rows.status[2:3] == ["canceled", "sent"]
    @test rows.message[2:3] == ["canceled", "accepted"] && all(rows.route[2:3] .== "orders")
    @test rows.type[2:3] == ["limit", "limit"] && rows.limit_price[2:3] == [716.89, 716.5] && rows.qty[2:3] == [10.0, 5.0]

    # USDG, a credit spread, and a closing put with a fill go out the same way, each at its rounded price -
    rp_mock["cancel_after"] = 0
    for (tag, price) ∈ (("prac-20261125-02", "0.99996"), ("prac-20261125-03", "-2.904"), ("prac-20261125-04", "1.2"))
        rp_with_answers("y\n") do
            orders_main(["price", tag, price]; client = rp_client, dir = dir)
        end
    end
    @test length(rp_mock["patches"]) == 1
    (usdg, spread, put) = rp_mock["bodies"][(end - 2):end]
    @test usdg["symbol"] == "USDG/USD" && usdg["time_in_force"] == "gtc" && usdg["type"] == "limit" && usdg["qty"] == "7"
    @test parse(Float64, string(usdg["limit_price"])) == 1.0
    @test spread["order_class"] == "mleg" && spread["type"] == "limit" && spread["qty"] == "3"
    @test parse(Float64, string(spread["limit_price"])) == -2.9
    @test [leg["position_intent"] for leg ∈ spread["legs"]] == ["sell_to_open", "buy_to_open"]
    @test put["symbol"] == "SPY261218P00575000" && put["position_intent"] == "buy_to_close" && put["type"] == "limit"
    @test put["qty"] == "2" && parse(Float64, string(put["limit_price"])) == 1.2
    rows = rp_sent(dir)
    @test rows.status[4:9] == ["canceled", "sent", "canceled", "sent", "canceled", "sent"]
    @test rows.tag[[5, 7, 9]] == ["prac-20261125-02-1", "prac-20261125-03-1", "prac-20261125-04-1"]
    @test rows.limit_price[[5, 7, 9]] == [1.0, -2.9, 1.2] && rows.symbol[7] == "AAPL" && rows.qty[7] == 3.0

    # An order that fills while the question waits is canceled instead of replaced -
    rp_mock["read_fills"]["prac-20261125-06"] = (2, 1.0)
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-06", "716.0"]; client = rp_client, dir = dir)
    end
    @test occursin("Change prac-20261125-06, buy 4 of SPY, from a limit of 716.89 to 716.0.", out.printed)
    @test occursin("The order prac-20261125-06 filled 1 while you answered, so the price change cancels " *
        "prac-20261125-06 and sends the quantity that has not filled as a new limit order at 716.0 with the tag " *
        "prac-20261125-06-1.", out.printed)
    @test length(rp_mock["patches"]) == 1
    @test rp_mock["bodies"][end]["client_order_id"] == "prac-20261125-06-1" && rp_mock["bodies"][end]["qty"] == "3"
    @test rp_mock["bodies"][end]["type"] == "limit"

    # A cancel that does not finish in time sends nothing. The same command later sends the unfilled quantity once -
    rp_reset!()
    dir = mktempdir()
    rp_fill_ticket(dir)
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "partially_filled", filled = 4.0, limit_price = 716.89)
    rp_mock["cancel_after"] = -1
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-01", "716.5"]; client = rp_client, dir = dir, cancel_wait = 0.6)
    end
    @test occursin("Alpaca has not finished the cancel of prac-20261125-01 (status pending_cancel), so no new limit " *
        "order was sent. Run julia --project=. --startup-file=no run.jl orders price prac-20261125-01 716.5 again in " *
        "a minute.", out.printed)
    @test isempty(rp_mock["bodies"])
    rp_mock["orders"][1]["status"] = "canceled"
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-01", "716.5"]; client = rp_client, dir = dir)
    end
    @test occursin("The order prac-20261125-01 is canceled with 6 unfilled. Send the unfilled quantity as a new limit " *
        "order at 716.5 with the tag prac-20261125-01-1.", out.printed)
    @test length(rp_mock["bodies"]) == 1 && rp_mock["bodies"][1]["qty"] == "6" && rp_mock["bodies"][1]["type"] == "limit"
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-01", "716.5"]; client = rp_client, dir = dir)
    end
    @test occursin("The replacement order prac-20261125-01-1 of the ticket order prac-20261125-01 is still open, with " *
        "the status accepted, so no new limit order was sent. To change the order prac-20261125-01-1, run julia " *
        "--project=. --startup-file=no run.jl orders price prac-20261125-01-1 716.5.", out.printed)
    @test length(rp_mock["bodies"]) == 1

    # A cancel that fills the rest sends nothing, and a new limit order that Alpaca refuses is recorded with the
    # command that sends it again -
    rp_add_order!("prac-20261125-05", "SPY", "buy", 2.0; status = "partially_filled", filled = 1.0, limit_price = 716.89)
    rp_add_order!("prac-20261125-06", "SPY", "buy", 4.0; status = "partially_filled", filled = 1.0, limit_price = 716.89)
    rp_mock["cancel_after"] = 0
    rp_mock["cancel_fills"]["prac-20261125-05"] = 2.0
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-05", "716.5"]; client = rp_client, dir = dir)
    end
    @test occursin("The order prac-20261125-05 has no unfilled quantity, so no new limit order was sent.", out.printed)
    rp_mock["refuse_symbols"] = ["SPY"]
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-06", "716.5"]; client = rp_client, dir = dir)
    end
    @test occursin("The new limit order prac-20261125-06-1 was not placed.", out.printed)
    @test occursin("To send the unfilled quantity again, run julia --project=. --startup-file=no run.jl orders price " *
        "prac-20261125-06 716.5.", out.printed)
    rows = rp_sent(dir)
    @test rows.tag[end] == "prac-20261125-06-1" && rows.status[end] == "refused" && rows.type[end] == "limit"
    @test rows.limit_price[end] == 716.5 && rows.message[end] == "insufficient buying power, the order needs more cash"
end

@testset "orders: a price change with a fill counts once in the next run" begin
    rp_reset!()
    dir = mktempdir()
    day = Date(2026, 11, 25)
    write_ticket([Order(:stock, "SPY", :buy, 10.0, Leg[], "", "equity sleeve")], day, dir, new_book(100_000.0), rp_quotes)

    # The order filled 4 of 10, and its cancel finishes with 5. The new limit order fills the other 5 -
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "partially_filled", filled = 4.0, limit_price = 716.89)
    rp_mock["cancel_fills"]["prac-20261125-01"] = 5.0
    rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-01", "716.5"]; client = rp_client, dir = dir)
    end
    @test rp_mock["orders"][end]["client_order_id"] == "prac-20261125-01-1" && rp_mock["orders"][end]["qty"] == "5"
    rp_mock["orders"][end]["status"] = "filled"
    rp_mock["orders"][end]["filled_qty"] = "5"

    # The next run matches both orders to the ticket order, and their fills add up to the ticket's 10 shares -
    rows = redirect_stdout(devnull) do
        reconcile!(rp_client, dir; today = day + Day(1), cancel_wait = 1.0)
    end
    @test sort(rows.tag) == ["prac-20261125-01", "prac-20261125-01-1"]
    @test all(rows.matched) && all(rows.ordered .== 10.0) && sum(rows.filled) == 10.0
    @test check_paper_fills(dir)

    # The report counts the ticket order once, filled in full -
    write(joinpath(dir, "books.csv"), "date,alpaca_equity,income,interest,fund_value\n$(day),100000.0,0.0,0.0,100000.0\n")
    html = paper_html((deploy = "fund_a", paper = read_paper_log(dir)))
    @test occursin("holds 2 rows for 1 order: 1 matched order filled in full, 0 filled in part, 0 did not fill, and " *
        "0 orders are not matched.", html)
end

@testset "orders: market" begin
    rp_reset!()
    dir = mktempdir()
    write_ticket(rp_ticket_orders(), Date(2026, 11, 25), dir, rp_ticket_book(), rp_quotes)

    # The cash-secured put of the ticket sells 3 contracts, so that a retry after a fill of 1 sends the other 2 -
    put_ticket = TOML.parsefile(joinpath(dir, "ticket-2026-11-25.toml"))
    put_ticket["orders"][2]["qty"] = 3
    open(joinpath(dir, "ticket-2026-11-25.toml"), "w") do io
        TOML.print(io, put_ticket; sorted = true)
    end
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "partially_filled", filled = 4.0, limit_price = 716.89)
    rp_add_order!("prac-20261125-03", "", "sell", 2.0; limit_price = -2.84,
        legs = [("AAPL261218C00355000", "sell"), ("AAPL261218C00360000", "buy")])
    rp_add_order!("prac-20261125-04", "USDG/USD", "buy", 10.0; limit_price = 1.0)
    rp_add_order!("prac-20261125-05", "SPY261218P00575000", "buy", 1.0; limit_price = 1.11, intent = "buy_to_close")

    # A stock order: the cancel finishes with 5 filled, and the 5 unfilled shares go out at market -
    rp_mock["cancel_after"] = 1
    rp_mock["cancel_fills"]["prac-20261125-01"] = 5.0
    out = rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-01"]; client = rp_client, dir = dir)
    end
    body = rp_mock["bodies"][end]
    @test body["client_order_id"] == "prac-20261125-01-1" && body["type"] == "market" && !haskey(body, "limit_price")
    @test body["qty"] == "5" && body["symbol"] == "SPY" && body["time_in_force"] == "day"
    @test occursin("Sent prac-20261125-01-1: buy 5 of SPY at market. Alpaca's status: accepted.", out.printed)

    # USDG, a closing put, and a credit spread go out at market too -
    for tag ∈ ("prac-20261125-04", "prac-20261125-05", "prac-20261125-03")
        rp_with_answers("y\n") do
            orders_main(["market", tag]; client = rp_client, dir = dir)
        end
    end
    (usdg, put, spread) = rp_mock["bodies"][(end - 2):end]
    @test usdg["symbol"] == "USDG/USD" && usdg["time_in_force"] == "gtc" && usdg["type"] == "market" && usdg["qty"] == "10"
    @test put["symbol"] == "SPY261218P00575000" && put["position_intent"] == "buy_to_close" && put["type"] == "market"
    @test spread["order_class"] == "mleg" && spread["type"] == "market" && !haskey(spread, "limit_price") && spread["qty"] == "2"
    @test [leg["position_intent"] for leg ∈ spread["legs"]] == ["sell_to_open", "buy_to_open"]
    rows = rp_sent(dir)
    @test rows.status == ["canceled", "sent", "canceled", "sent", "canceled", "sent", "canceled", "sent"]
    @test rows.tag[[2, 4, 6, 8]] == ["prac-20261125-01-1", "prac-20261125-04-1", "prac-20261125-05-1", "prac-20261125-03-1"]
    @test all(rows.type[[2, 4, 6, 8]] .== "market") && all(ismissing.(rows.limit_price[[2, 4, 6, 8]]))
    @test rows.qty[2] == 5.0 && rows.symbol[8] == "AAPL"

    # A cancel that does not finish in time sends nothing, and the same command later sends the unfilled quantity once -
    rp_add_order!("prac-20261125-02", "SPY261218P00575000", "sell", 3.0; limit_price = 1.11, intent = "sell_to_open")
    rp_mock["cancel_after"] = -1
    out = rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-02"]; client = rp_client, dir = dir, cancel_wait = 0.6)
    end
    @test occursin("Alpaca has not finished the cancel of prac-20261125-02 (status pending_cancel), so no market order " *
        "was sent. Run julia --project=. --startup-file=no run.jl orders market prac-20261125-02 again in a minute.", out.printed)
    posts = length(rp_mock["bodies"])
    rp_mock["orders"][end]["status"] = "canceled"
    rp_mock["orders"][end]["filled_qty"] = "1"
    out = rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-02"]; client = rp_client, dir = dir)
    end
    @test occursin("The order prac-20261125-02 is canceled with 2 unfilled.", out.printed)
    @test length(rp_mock["bodies"]) == posts + 1 && rp_mock["bodies"][end]["qty"] == "2"
    @test rp_mock["bodies"][end]["client_order_id"] == "prac-20261125-02-1"

    # Now the open market replacement can still fill, so a third try sends nothing and names the command that cancels
    # it -
    out = rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-02"]; client = rp_client, dir = dir)
    end
    @test occursin("The replacement order prac-20261125-02-1 of the ticket order prac-20261125-02 is still open, with " *
        "the status accepted, so no market order was sent. To cancel the order prac-20261125-02-1, run julia " *
        "--project=. --startup-file=no run.jl orders cancel prac-20261125-02-1.", out.printed)
    @test length(rp_mock["bodies"]) == posts + 1

    # A market order that Alpaca refuses is recorded, and the retry takes the next free tag -
    rp_add_order!("prac-20261125-06", "KO", "buy", 7.0; status = "canceled", filled = 0.0, limit_price = 70.0)
    ko_ticket = TOML.parsefile(joinpath(dir, "ticket-2026-11-25.toml"))
    push!(ko_ticket["orders"], Dict{String,Any}("tag" => "prac-20261125-06", "asset" => "stock", "symbol" => "KO",
        "side" => "buy", "qty" => 7, "type" => "limit", "limit_price" => 70.0, "time_in_force" => "day",
        "tool" => "submit_order", "reason" => "equity sleeve"))
    open(joinpath(dir, "ticket-2026-11-25.toml"), "w") do io
        TOML.print(io, ko_ticket; sorted = true)
    end
    rp_mock["refuse_symbols"] = ["KO"]
    out = rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-06"]; client = rp_client, dir = dir)
    end
    @test occursin("The market order prac-20261125-06-1 was not placed.", out.printed)
    @test occursin("To send the unfilled quantity again, run julia --project=. --startup-file=no run.jl orders market " *
        "prac-20261125-06.", out.printed)
    @test rp_sent(dir).status[end] == "refused"
    rp_mock["refuse_symbols"] = String[]
    rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-06"]; client = rp_client, dir = dir)
    end
    @test rp_mock["bodies"][end]["client_order_id"] == "prac-20261125-06-2" && rp_mock["bodies"][end]["qty"] == "7"
    @test rp_sent(dir).status[end] == "sent"
end

@testset "orders: an older ticket's order, and a retry of a ticket order and its replacements" begin
    rp_reset!()
    dir = mktempdir()
    day = Date(2026, 11, 25)
    spy = [Order(:stock, "SPY", :buy, 10.0, Leg[], "", "equity sleeve")]

    # Two tickets of the same day order 10 SPY each. The first order was canceled with no fill, and the second filled -
    write_ticket(spy, day, dir, new_book(100_000.0), rp_quotes)
    write_ticket(spy, day, dir, new_book(100_000.0), rp_quotes)
    first_tag = TOML.parsefile(joinpath(dir, "ticket-2026-11-25.toml"))["orders"][1]["tag"]
    second_tag = TOML.parsefile(joinpath(dir, "ticket-2026-11-25-2.toml"))["orders"][1]["tag"]
    @test first_tag != second_tag
    first_order = rp_add_order!(first_tag, "SPY", "buy", 10.0; status = "canceled", filled = 0.0, limit_price = 716.89)
    rp_add_order!(second_tag, "SPY", "buy", 10.0; status = "filled", filled = 10.0, limit_price = 716.89)

    # A retry of the first ticket's order sends nothing, at market or at a new price, and gives the command that sends
    # the newest ticket -
    for words ∈ (["market", first_tag], ["price", first_tag, "716.5"])
        out = rp_with_answers("y\n") do
            orders_main(words; client = rp_client, dir = dir)
        end
        @test occursin("The order $(first_tag) belongs to the ticket logs/paper/ticket-2026-11-25.toml, which is not " *
            "the newest ticket in logs/paper, so no new order was sent. To place the fund's orders for today, run julia " *
            "--project=. --startup-file=no run.jl paper --send.", out.printed)
    end
    @test isempty(rp_mock["bodies"])

    # The first ticket's order is still open, as when the older ticket was placed late. The price and market commands
    # do not change it, with no cancel, no new price, and no new order. The cancel command still cancels it -
    first_order["status"] = "new"
    for words ∈ (["market", first_tag], ["price", first_tag, "716.5"])
        out = rp_with_answers("y\n") do
            orders_main(words; client = rp_client, dir = dir)
        end
        @test occursin("The order $(first_tag) belongs to the ticket logs/paper/ticket-2026-11-25.toml, which is not " *
            "the newest ticket in logs/paper, so the order was not changed. To cancel the order, run julia --project=. " *
            "--startup-file=no run.jl orders cancel $(first_tag).", out.printed)
    end
    @test isempty(rp_mock["bodies"]) && isempty(rp_mock["patches"]) && !any(startswith.(rp_mock["targets"], "DELETE"))
    rp_with_answers("y\n") do
        orders_main(["cancel", first_tag]; client = rp_client, dir = dir)
    end
    @test count(startswith.(rp_mock["targets"], "DELETE /v2/orders/" * first_order["id"])) == 1
    @test first_order["status"] == "canceled"

    # A later replacement that Alpaca rejected, or that was canceled with no fill, holds nothing, so the retry sends the
    # quantity that the ticket order and its replacements did not fill, with the next free tag -
    for later_status ∈ ("rejected", "canceled")
        rp_reset!()
        dir = mktempdir()
        write_ticket(spy, day, dir, new_book(100_000.0), rp_quotes)
        rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "canceled", filled = 4.0, limit_price = 716.89)
        rp_add_order!("prac-20261125-01-1", "SPY", "buy", 6.0; status = later_status, filled = 0.0, type = "market",
            limit_price = nothing)
        out = rp_with_answers("y\n") do
            orders_main(["market", "prac-20261125-01"]; client = rp_client, dir = dir)
        end
        @test occursin("The ticket order prac-20261125-01 and its replacements are no longer open, and together they " *
            "filled 4 of the 10 that the ticket ordered. Send the unfilled quantity, 6, as a market order with the tag " *
            "prac-20261125-01-2.", out.printed)
        @test length(rp_mock["bodies"]) == 1 && rp_mock["bodies"][1]["client_order_id"] == "prac-20261125-01-2"
        @test rp_mock["bodies"][1]["qty"] == "6"
    end

    # A later replacement canceled with 2 of its 6 filled leaves 4 of the ticket's 10. The retry from the replacement's
    # tag sends the 4. The new market order is open, so a retry from the ticket order's tag sends nothing and names the
    # command that cancels it -
    rp_reset!()
    dir = mktempdir()
    write_ticket(spy, day, dir, new_book(100_000.0), rp_quotes)
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "canceled", filled = 4.0, limit_price = 716.89)
    rp_add_order!("prac-20261125-01-1", "SPY", "buy", 6.0; status = "canceled", filled = 2.0, type = "market",
        limit_price = nothing)
    out = rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-01-1"]; client = rp_client, dir = dir)
    end
    @test occursin("together they filled 6 of the 10 that the ticket ordered. Send the unfilled quantity, 4, as a " *
        "market order with the tag prac-20261125-01-2.", out.printed)
    @test length(rp_mock["bodies"]) == 1 && rp_mock["bodies"][1]["qty"] == "4"
    @test rp_mock["bodies"][1]["client_order_id"] == "prac-20261125-01-2"
    out = rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-01"]; client = rp_client, dir = dir)
    end
    @test occursin("The replacement order prac-20261125-01-2 of the ticket order prac-20261125-01 is still open, with " *
        "the status accepted, so no market order was sent. To cancel the order prac-20261125-01-2, run julia " *
        "--project=. --startup-file=no run.jl orders cancel prac-20261125-01-2.", out.printed)
    @test length(rp_mock["bodies"]) == 1

    # The original was replaced at a new price, and Alpaca rejected the replacement with no fill. The price command
    # sends the ticket's 10 shares from either tag, with the next tag -
    for retry_tag ∈ ("prac-20261125-01", "prac-20261125-01-1")
        rp_reset!()
        dir = mktempdir()
        write_ticket(spy, day, dir, new_book(100_000.0), rp_quotes)
        rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "replaced", filled = 0.0, limit_price = 716.89)
        rp_add_order!("prac-20261125-01-1", "SPY", "buy", 10.0; status = "rejected", filled = 0.0, limit_price = 716.5)
        out = rp_with_answers("y\n") do
            orders_main(["price", retry_tag, "717"]; client = rp_client, dir = dir)
        end
        @test occursin("The ticket order prac-20261125-01 and its replacements are no longer open, and together they " *
            "filled 0 of the 10 that the ticket ordered. Send the unfilled quantity, 10, as a new limit order at 717.0 " *
            "with the tag prac-20261125-01-2.", out.printed)
        @test length(rp_mock["bodies"]) == 1 && rp_mock["bodies"][1]["client_order_id"] == "prac-20261125-01-2"
        @test rp_mock["bodies"][1]["qty"] == "10" && parse(Float64, string(rp_mock["bodies"][1]["limit_price"])) == 717.0
    end

    # The ticket order and its replacements filled the ticket's quantity, so nothing is sent -
    rp_reset!()
    dir = mktempdir()
    write_ticket(spy, day, dir, new_book(100_000.0), rp_quotes)
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "canceled", filled = 4.0, limit_price = 716.89)
    rp_add_order!("prac-20261125-01-1", "SPY", "buy", 6.0; status = "canceled", filled = 6.0, type = "market",
        limit_price = nothing)
    out = rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-01"]; client = rp_client, dir = dir)
    end
    @test occursin("The ticket order prac-20261125-01 and its replacements filled the 10 that the ticket ordered, so no " *
        "market order was sent.", out.printed)
    @test isempty(rp_mock["bodies"])

    # A paper run writes a newer ticket while the question waits. After the yes answer, the market and price commands
    # refuse the order of the older ticket, with no cancel, no new price, and no new order -
    open_message(t) = "The order $(t) belongs to the ticket logs/paper/ticket-2026-11-25.toml, which is not the newest " *
        "ticket in logs/paper, so the order was not changed. To cancel the order, run julia --project=. " *
        "--startup-file=no run.jl orders cancel $(t)."
    closed_message(t) = "The order $(t) belongs to the ticket logs/paper/ticket-2026-11-25.toml, which is not the " *
        "newest ticket in logs/paper, so no new order was sent. To place the fund's orders for today, run julia " *
        "--project=. --startup-file=no run.jl paper --send."
    for (words, status, filled, expected) ∈ ((["market", "prac-20261125-01"], "canceled", 0.0, closed_message),
        (["market", "prac-20261125-01"], "new", 0.0, open_message),
        (["price", "prac-20261125-01", "716.5"], "new", 0.0, open_message),
        (["price", "prac-20261125-01", "716.5"], "partially_filled", 4.0, open_message))
        rp_reset!()
        dir = mktempdir()
        write_ticket(spy, day, dir, new_book(100_000.0), rp_quotes)
        rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = status, filled = filled, limit_price = 716.89)
        race_dir = dir
        rp_mock["list_hook"] = function ()
            write_ticket(spy, day, race_dir, new_book(100_000.0), rp_quotes)
            return nothing
        end
        out = rp_with_answers("y\n") do
            orders_main(words; client = rp_client, dir = dir)
        end
        @test isnothing(rp_mock["list_hook"]) && isfile(joinpath(dir, "ticket-2026-11-25-2.toml"))
        @test occursin("?", out.printed) && occursin(expected("prac-20261125-01"), out.printed)
        @test isempty(rp_mock["bodies"]) && isempty(rp_mock["patches"]) && !any(startswith.(rp_mock["targets"], "DELETE"))
    end

    # Alpaca's list of at most 500 orders left out the original, whose 4 filled shares fills.csv holds. The retry of its
    # rejected replacement counts them, and sends 6, not 10 -
    rp_reset!()
    dir = mktempdir()
    write_ticket(spy, day, dir, new_book(100_000.0), rp_quotes)
    write(joinpath(dir, "fills.csv"), "date,tag,symbol,side,ordered,filled,average_price,status,matched\n" *
        "$(day),prac-20261125-01,SPY,buy,10.0,4.0,716.89,partially_filled,true\n")
    rp_add_order!("prac-20261125-01-1", "SPY", "buy", 6.0; status = "rejected", filled = 0.0, type = "market",
        limit_price = nothing)
    out = rp_with_answers("y\n") do
        orders_main(["market", "prac-20261125-01-1"]; client = rp_client, dir = dir)
    end
    @test occursin("The ticket order prac-20261125-01 and its replacements are no longer open, and together they " *
        "filled 4 of the 10 that the ticket ordered. Send the unfilled quantity, 6, as a market order with the tag " *
        "prac-20261125-01-2.", out.printed)
    @test length(rp_mock["bodies"]) == 1 && rp_mock["bodies"][1]["qty"] == "6"
    @test rp_mock["bodies"][1]["client_order_id"] == "prac-20261125-01-2"

    # An open market replacement has no price to change, so a price retry names the command that cancels it -
    rp_reset!()
    dir = mktempdir()
    write_ticket(spy, day, dir, new_book(100_000.0), rp_quotes)
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "canceled", filled = 4.0, limit_price = 716.89)
    rp_add_order!("prac-20261125-01-1", "SPY", "buy", 6.0; status = "accepted", filled = 0.0, type = "market",
        limit_price = nothing)
    out = rp_with_answers("y\n") do
        orders_main(["price", "prac-20261125-01", "717"]; client = rp_client, dir = dir)
    end
    @test occursin("The replacement order prac-20261125-01-1 of the ticket order prac-20261125-01 is still open, with " *
        "the status accepted, so no new limit order was sent. To cancel the order prac-20261125-01-1, run julia " *
        "--project=. --startup-file=no run.jl orders cancel prac-20261125-01-1.", out.printed)
    @test isempty(rp_mock["bodies"])
end

# ---------------------------------------------------------------------------------------------------------
# Items 6 and 8: reconcile! waits for its cancels, and matches the replacement orders.
# ---------------------------------------------------------------------------------------------------------

@testset "reconcile: cancel wait and replacement orders" begin
    rp_reset!()
    dir = mktempdir()
    day = Date(2026, 11, 25)
    book = new_book(100_000.0)
    stock(symbol, qty, reason) = Order(:stock, symbol, :buy, qty, Leg[], "", reason)
    write_ticket([stock("SPY", 10.0, "equity sleeve"), stock("AAPL", 5.0, "equity sleeve"), stock("SGOV", 3.0, "fixed income")],
        day, dir, book, rp_quotes)

    # The ticket order -01 filled 4 of 10 and was replaced at market by -01-1, which filled the other 6. The order -02
    # still works with 2 filled, and its cancel finishes at the second read with 3 filled. The order -03 has a
    # replacement -03-1 whose fill goes past the ticket's quantity -
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "canceled", filled = 4.0)
    rp_add_order!("prac-20261125-01-1", "SPY", "buy", 6.0; status = "filled", filled = 6.0, type = "market", limit_price = nothing)
    rp_add_order!("prac-20261125-02", "AAPL", "buy", 5.0; status = "partially_filled", filled = 2.0)
    rp_add_order!("prac-20261125-03", "SGOV", "buy", 3.0; status = "filled", filled = 3.0)
    rp_add_order!("prac-20261125-03-1", "SGOV", "buy", 3.0; status = "filled", filled = 3.0)
    rp_mock["cancel_after"] = 1
    rp_mock["cancel_fills"]["prac-20261125-02"] = 3.0
    rows = redirect_stdout(devnull) do
        reconcile!(rp_client, dir; today = day + Day(1), cancel_wait = 5.0)
    end
    @test rp_mock["polls"][rp_mock["orders"][3]["id"]] == 2
    by_tag = Dict(rows.tag[k] => k for k ∈ 1:nrow(rows))
    @test sort(rows.tag) == ["prac-20261125-01", "prac-20261125-01-1", "prac-20261125-02", "prac-20261125-03", "prac-20261125-03-1"]
    @test rows.matched[by_tag["prac-20261125-01"]] && rows.matched[by_tag["prac-20261125-01-1"]]
    @test rows.ordered[by_tag["prac-20261125-01-1"]] == 10.0 && rows.date[by_tag["prac-20261125-01-1"]] == day
    @test rows.status[by_tag["prac-20261125-01-1"]] == "filled"
    @test rows.filled[by_tag["prac-20261125-02"]] == 3.0 && rows.matched[by_tag["prac-20261125-02"]]
    @test rows.matched[by_tag["prac-20261125-03"]] && !rows.matched[by_tag["prac-20261125-03-1"]]

    # The report counts each ticket order once, shows the ticket's limit for a replacement, and names its ticket order -
    write(joinpath(dir, "books.csv"), "date,alpaca_equity,income,interest,fund_value\n$(day),100000.0,0.0,0.0,100000.0\n")
    paper = read_paper_log(dir)
    html = paper_html((deploy = "fund_a", paper = paper))
    @test occursin("The file logs/paper/fills.csv holds 5 rows for 3 orders: 2 matched orders filled in full, 1 filled " *
        "in part, 0 did not fill, and 0 orders are not matched.", html)
    @test occursin("A replacement order, whose tag adds -1, -2, and so on to the tag of its ticket order, shows the " *
        "ticket's quantity as ordered and counts with that ticket order.", html)

    # The lead gives the rule of the ticket orders, and the next paragraph gives the rule of the replacement orders -
    @test occursin("0 orders are not matched. An order with the tag of its ticket order is matched when it has the " *
        "symbol, the side, and the quantity of that ticket order. A replacement order matches by the rule in the next " *
        "paragraph. Every other order is not matched, such as an order that Alpaca never received or an order without " *
        "a ticket tag.</p><p class=\"note\">A replacement order, whose tag adds", replace(html, r">\s+<" => "><"))
    @test !occursin("differs from its ticket order", html)

    # Each row's label comes from its own status: the replacement -01-1 filled its 6 shares, so it reads Filled -
    replacement_row = split(split(html, "<code>prac-20261125-01-1</code>")[2], "</tr>")[1]
    @test occursin("Filled</span>", replacement_row) && !occursin("Partly filled", replacement_row)

    # A ticket order whose only row is a replacement is explained by the same lead -
    lone = mktempdir()
    write_ticket([stock("SPY", 10.0, "equity sleeve")], day, lone, book, rp_quotes)
    write(joinpath(lone, "fills.csv"), "date,tag,symbol,side,ordered,filled,average_price,status,matched\n" *
        "$(day),prac-20261125-01-1,SPY,buy,10.0,6.0,716.5,filled,true\n")
    write(joinpath(lone, "books.csv"), "date,alpaca_equity,income,interest,fund_value\n$(day),100000.0,0.0,0.0,100000.0\n")
    lone_html = paper_html((deploy = "fund_a", paper = read_paper_log(lone)))
    @test occursin("holds 1 order: 0 matched orders filled in full, 1 filled in part, 0 did not fill", lone_html)
    @test occursin("A replacement order, whose tag adds -1, -2, and so on to the tag of its ticket order, shows the " *
        "ticket's quantity as ordered and counts with that ticket order.", lone_html)
    @test occursin("(for <code>prac-20261125-01</code>)", lone_html) && occursin("Filled</span>", lone_html)
    @test occursin("<code>prac-20261125-01-1</code> (for <code>prac-20261125-01</code>)", html)
    @test occursin("Ticket limit (USD)", html)
    limit_spy = exact_text(paper.tickets.limit_price[1], 2, 4)
    @test count(">$(limit_spy)<", html) == 2

    # The paper check accepts a replacement tag of a ticket order, and refuses one of no ticket order -
    @test check_paper_fills(dir)
    open(joinpath(dir, "fills.csv"), "a") do io
        println(io, "$(day),prac-20261125-09-1,KO,buy,1.0,1.0,70.0,filled,true")
    end
    message = try
        check_paper_fills(dir)
        ""
    catch e
        sprint(showerror, e)
    end
    @test occursin("its tag prac-20261125-09-1 is not an order of a ticket in logs/paper", message)

    # A cancel that never finishes stops the wait after cancel_wait seconds, and the order waits for the next run -
    rp_reset!()
    dir = mktempdir()
    write_ticket([stock("SPY", 10.0, "equity sleeve")], day, dir, book, rp_quotes)
    rp_add_order!("prac-20261125-01", "SPY", "buy", 10.0; status = "partially_filled", filled = 2.0)
    rp_mock["cancel_after"] = -1
    started = time()
    rows = redirect_stdout(devnull) do
        reconcile!(rp_client, dir; today = day + Day(1), cancel_wait = 1.0)
    end
    @test time() - started < 10.0
    @test rp_mock["polls"][rp_mock["orders"][1]["id"]] >= 2
    @test nrow(rows) == 0
end

# ---------------------------------------------------------------------------------------------------------
# Items 1, 2, 3, and 9: paper runs of fund A against the mock.
# ---------------------------------------------------------------------------------------------------------

# One paper run of a fund against the mock. Returns the error the run stopped with, or nothing, and what it printed -
function rp_run(fund, dir::String; order_type::String = "limit")
    caught = nothing
    printed = ""
    try
        printed = rp_printed() do
            rp_box.paper_run(fund, rp_settings; send = false, order_type = order_type, client = rp_client, dir = dir,
                today = rp_days[rp_mock["day"]], cancel_wait = 2.0)
        end
    catch e
        caught = e
    end
    return (error = caught, printed = printed)
end

# The fund's orders that paper_run computes, rebuilt from the same mock answers and a state: the oracle of a ticket -
function rp_expected(fund, dir::String, state::Dict{String,Any}, last_run)
    universe = rp_box.load_universe(joinpath(_ROOT, "data", "universe.csv"))
    account = rp_box.alpaca_call(Alpaca.api, "the account", rp_client, Alpaca.MyAccountEndpointModel())
    positions = rp_box.alpaca_call(Alpaca.api, "the positions", rp_client, Alpaca.MyPositionsEndpointModel())
    view = rp_box.paper_view(rp_client, rp_settings, fund.estimates, universe.ticker;
        required = rp_box.required_tickers(fund, positions), notes = String[], state = state, last_run = last_run)
    book = rp_box.alpaca_book(account, positions, rp_box.read_log(joinpath(dir, "ledger.csv")), universe.ticker)
    proposed = rp_box.fund_orders(fund, view, book, state, rp_settings; notes = String[])
    checked = rp_box.check_orders(proposed, view, book, fund, rp_settings; notes = String[])
    held = rp_box.drop_unheld_calls(checked, book; notes = String[])
    return (whole = rp_box.whole_share_orders(held, book)[1], state = state, view = view)
end
rp_entry_text(entry) = "$(entry["side"]) $(Float64(entry["qty"])) " *
    (entry["asset"] == "option" ? join([leg["symbol"] for leg ∈ entry["legs"]], " ") : entry["symbol"]) * " ($(entry["reason"]))"
rp_order_text(order) = "$(order.side) $(order.quantity) " *
    (order.asset == :option ? join([rp_box.occ_symbol(leg) for leg ∈ order.legs], " ") : order.symbol) * " ($(order.reason))"

@testset "a second run on the same day keeps the stock and bond orders" begin
    rp_reset!()
    dir = mktempdir()

    # The first run of day 1 picks the stocks and the bond fund -
    first = rp_run(rp_fund_a, dir)
    @test first.error === nothing
    first_toml = joinpath(dir, "ticket-$(rp_days[1]).toml")
    first_entries = TOML.parsefile(first_toml)["orders"]
    @test any(e -> occursin("(first pick)", e["reason"]) && e["asset"] == "stock" && e["symbol"] != "SGOV", first_entries)
    @test any(e -> e["symbol"] == "SGOV" && occursin("fixed income sleeve (first pick)", e["reason"]), first_entries)
    start = rp_box.load_day_start(dir)
    @test start.date == rp_days[1] && isempty(start.state)
    @test length(rp_box.load_state(dir)["ξ_history"]) == 1

    # The hint gives the full command that sends this ticket -
    md_path = joinpath(dir, "ticket-$(rp_days[1]).md")
    @test occursin("To place the orders from the terminal without an AI assistant, run julia --project=. " *
        "--startup-file=no run.jl paper --send " * relpath(md_path, _ROOT) * ", which asks y or n for each order.",
        first.printed)

    # Only the first three stock orders fill. A second run on the same day orders what the account still does not hold:
    # the other stocks and the bond fund, as the first pick, from the state before the day's first run -
    stock_tags = [e["tag"] for e ∈ first_entries if e["asset"] == "stock" && e["symbol"] != "SGOV"]
    filled_tags = stock_tags[1:3]
    rp_place_ticket!(first_toml; skip = [e["tag"] for e ∈ first_entries if !(e["tag"] in filled_tags)])
    second = rp_run(rp_fund_a, dir)
    @test second.error === nothing
    second_entries = TOML.parsefile(joinpath(dir, "ticket-$(rp_days[1])-2.toml"))["orders"]
    expected = rp_expected(rp_fund_a, dir, Dict{String,Any}(), rp_days[1])
    @test [rp_entry_text(e) for e ∈ second_entries] == [rp_order_text(o) for o ∈ expected.whole]
    @test any(e -> e["symbol"] == "SGOV" && occursin("fixed income sleeve (first pick)", e["reason"]), second_entries)
    filled_symbols = [e["symbol"] for e ∈ first_entries if e["tag"] in filled_tags]
    unfilled = [e for e ∈ first_entries if e["asset"] == "stock" && !(e["tag"] in filled_tags)]
    for e ∈ unfilled
        @test any(s -> s["symbol"] == e["symbol"] && s["qty"] == e["qty"] && s["reason"] == e["reason"], second_entries)
    end
    @test !any(s -> s["asset"] == "stock" && s["symbol"] in filled_symbols, second_entries)

    # The state holds one value of ξ, not two, and the snapshot of the day's start stays -
    state = rp_box.load_state(dir)
    @test length(state["ξ_history"]) == 1
    start = rp_box.load_day_start(dir)
    @test start.date == rp_days[1] && isempty(start.state)
    @test nrow(rp_box.read_log(joinpath(dir, "books.csv"))) == 2

    # A state file of an earlier release, without the snapshot, still loads -
    rp_box.save_state(dir, state)
    @test !haskey(TOML.parsefile(joinpath(dir, "state.toml")), "day_start")
    @test !occursin("day_start", read(joinpath(dir, "state.toml"), String))
    @test isnothing(rp_box.load_day_start(dir).date) && rp_box.load_state(dir) == state

    # The next trading day runs as before: one more value of ξ, the oracle of the saved state, and a new snapshot -
    rp_place_ticket!(joinpath(dir, "ticket-$(rp_days[1])-2.toml"))
    rp_mock["day"] = 2
    state_before = rp_box.load_state(dir)
    third = rp_run(rp_fund_a, dir)
    @test third.error === nothing
    third_entries = TOML.parsefile(joinpath(dir, "ticket-$(rp_days[2]).toml"))["orders"]
    expected = rp_expected(rp_fund_a, dir, deepcopy(state_before), rp_days[1])
    @test [rp_entry_text(e) for e ∈ third_entries] == [rp_order_text(o) for o ∈ expected.whole]
    @test length(rp_box.load_state(dir)["ξ_history"]) == 2
    start = rp_box.load_day_start(dir)
    @test start.date == rp_days[2] && start.state == state_before

    # Item 9: a held stock or option outside the universe stops the run with a message that names it -
    rp_mock["positions"]["ZZZZ"] = 3.0
    held = rp_run(rp_fund_a, dir)
    @test held.error isa ArgumentError
    @test sprint(showerror, held.error) == "ArgumentError: The paper account holds ZZZZ, which is not in the practicum " *
        "universe, data/universe.csv, so the paper run cannot value it. Close the ZZZZ position in the Alpaca paper " *
        "dashboard, then run julia --project=. --startup-file=no run.jl paper again."
    delete!(rp_mock["positions"], "ZZZZ")
    rp_mock["positions"]["ZZZZ261218C00010000"] = -1.0
    held = rp_run(rp_fund_a, dir)
    @test occursin("The paper account holds the option contract ZZZZ261218C00010000, whose underlying ZZZZ is not in " *
        "the practicum universe, data/universe.csv", sprint(showerror, held.error))
    @test occursin("Close the ZZZZ261218C00010000 position in the Alpaca paper dashboard", sprint(showerror, held.error))
end

@testset "a cancel that has not finished stops the paper run" begin
    rp_reset!()
    dir = mktempdir()

    # Day 1. Every order fills except the SGOV order, which fills 5 shares and still works -
    first = rp_run(rp_fund_a, dir)
    @test first.error === nothing
    first_toml = joinpath(dir, "ticket-$(rp_days[1]).toml")
    entries = TOML.parsefile(first_toml)["orders"]
    sgov = [e for e ∈ entries if e["symbol"] == "SGOV"][1]
    rp_place_ticket!(first_toml; skip = [sgov["tag"]])
    rp_add_order!(sgov["tag"], "SGOV", "buy", Float64(sgov["qty"]); status = "partially_filled", filled = 5.0,
        limit_price = sgov["limit_price"])
    rp_mock["positions"]["SGOV"] = 5.0
    rp_mock["cash"] -= 5.0 * sgov["limit_price"]

    # Day 2. Alpaca does not finish the cancel of the SGOV order, so the run stops after fills.csv gets the rows of the
    # other orders, and before it writes a ticket, a row of books.csv, or the state -
    rp_mock["day"] = 2
    rp_mock["cancel_after"] = -1
    state_text = read(joinpath(dir, "state.toml"), String)
    state_before = rp_box.load_state(dir)
    stopped = rp_run(rp_fund_a, dir)
    @test sprint(showerror, stopped.error) == "ArgumentError: Alpaca has not finished canceling the order " *
        "$(sgov["tag"]) (status pending_cancel) of an earlier ticket, so the paper command stopped before it wrote a " *
        "new ticket. Run julia --project=. --startup-file=no run.jl paper again in a minute. If the order stays open, " *
        "cancel it with julia --project=. --startup-file=no run.jl orders cancel $(sgov["tag"]), or in the Alpaca " *
        "paper dashboard, and then run julia --project=. --startup-file=no run.jl paper again."
    @test !isfile(joinpath(dir, "ticket-$(rp_days[2]).toml"))
    @test nrow(rp_box.read_log(joinpath(dir, "books.csv"))) == 1
    @test read(joinpath(dir, "state.toml"), String) == state_text
    fills = rp_box.read_log(joinpath(dir, "fills.csv"))
    @test sort(fills.tag) == sort([e["tag"] for e ∈ entries if e["tag"] != sgov["tag"]])

    # The cancel finishes with the 5 shares. The next run records the SGOV order once, and its ticket is the oracle's,
    # from the positions that hold the 5 shares -
    rp_mock["cancel_after"] = 0
    done = rp_run(rp_fund_a, dir)
    @test done.error === nothing
    fills = rp_box.read_log(joinpath(dir, "fills.csv"))
    @test sort(fills.tag) == sort([e["tag"] for e ∈ entries])
    row = fills[findfirst(==(sgov["tag"]), fills.tag), :]
    @test row.status == "partially_filled" && row.filled == 5.0 && row.matched
    second_entries = TOML.parsefile(joinpath(dir, "ticket-$(rp_days[2]).toml"))["orders"]
    expected = rp_expected(rp_fund_a, dir, deepcopy(state_before), rp_days[1])
    @test [rp_entry_text(e) for e ∈ second_entries] == [rp_order_text(o) for o ∈ expected.whole]
    @test nrow(rp_box.read_log(joinpath(dir, "books.csv"))) == 2

    # Two open practicum orders are both named. A dashboard order, and an order that filled, do not stop the run -
    rp_reset!()
    rp_add_order!("prac-20261125-01", "SPY", "buy", 1.0; status = "pending_cancel")
    rp_add_order!("prac-20261125-02-1", "AAPL", "buy", 1.0; status = "new")
    rp_add_order!("dashboard-order", "KO", "buy", 1.0; status = "new")
    rp_add_order!("prac-20261125-03", "SGOV", "buy", 1.0; status = "filled", filled = 1.0)
    message = try
        rp_box.unfinished_cancels_check(rp_client)
        ""
    catch e
        sprint(showerror, e)
    end
    @test message == "ArgumentError: Alpaca has not finished canceling the orders prac-20261125-01 (status " *
        "pending_cancel) and prac-20261125-02-1 (status new) of earlier tickets, so the paper command stopped before it " *
        "wrote a new ticket. Run julia --project=. --startup-file=no run.jl paper again in a minute. If the orders stay " *
        "open, cancel them with julia --project=. --startup-file=no run.jl orders cancel all, or in the Alpaca paper " *
        "dashboard, and then run julia --project=. --startup-file=no run.jl paper again."
    rp_reset!()
    rp_add_order!("dashboard-order", "KO", "buy", 1.0; status = "new")
    rp_add_order!("prac-20261125-03", "SGOV", "buy", 1.0; status = "filled", filled = 1.0)
    @test rp_box.unfinished_cancels_check(rp_client) === nothing
end

@testset "a same-day run after the earlier release records the finished fills and stops" begin
    rp_reset!()
    dir = mktempdir()

    # A first run with no state.toml and no ticket does not stop -
    first = rp_run(rp_fund_a, dir)
    @test first.error === nothing
    first_toml = joinpath(dir, "ticket-$(rp_days[1]).toml")
    entries = TOML.parsefile(first_toml)["orders"]
    stock_entries = [e for e ∈ entries if e["asset"] == "stock"]
    @test length(stock_entries) >= 2

    # The earlier release wrote today's ticket, a row of books.csv, and a state.toml without the state of the day's
    # start. The first stock order of the ticket filled, and the second is still open -
    rp_box.save_state(dir, rp_box.load_state(dir))
    @test isnothing(rp_box.load_day_start(dir).date)
    filled_tag = stock_entries[1]["tag"]
    open_tag = stock_entries[2]["tag"]
    rp_place_ticket!(first_toml; skip = [e["tag"] for e ∈ entries if e["tag"] != filled_tag])
    open_order = rp_add_order!(open_tag, stock_entries[2]["symbol"], stock_entries[2]["side"],
        Float64(stock_entries[2]["qty"]); limit_price = stock_entries[2]["limit_price"])
    files_before = Dict(name => read(joinpath(dir, name), String) for name ∈ readdir(dir) if name != "fills.csv")
    requests_before = length(rp_mock["targets"])

    # The run records the filled order, leaves the open order working, and stops before the ledger, the books, the
    # state, and a ticket -
    message = "ArgumentError: The paper command of the earlier release already wrote the ticket " *
        "logs/paper/ticket-$(rp_days[1]).toml today, and its state.toml does not record the fund's state before that " *
        "ticket. The paper command recorded the fills of the orders that have finished and left the open orders " *
        "working. On the next trading day, run julia --project=. --startup-file=no run.jl paper again. To record more " *
        "fills today, run the same command later today. To send today's ticket, run julia --project=. " *
        "--startup-file=no run.jl paper --send logs/paper/ticket-$(rp_days[1]).toml."
    stopped = rp_run(rp_fund_a, dir)
    @test sprint(showerror, stopped.error) == message
    fills = rp_box.read_log(joinpath(dir, "fills.csv"))
    @test fills.tag == [filled_tag] && fills.status == ["filled"] && all(fills.matched)
    @test open_order["status"] == "new"
    @test Dict(name => read(joinpath(dir, name), String) for name ∈ readdir(dir) if name != "fills.csv") == files_before
    new_requests = rp_mock["targets"][(requests_before + 1):end]
    @test !any(startswith.(new_requests, "DELETE")) && !any(startswith.(new_requests, "POST"))
    @test !any(startswith.(new_requests, "GET /v2/account")) && !any(startswith.(new_requests, "GET /v2/positions"))

    # A second run on the same day stops the same way and writes no row twice -
    again = rp_run(rp_fund_a, dir)
    @test sprint(showerror, again.error) == message
    @test rp_box.read_log(joinpath(dir, "fills.csv")).tag == [filled_tag]
    @test open_order["status"] == "new"

    # The next trading day runs as usual: it cancels the open order and records it once, and marks the orders that
    # Alpaca never received as not placed -
    rp_mock["day"] = 2
    second = rp_run(rp_fund_a, dir)
    @test second.error === nothing
    @test open_order["status"] == "canceled"
    fills = rp_box.read_log(joinpath(dir, "fills.csv"))
    @test sort(fills.tag) == sort([e["tag"] for e ∈ entries]) && allunique(fills.tag)
    @test fills.status[findfirst(==(open_tag), fills.tag)] == "canceled"
    @test all(fills.status[k] == "not placed" for k ∈ 1:nrow(fills) if !(fills.tag[k] in [filled_tag, open_tag]))
    @test isfile(joinpath(dir, "ticket-$(rp_days[2]).toml"))
    @test rp_box.load_day_start(dir).date == rp_days[2]
    @test nrow(rp_box.read_log(joinpath(dir, "books.csv"))) == 2
end

@testset "a first run stopped while it wrote the ticket is not taken for the earlier release" begin
    rp_reset!()
    dir = mktempdir()

    # The Markdown file of the ticket cannot be moved into place, because a folder that cannot be removed holds its
    # name. The first run stops after the TOML file of the ticket, before the state and the row of books.csv, and it
    # removes the temporary file of the Markdown file -
    md_path = joinpath(dir, "ticket-$(rp_days[1]).md")
    locked = joinpath(md_path, "locked")
    mkpath(locked)
    write(joinpath(locked, "keep"), "")
    chmod(locked, 0o555)
    failed = rp_run(rp_fund_a, dir)
    chmod(locked, 0o755)
    @test failed.error !== nothing
    @test isfile(joinpath(dir, "ticket-$(rp_days[1]).toml")) && isdir(md_path)
    @test !isfile(joinpath(dir, "state.toml")) && !isfile(joinpath(dir, "books.csv"))
    @test !any(startswith.(readdir(dir), "."))

    # Once the Markdown file can be written, the next run on the same day runs as a first run, and it leaves no
    # temporary file -
    rm(md_path; recursive = true)
    rerun = rp_run(rp_fund_a, dir)
    @test rerun.error === nothing
    @test nrow(rp_box.read_log(joinpath(dir, "books.csv"))) == 1
    @test rp_box.load_day_start(dir).date == rp_days[1]
    @test !any(startswith.(readdir(dir), "."))

    # A completed run of this release is not taken for the earlier release either: its state.toml records the day's
    # start, so a second run on the same day writes a second ticket -
    again = rp_run(rp_fund_a, dir)
    @test again.error === nothing
    @test nrow(rp_box.read_log(joinpath(dir, "books.csv"))) == 2
end

@testset "a first run offers its ticket only after the state and the row of books.csv" begin
    rp_reset!()
    dir = mktempdir()

    # A normal run writes its files whole and leaves no temporary file -
    first = rp_run(rp_fund_a, dir)
    @test first.error === nothing
    @test !any(startswith.(readdir(dir), "."))
    @test findfirst("Wrote the ticket", first.printed)[1] < findfirst("To place the orders", first.printed)[1]

    # The row of books.csv cannot be written, so the run stops after the ticket and the state, and it prints no line
    # that places the ticket -
    rp_reset!()
    dir = mktempdir()
    mkdir(joinpath(dir, "books.csv"))
    printed_path = tempname()
    caught = open(printed_path, "w") do output
        redirect_stdout(output) do
            try
                rp_box.paper_run(rp_fund_a, rp_settings; send = false, client = rp_client, dir = dir,
                    today = rp_days[1], cancel_wait = 2.0)
                nothing
            catch e
                e
            end
        end
    end
    printed = read(printed_path, String)
    @test caught !== nothing
    @test occursin("Wrote the ticket", printed) && !occursin("To place the orders", printed)
    @test isfile(joinpath(dir, "state.toml")) && isfile(joinpath(dir, "ticket-$(rp_days[1]).toml"))
end

@testset "without a trade of SPY, the message gives the command that was run" begin
    rp_reset!()
    dir = mktempdir()
    first = rp_run(rp_fund_a, dir)
    @test first.error === nothing
    md_path = joinpath(dir, "ticket-$(rp_days[1]).md")
    rp_mock["no_spy_trade"] = true

    # The send of a saved ticket names that send again, with the path as given -
    message = try
        send_saved_ticket(md_path; client = rp_client, dir = dir)
        ""
    catch e
        sprint(showerror, e)
    end
    @test message == "ArgumentError: Alpaca returned no latest trade of SPY, so the paper command cannot date the " *
        "ticket. Run julia --project=. --startup-file=no run.jl paper --send $(md_path) again during market hours, " *
        "after 10:00 AM ET."
    @test isempty(rp_mock["bodies"])

    # A paper run, and the check of a run of the earlier release, name the paper command -
    paper_message = "ArgumentError: Alpaca returned no latest trade of SPY, so the paper command cannot date the " *
        "ticket. Run julia --project=. --startup-file=no run.jl paper again during market hours, after 10:00 AM ET."
    rp_mock["day"] = 2
    @test sprint(showerror, rp_run(rp_fund_a, dir).error) == paper_message
    rp_mock["day"] = 1
    rp_box.save_state(dir, rp_box.load_state(dir))
    guard_message = try
        rp_box.earlier_release_ticket(rp_client, dir)
        ""
    catch e
        sprint(showerror, e)
    end
    @test guard_message == paper_message
end

@testset "a paper run writes market orders" begin
    rp_reset!()
    dir = mktempdir()
    run = rp_run(rp_fund_b, dir; order_type = "market")
    @test run.error === nothing
    entries = TOML.parsefile(joinpath(dir, "ticket-$(rp_days[1]).toml"))["orders"]
    @test !isempty(entries) && all(e -> e["type"] == "market" && !haskey(e, "limit_price"), entries)
    @test occursin("Every order of this ticket is a market order", read(joinpath(dir, "ticket-$(rp_days[1]).md"), String))

    # The next run matches the market orders, and the report shows their limit as market -
    rp_place_ticket!(joinpath(dir, "ticket-$(rp_days[1]).toml"))
    rp_mock["day"] = 2
    @test rp_run(rp_fund_b, dir; order_type = "market").error === nothing
    fills = rp_box.read_log(joinpath(dir, "fills.csv"))
    @test nrow(fills) == length(entries) && all(fills.matched)
    html = paper_html((deploy = "fund_b", paper = read_paper_log(dir)))
    @test count(">market<", html) == length(entries)
end

# ---------------------------------------------------------------------------------------------------------
# Item 14: the report's notes and its maintenance rule.
# ---------------------------------------------------------------------------------------------------------

@testset "report notes and the USDG maintenance rule" begin
    # Two errors and two dropped orders come first and are never cut. The other notes stop after 8, with a count -
    notes = String[]
    for k ∈ 1:10
        push!(notes, "2026-01-0$(k % 9 + 1): order cut to the cash $(k)")
    end
    insert!(notes, 3, "error: 2026-02-03: the orders stopped")
    insert!(notes, 7, "2026-03-04: dropped the order to buy 3 AAPL (equity sleeve)")
    push!(notes, "path 4: 2026-05-06: dropped the order to sell 1 KO call (covered call)")
    push!(notes, "error: path 2: 2026-06-07: the orders stopped")
    html = run_notes_html("The backtest of fund_a", notes)
    @test occursin("The backtest of fund_a recorded 14 notes. The list shows every error and every dropped order " *
        "first, then the first 8 other notes:", html)
    items = [m.captures[1] for m ∈ eachmatch(r"<li>(.*?)</li>", html)]
    @test length(items) == 12
    @test items[1:4] == ["error: 2026-02-03: the orders stopped", "2026-03-04: dropped the order to buy 3 AAPL (equity sleeve)",
        "path 4: 2026-05-06: dropped the order to sell 1 KO call (covered call)", "error: path 2: 2026-06-07: the orders stopped"]
    @test items[5] == notes[1] && items[12] == notes[10]
    @test occursin("The list leaves out 2 other notes.", html)

    # A short list keeps the old lead and has no count line -
    short = run_notes_html("The stress test", notes[1:3])
    @test occursin("The stress test recorded 3 notes:", short) && !occursin("leaves out", short)

    # The backtest section uses the same list, and both maintenance texts add the full value of USDG -
    results = report_results(joinpath(mktempdir(), "paper"))
    entry_a = merge(results.funds[1], (backtest = merge(results.funds[1].backtest, (notes = notes,)),))
    @test occursin("The list leaves out 2 other notes.", backtest_html(entry_a, results.settings))
    @test occursin("of the value of its short stock, plus the full value of any USDG.", margin_html(results))
    @test occursin("of the short stock value, plus the full value of any USDG", settings_html(results))
end

finally
    with_logger(NullLogger()) do
        close(rp_server)
    end
end
