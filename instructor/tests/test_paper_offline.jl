# Offline tests of the paper mode, part 1 (src/Paper.jl and market_signals in src/Estimates.jl): OCC symbols, snapping
# a leg to the listed chain, the paper market view, the book read from Alpaca, the ticket, and the REST sender.
#
# The tests need no network and no credentials. The market-data fixtures in fixtures/ are Alpaca's response bodies,
# recorded with fixtures/record_market_data.jl on 2026-11-25 at 19:25 UTC. The account, position, and order fixtures
# are hand-written in Alpaca's format. Every identifier in a fixture is zeros. Each fixture becomes the same DataFrame
# that api returns, through Alpaca.jl's own response handler. The sender posts to a local mock server, so the tests
# check the exact request bodies that Alpaca would receive.
import Alpaca, VLQuantitativeFinancePackage, Sockets
using DataFrames, TOML, Logging

# Read a fixture into the DataFrame that api returns for the model type -
paper_fixtures = joinpath(@__DIR__, "fixtures");
function paper_fixture(model::Type, name::String)::DataFrame
    return Alpaca._default_handler(model, read(joinpath(paper_fixtures, name), String));
end

# The stored data, and the recorded market data -
paper_prices = load_prices(joinpath(_ROOT, "data", "prices.jld2"));
paper_universe = load_universe(joinpath(_ROOT, "data", "universe.csv"));
paper_estimates = load_estimates(joinpath(_ROOT, "data", "estimates.csv"));
paper_tbill = load_tbill(joinpath(_ROOT, "data", "tbill.csv"));
paper_trades = paper_fixture(Alpaca.MyStockLatestTradesEndpointModel, "latest_trades.json");
paper_quotes = paper_fixture(Alpaca.MyStockLatestQuotesEndpointModel, "latest_quotes.json");
paper_bars = paper_fixture(Alpaca.MyStockBarsEndpointModel, "bars.json");
paper_spy_chain = paper_fixture(Alpaca.MyOptionContractsEndpointModel, "spy_contracts.json");
paper_aapl_chain = paper_fixture(Alpaca.MyOptionContractsEndpointModel, "aapl_contracts.json");
paper_snapshots = paper_fixture(Alpaca.MyOptionSnapshotsEndpointModel, "option_snapshots.json");
paper_account = paper_fixture(Alpaca.MyAccountEndpointModel, "account.json");
paper_positions = paper_fixture(Alpaca.MyPositionsEndpointModel, "positions.json");

# ---------------------------------------------------------------------------------------------------------
# The main paper tests.
# ---------------------------------------------------------------------------------------------------------

@testset "occ symbol" begin
    @test occ_symbol(Leg("AAPL", :call, 250.0, Date(2026, 12, 18), :sell, 1)) == "AAPL261218C00250000"
    @test occ_symbol(Leg("SPY", :put, 575.0, Date(2026, 12, 18), :sell, 1)) == "SPY261218P00575000"
    @test occ_symbol(Leg("AAPL", :put, 352.5, Date(2026, 12, 24), :buy, 1)) == "AAPL261224P00352500"
    @test occ_symbol(Leg("BRK.B", :put, 550.0, Date(2026, 12, 18), :buy, 1)) == "BRKB261218P00550000"
    o = parse_occ("SPY261218P00575000")
    @test o.root == "SPY" && o.kind == :put && o.strike == 575.0 && o.expiration == Date(2026, 12, 18)
    o = parse_occ("AAPL261224C00352500")
    @test o.root == "AAPL" && o.kind == :call && o.strike == 352.5 && o.expiration == Date(2026, 12, 24)
    @test_throws ArgumentError parse_occ("AAPL")
end

@testset "snap leg" begin
    # The leg asks for 252.5, and the chain lists 250 and 255 (a hand-written chain) -
    body = """{"option_contracts":[""" * join(["""{"id":"00000000-0000-0000-0000-000000000000","symbol":"AAPL261218C00$(k)000","status":"active","tradable":true,"expiration_date":"2026-12-18","underlying_symbol":"AAPL","type":"call","strike_price":"$(k)"}""" for k ∈ (245, 250, 255, 260)], ",") * "]}"
    chain = Alpaca._default_handler(Alpaca.MyOptionContractsEndpointModel, body)
    leg = Leg("AAPL", :call, 252.5, Date(2026, 12, 18), :sell, 1)
    (snapped, note) = snap_leg(leg, chain)
    @test snapped.strike == 250.0 && snapped.expiration == Date(2026, 12, 18)        # a tie goes to the lower strike
    @test snapped.side == :sell && snapped.ratio == 1 && snapped.kind == :call
    @test occursin("252.5", note) && occursin("250.0", note)
    (snapped, note) = snap_leg(Leg("AAPL", :call, 253.0, Date(2026, 12, 18), :sell, 1), chain)
    @test snapped.strike == 255.0 && note != ""
    (snapped, note) = snap_leg(Leg("AAPL", :call, 250.0, Date(2026, 12, 18), :sell, 1), chain)
    @test snapped.strike == 250.0 && note == ""                                       # a listed contract is not moved

    # The recorded AAPL chain: December 25, 2026, is a holiday, so the week's options expire on Thursday, December 24,
    # and that expiration lists strikes 5 apart -
    (snapped, note) = snap_leg(Leg("AAPL", :put, 352.5, Date(2026, 12, 25), :buy, 2), paper_aapl_chain)
    @test snapped.expiration == Date(2026, 12, 24) && snapped.strike == 350.0 && snapped.kind == :put
    @test snapped.side == :buy && snapped.ratio == 2
    @test occursin("2026-12-25", note) && occursin("2026-12-24", note)
    (snapped, note) = snap_leg(Leg("AAPL", :call, 352.5, Date(2026, 12, 18), :sell, 1), paper_aapl_chain)
    @test snapped.strike == 352.5 && note == ""                                       # December 18 lists 352.5
    @test_throws ArgumentError snap_leg(Leg("SPY", :put, 575.0, Date(2026, 12, 18), :sell, 1), paper_aapl_chain)
end

@testset "write ticket" begin
    dir = mktempdir()
    book = new_book(100_000.0); book.shares["AAPL"] = 100.0
    quotes = quote_table(paper_quotes, paper_trades, paper_snapshots)
    orders = [Order(:stock, "SPY", :buy, 12.7, Leg[], "", "equity sleeve"),
        Order(:stock, "AAPL", :sell, 100.0, Leg[], "", "equity sleeve"),
        Order(:stock, "TLT", :buy, 0.4, Leg[], "", "fixed income sleeve"),
        Order(:option, "SPY", :sell, 1.0, [Leg("SPY", :put, 575.0, Date(2026, 12, 18), :sell, 1)], "", "cash-secured put"),
        Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :call, 355.0, Date(2026, 12, 18), :sell, 1),
            Leg("AAPL", :call, 360.0, Date(2026, 12, 18), :buy, 1)], "", "bear call spread"),
        Order(:crypto, "USDG/USD", :buy, 10.0, Leg[], "", "fixed income sleeve")]
    (toml_path, md_path) = write_ticket(orders, Date(2026, 11, 25), dir, book, quotes;
        written = DateTime(2026, 11, 25, 10, 42, 13, 500))
    @test basename(toml_path) == "ticket-2026-11-25.toml" && basename(md_path) == "ticket-2026-11-25.md"
    @test isfile(toml_path) && isfile(md_path)
    ticket = TOML.parsefile(toml_path)

    # The ticket records the New York time it was written, to the second, in both files -
    @test ticket["written"] == "2026-11-25 10:42:13"
    @test startswith(read(md_path, String), "# Ticket of 2026-11-25 10:42:13 ET\n")
    entries = ticket["orders"]
    tags = [entry["tag"] for entry ∈ entries]
    @test length(entries) == 5                                                        # the TLT order rounds to 0 shares
    @test allunique(tags) && tags == ["prac-20261125-0$(k)" for k ∈ 1:5]
    md = read(md_path, String)
    for tag ∈ tags
        @test occursin("\"client_order_id\": \"$(tag)\"", md)
    end
end

@testset "paper client" begin
    saved = get(ENV, "ALPACA_CREDENTIALS", nothing)
    try
        # A credentials path inside the practicum folder is refused before the file is read -
        ENV["ALPACA_CREDENTIALS"] = joinpath(_ROOT, "conf", "apidata.toml")
        @test_throws ArgumentError paper_client()
        message = try paper_client(); "" catch e; e.msg end
        @test occursin("inside the practicum folder", message) && occursin("ALPACA_CREDENTIALS", message)

        # A variable that is set but empty reads the default file in the home folder, as the MCP server does. A home
        # folder without the file gives the message of a missing file at that path, and no file is read -
        saved_home = ENV["HOME"]
        home = mktempdir()
        try
            ENV["HOME"] = home
            ENV["ALPACA_CREDENTIALS"] = ""
            message = try paper_client(); "" catch e; e.msg end
            @test occursin("There is no credentials file at $(joinpath(home, ".alpaca", "apidata.toml")).", message)
        finally
            ENV["HOME"] = saved_home
        end

        # A missing file, and a file with the live endpoint, are refused with a message that says how to fix it -
        dir = mktempdir()
        ENV["ALPACA_CREDENTIALS"] = joinpath(dir, "missing.toml")
        @test_throws ArgumentError paper_client()
        path = joinpath(dir, "apidata.toml")
        write(path, "[Credentials]\nendpoint = \"https://api.alpaca.markets/v2\"\nkey = \"TEST_KEY_ID\"\nsecret = \"TEST_SECRET\"\n")
        ENV["ALPACA_CREDENTIALS"] = path
        message = try paper_client(); "" catch e; e.msg end
        @test occursin("https://paper-api.alpaca.markets/v2", message)

        # A paper file outside the folder gives a client of the paper endpoint (a trailing slash is allowed) -
        write(path, "[Credentials]\nendpoint = \"https://paper-api.alpaca.markets/v2/\"\nkey = \"TEST_KEY_ID\"\nsecret = \"TEST_SECRET\"\n")
        client = paper_client()
        @test client.trading_url == "https://paper-api.alpaca.markets/v2"
    finally
        if saved === nothing
            delete!(ENV, "ALPACA_CREDENTIALS")
        else
            ENV["ALPACA_CREDENTIALS"] = saved
        end
    end
end

# ---------------------------------------------------------------------------------------------------------
# A second ticket on the same date continues the day's tags.
# ---------------------------------------------------------------------------------------------------------

@testset "ticket numbering" begin
    dir = mktempdir()
    book = new_book(100_000.0)
    quotes = quote_table(paper_quotes, paper_trades, paper_snapshots)
    usdg = [Order(:crypto, "USDG/USD", :buy, 10.0, Leg[], "", "fixed income sleeve"),
        Order(:crypto, "USDG/USD", :buy, 5.0, Leg[], "", "fixed income sleeve")]
    (first_toml, first_md) = write_ticket(usdg, Date(2026, 11, 25), dir, book, quotes)
    (second_toml, second_md) = write_ticket(usdg[1:1], Date(2026, 11, 25), dir, book, quotes)
    (third_toml, third_md) = write_ticket(usdg, Date(2026, 11, 25), dir, book, quotes)
    (other_toml, other_md) = write_ticket(usdg[1:1], Date(2026, 11, 27), dir, book, quotes)
    @test basename(second_toml) == "ticket-2026-11-25-2.toml" && basename(second_md) == "ticket-2026-11-25-2.md"
    @test basename(third_toml) == "ticket-2026-11-25-3.toml"
    @test basename(other_toml) == "ticket-2026-11-27.toml"
    tags = String[]
    for path ∈ (first_toml, second_toml, third_toml)
        for entry ∈ TOML.parsefile(path)["orders"]
            push!(tags, entry["tag"])
        end
    end
    @test tags == ["prac-20261125-01", "prac-20261125-02", "prac-20261125-03", "prac-20261125-04", "prac-20261125-05"]
    @test TOML.parsefile(other_toml)["orders"][1]["tag"] == "prac-20261127-01"
    @test TOML.parsefile(second_toml)["number"] == 2
end

# ---------------------------------------------------------------------------------------------------------
# Whole shares. A buy is floored, a sale of the whole position sells all of it, and a 0 is dropped.
# ---------------------------------------------------------------------------------------------------------

@testset "whole shares" begin
    book = new_book(10_000.0); book.shares["BRK.B"] = 3.5; book.shares["AAPL"] = 100.0; book.usdg = 25.75
    orders = [Order(:stock, "BRK.B", :sell, 3.5, Leg[], "", "close"),
        Order(:stock, "BRK.B", :sell, 2.7, Leg[], "", "trim"),
        Order(:stock, "AAPL", :buy, 0.9, Leg[], "", "top up"),
        Order(:stock, "AAPL", :buy, 2.9999999999, Leg[], "", "rounding error"),
        Order(:stock, "AAPL", :sell, 99.99999999, Leg[], "", "close with a rounding error"),
        Order(:crypto, "USDG/USD", :buy, 40.6, Leg[], "", "buy USDG"),
        Order(:crypto, "USDG/USD", :sell, 25.75, Leg[], "", "close USDG")]
    (kept, notes) = whole_share_orders(orders, book)
    @test [o.quantity for o ∈ kept] == [3.5, 2.0, 3.0, 100.0, 40.0, 25.75]
    @test [o.reason for o ∈ kept] == ["close", "trim", "rounding error", "close with a rounding error", "buy USDG", "close USDG"]
    @test length(notes) == 1 && occursin("AAPL", notes[1]) && occursin("0.9", notes[1])

    # The ticket writes each drop into the .md file -
    dir = mktempdir()
    quotes = quote_table(paper_quotes, paper_trades, paper_snapshots)
    (toml_path, md_path) = write_ticket([Order(:stock, "TLT", :buy, 0.4, Leg[], "", "fixed income sleeve"),
        Order(:stock, "SPY", :buy, 1.0, Leg[], "", "equity sleeve")], Date(2026, 11, 25), dir, book, quotes)
    md = read(md_path, String)
    @test occursin("TLT", md) && occursin("0.4", md)
    @test length(TOML.parsefile(toml_path)["orders"]) == 1
end

# ---------------------------------------------------------------------------------------------------------
# Unheld calls. Alpaca accepts the sale of a call only when the account already holds its shares, so a call on shares
# the ticket buys is left out with a note, and every other order passes.
# ---------------------------------------------------------------------------------------------------------

@testset "unheld calls" begin
    d18 = Date(2026, 12, 18)
    sell_call(ticker, strike, contracts) = Order(:option, ticker, :sell, Float64(contracts),
        [Leg(ticker, :call, strike, d18, :sell, 1)], "", "covered call")
    note_start = "Alpaca accepts the sale of a call only when the account already holds its shares"

    # A first ticket buys the shares and sells the call: the call waits for a later run, with one note -
    book = new_book(100_000.0)
    orders = [Order(:stock, "APH", :buy, 100.0, Leg[], "", "covered call shares"), sell_call("APH", 80.0, 1)]
    notes = String[]
    kept = drop_unheld_calls(orders, book; notes = notes)
    @test [o.reason for o ∈ kept] == ["covered call shares"]
    @test length(notes) == 1 && startswith(notes[1], note_start) && occursin("100 APH shares", notes[1])
    @test occursin("run.jl paper again once the APH shares fill", notes[1])

    # Once the account holds the shares, the same call passes, and one lot covers one contract only -
    book.shares["APH"] = 100.0
    notes = String[]
    @test length(drop_unheld_calls([sell_call("APH", 80.0, 1)], book; notes = notes)) == 1 && isempty(notes)
    @test isempty(drop_unheld_calls([sell_call("APH", 80.0, 2)], book))
    @test length(drop_unheld_calls([sell_call("APH", 80.0, 1), sell_call("APH", 85.0, 1)], book)) == 1

    # A call the account holds short uses its lot, and a long call of the ticker frees it again -
    push!(book.options, OptionPosition("APH", :call, 80.0, d18, -1))
    @test isempty(drop_unheld_calls([sell_call("APH", 85.0, 1)], book))
    push!(book.options, OptionPosition("APH", :call, 90.0, d18, 1))
    @test length(drop_unheld_calls([sell_call("APH", 85.0, 1)], book)) == 1

    # A sale of the shares on the same ticket leaves the call uncovered -
    book = new_book(100_000.0); book.shares["APH"] = 100.0
    orders = [Order(:stock, "APH", :sell, 50.0, Leg[], "", "trim"), sell_call("APH", 80.0, 1)]
    @test [o.reason for o ∈ drop_unheld_calls(orders, book)] == ["trim"]

    # A call spread, a put sale, a call purchase, and the sale of a long call all pass without shares -
    book = new_book(100_000.0); push!(book.options, OptionPosition("AAPL", :call, 360.0, d18, 1))
    spread = Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :call, 355.0, d18, :sell, 1),
        Leg("AAPL", :call, 360.0, d18, :buy, 1)], "", "bear call spread")
    put_sale = Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :put, 340.0, d18, :sell, 1)], "", "cash-secured put")
    call_buy = Order(:option, "AAPL", :buy, 1.0, [Leg("AAPL", :call, 370.0, d18, :buy, 1)], "", "long call")
    long_sale = Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :call, 360.0, d18, :sell, 1)], "", "close long call")
    notes = String[]
    @test length(drop_unheld_calls([spread, put_sale, call_buy, long_sale], book; notes = notes)) == 4 && isempty(notes)
end

# ---------------------------------------------------------------------------------------------------------
# Limit prices and time in force.
# ---------------------------------------------------------------------------------------------------------

@testset "limit prices" begin
    quotes = quote_table(paper_quotes, paper_trades, paper_snapshots)
    @test quotes.bid[quotes.symbol .== "SPY"][1] == 716.86 && quotes.ask[quotes.symbol .== "SPY"][1] == 716.92
    @test quotes.ask[quotes.symbol .== "SPY261218P00575000"][1] == 1.14

    # A stock at the mid of its quote, a single leg at its mid, a spread at the net mid, and USDG at 1.0000 -
    @test limit_price(Order(:stock, "SPY", :buy, 1.0, Leg[], "", ""), quotes) == 716.89     # (716.86 + 716.92) / 2
    @test limit_price(Order(:stock, "AAPL", :sell, 1.0, Leg[], "", ""), quotes) == 355.48   # (355.43 + 355.53) / 2
    put = Leg("SPY", :put, 575.0, Date(2026, 12, 18), :sell, 1)
    @test limit_price(Order(:option, "SPY", :sell, 1.0, [put], "", ""), quotes) == 1.11      # (1.08 + 1.14) / 2
    short_call = Leg("AAPL", :call, 355.0, Date(2026, 12, 18), :sell, 1)
    long_call = Leg("AAPL", :call, 360.0, Date(2026, 12, 18), :buy, 1)
    @test limit_price(Order(:option, "AAPL", :sell, 1.0, [short_call, long_call], "", ""), quotes) == -2.84   # a credit
    @test limit_price(Order(:option, "AAPL", :buy, 1.0, [Leg("AAPL", :call, 355.0, Date(2026, 12, 18), :buy, 1),
        Leg("AAPL", :call, 360.0, Date(2026, 12, 18), :sell, 1)], "", ""), quotes) == 2.84                      # a debit
    @test limit_price(Order(:crypto, "USDG/USD", :buy, 10.0, Leg[], "", ""), quotes) == 1.0
    @test isnan(limit_price(Order(:stock, "QQQ", :buy, 1.0, Leg[], "", ""), quotes))                         # no quote

    # A stock without an active bid or ask uses its latest trade -
    no_bid = copy(paper_quotes); no_bid[no_bid.symbol .== "TLT", :bid_price] .= 0.0
    quotes_no_bid = quote_table(no_bid, paper_trades, paper_snapshots)
    @test limit_price(Order(:stock, "TLT", :buy, 1.0, Leg[], "", ""), quotes_no_bid) == 82.57       # round(82.565, digits = 2)
    @test occursin("TLT", quotes_no_bid.note[quotes_no_bid.symbol .== "TLT"][1])

    # The ticket: type limit everywhere, day for stocks and options, gtc for USDG, and the MCP tool of each order -
    dir = mktempdir()
    book = new_book(100_000.0); book.shares["AAPL"] = 100.0
    orders = [Order(:stock, "SPY", :buy, 12.0, Leg[], "", "equity sleeve"),
        Order(:option, "SPY", :sell, 1.0, [put], "", "cash-secured put"),
        Order(:option, "AAPL", :sell, 1.0, [short_call, long_call], "", "bear call spread"),
        Order(:crypto, "USDG/USD", :buy, 10.0, Leg[], "", "fixed income sleeve")]
    (toml_path, md_path) = write_ticket(orders, Date(2026, 11, 25), dir, book, quotes)
    entries = TOML.parsefile(toml_path)["orders"]
    @test [e["type"] for e ∈ entries] == ["limit", "limit", "limit", "limit"]
    @test [e["time_in_force"] for e ∈ entries] == ["day", "day", "day", "gtc"]
    @test [e["limit_price"] for e ∈ entries] == [716.89, 1.11, -2.84, 1.0]
    @test [e["tool"] for e ∈ entries] == ["submit_order", "submit_option_order", "submit_option_order", "submit_crypto_order"]
    @test entries[1]["qty"] == 12 && entries[1]["symbol"] == "SPY" && entries[1]["side"] == "buy"
    @test entries[2]["legs"][1]["symbol"] == "SPY261218P00575000" && entries[2]["legs"][1]["side"] == "sell"
    @test entries[2]["intent"] == "open" && entries[2]["qty"] == 1
    @test [leg["symbol"] for leg ∈ entries[3]["legs"]] == ["AAPL261218C00355000", "AAPL261218C00360000"]
    @test entries[4]["symbol"] == "USDG/USD" && entries[4]["qty"] == 10
    md = read(md_path, String)
    @test occursin("`submit_order`", md) && occursin("`submit_option_order`", md) && occursin("`submit_crypto_order`", md)
    @test occursin("\"limit_price\": 716.89", md) && occursin("\"limit_price\": 1.11", md)
    @test occursin("\"limit_price\": -2.84", md) && occursin("\"limit_price\": 1.0000", md)
    @test occursin("\"time_in_force\": \"gtc\"", md) && occursin("\"type\": \"limit\"", md)
    @test occursin("positive", md) && occursin("debit", md) && occursin("negative", md) && occursin("credit", md)

    # The books are short the AAPL 360 call, so a spread that buys it closes one leg and opens the other.
    # The ticket splits the spread into a closing order and an opening order, each with its own tag, and notes the split -
    short_book = alpaca_book(paper_account, paper_positions, DataFrame(), paper_universe.ticker)
    @test leg_intent(long_call, short_book) == "close" && leg_intent(short_call, short_book) == "open"
    @test leg_intent(Leg("SPY", :put, 575.0, Date(2026, 12, 18), :sell, 1), short_book) == "open"   # adds to the short
    (split, split_notes) = split_mixed_orders(orders[3:3], short_book)
    @test length(split) == 2 && length(split_notes) == 1 && occursin("bear call spread", split_notes[1])
    @test [length(o.legs) for o ∈ split] == [1, 1] && split[1].legs[1] == long_call && split[2].legs[1] == short_call
    @test split_mixed_orders(orders, book)[1] == orders                                       # nothing to split
    (toml_path, md_path) = write_ticket(orders[3:3], Date(2026, 11, 25), mktempdir(), short_book, quotes)
    split_entries = TOML.parsefile(toml_path)["orders"]
    @test [e["tag"] for e ∈ split_entries] == ["prac-20261125-01", "prac-20261125-02"]
    @test [e["intent"] for e ∈ split_entries] == ["close", "open"]
    @test [e["tool"] for e ∈ split_entries] == ["submit_option_order", "submit_option_order"]   # the leg intents
    @test [e["legs"][1]["symbol"] for e ∈ split_entries] == ["AAPL261218C00360000", "AAPL261218C00355000"]
    @test [e["legs"][1]["side"] for e ∈ split_entries] == ["buy", "sell"]
    @test [e["limit_price"] for e ∈ split_entries] == [7.0, 9.8]       # one AAPL leg at or above 3.00: steps of 0.10
    split_md = read(md_path, String)
    @test occursin("splits", split_md) && occursin("bear call spread", split_md)
    @test !occursin("opens all of its legs or closes all of them", split_md)

    # One option leg rounds to 0.05 below 3.00 and to 0.10 at or above 3.00. SPY, QQQ, and IWM round to
    # 0.01, and a net limit of two to four legs rounds to 0.01 -
    ticks = DataFrame(symbol = ["AAPL261218C00400000", "AAPL261218C00401000", "AAPL261218C00402000",
            "AAPL261218C00403000", "AAPL261218C00404000", "AAPL261218C00405000", "AAPL261218C00406000",
            "QQQ261218P00500000", "IWM261218P00200000", "SPY261218P00500000"],
        bid = [1.15, 1.17, 1.17, 2.98, 3.03, 3.04, 0.00, 1.15, 4.32, 4.32],
        ask = [1.17, 1.19, 1.18, 3.00, 3.05, 3.06, 0.02, 1.17, 4.34, 4.34], note = fill("", 10))
    one_leg(underlying, kind, strike) = Order(:option, underlying, :sell, 1.0,
        [Leg(underlying, kind, strike, Date(2026, 12, 18), :sell, 1)], "", "")
    @test limit_price(one_leg("AAPL", :call, 400.0), ticks) == 1.15     # mid 1.16
    @test limit_price(one_leg("AAPL", :call, 401.0), ticks) == 1.2      # mid 1.18
    @test limit_price(one_leg("AAPL", :call, 402.0), ticks) == 1.2      # mid 1.175, half a step rounds up
    @test limit_price(one_leg("AAPL", :call, 403.0), ticks) == 3.0      # mid 2.99, below 3.00: steps of 0.05
    @test limit_price(one_leg("AAPL", :call, 404.0), ticks) == 3.0      # mid 3.04, at or above 3.00: steps of 0.10
    @test limit_price(one_leg("AAPL", :call, 405.0), ticks) == 3.1      # mid 3.05, half a step rounds up
    @test limit_price(one_leg("AAPL", :call, 406.0), ticks) == 0.05     # mid 0.01: at least one step
    @test limit_price(one_leg("QQQ", :put, 500.0), ticks) == 1.16       # QQQ: steps of 0.01
    @test limit_price(one_leg("IWM", :put, 200.0), ticks) == 4.33       # IWM: steps of 0.01
    @test limit_price(one_leg("SPY", :put, 500.0), ticks) == 4.33       # SPY: steps of 0.01
    @test limit_price(Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :call, 400.0, Date(2026, 12, 18), :sell, 1),
        Leg("AAPL", :call, 401.0, Date(2026, 12, 18), :buy, 1)], "", ""), ticks) == 0.02   # net 1.18 - 1.16 = 0.02
    @test occursin("0.05", md) && occursin("0.10", md) && occursin("3.00", md)

    # An option without a quote cannot be priced, so the ticket leaves it out, with a note -
    unlisted = Order(:option, "SPY", :sell, 1.0, [Leg("SPY", :put, 570.0, Date(2026, 12, 18), :sell, 1)], "", "cash-secured put")
    (toml_path, md_path) = write_ticket([unlisted], Date(2026, 11, 25), mktempdir(), book, quotes)
    @test isempty(get(TOML.parsefile(toml_path), "orders", []))
    @test occursin("SPY261218P00570000", read(md_path, String))
end

# ---------------------------------------------------------------------------------------------------------
# The market signals, the paper view, and the book.
# ---------------------------------------------------------------------------------------------------------

@testset "market signals" begin
    MPC = VLQuantitativeFinancePackage.MPCPortfolio
    spy = paper_prices.close[:, findfirst(==("SPY"), paper_prices.tickers)]
    G = paper_estimates.σ_ε[paper_estimates.ticker .== "_market"][1]
    signals = market_signals(spy, G)
    @test signals.g̃_M ≈ MPC.gtilde_series(spy)[end] rtol = 1e-12
    @test signals.ξ ≈ MPC.xi_series(spy; G = G)[end] rtol = 1e-12
    @test_throws ArgumentError market_signals([100.0], G)
end

@testset "paper view" begin
    @test view_tickers(["AAPL"]) == ["AAPL", "SPY", "TLT", "SGOV", "USDG"]
    @test view_tickers(["SGOV", "AAPL", "SPY", "AAPL"]) == ["SGOV", "AAPL", "SPY", "TLT", "USDG"]

    # Stored prices that end on 2026-11-17, with the SPY series 1% low (as if a new distribution had changed the
    # adjustment), so that the view must rescale SPY and append five fetched days -
    cut = findlast(<=(Date(2026, 11, 17)), paper_prices.dates)
    stored = (dates = paper_prices.dates[1:cut], tickers = paper_prices.tickers, close = paper_prices.close[1:cut, :])
    k_spy = findfirst(==("SPY"), stored.tickers)
    stored.close[:, k_spy] .= 0.99 .* stored.close[:, k_spy]
    tickers = view_tickers(["AAPL"])
    v = splice_view(stored, paper_universe, paper_estimates, paper_tbill, tickers, paper_trades, paper_bars, paper_spy_chain)
    @test v.date == Date(2026, 11, 25)
    @test v.tickers == tickers
    @test size(v.history) == (cut + 6, 5) && v.history isa SubArray
    @test v.close == [355.47, 716.92, 82.565, 100.68, 1.0]                             # today's latest trades
    @test v.close == v.history[end, :]
    @test all(v.history[:, 5] .== 1.0)                                                 # USDG
    fetched(symbol, day) = paper_bars.close[(paper_bars.symbol .== symbol) .& (Date.(paper_bars.timestamp) .== day)][1]
    row(day) = findfirst(==(day), stored.dates)
    @test v.history[row(Date(2026, 10, 1)), 2] ≈ fetched("SPY", Date(2026, 10, 1)) rtol = 1e-4   # rescaled
    @test v.history[row(Date(2026, 10, 1)), 1] ≈ fetched("AAPL", Date(2026, 10, 1)) rtol = 1e-4
    @test v.history[cut + 3, 1] == fetched("AAPL", Date(2026, 11, 20))                 # 11-18, 11-19, then 11-20
    @test v.history[cut + 5, 2] == fetched("SPY", Date(2026, 11, 24))
    # The last listed SPY expiration of each week, as in listed_expirations. A holiday week keeps its
    # Thursday (2026-12-24, 2026-12-31, and 2027-06-17) -
    @test v.expirations == Date.(["2026-11-27", "2026-12-04", "2026-12-11", "2026-12-18", "2026-12-24", "2026-12-31",
        "2027-01-08", "2027-01-15", "2027-01-29", "2027-02-19", "2027-02-26", "2027-03-19", "2027-03-31", "2027-04-16",
        "2027-04-30", "2027-06-17", "2027-06-30", "2027-09-17", "2027-09-30"])
    @test v.tbill == tbill_rate(paper_tbill, Date(2026, 11, 25))
    @test v.sector == ["Information Technology", "ETF", "ETF", "ETF", "ETF"]
    e_aapl = paper_estimates[paper_estimates.ticker .== "AAPL", :]
    @test v.α[1] == e_aapl.α[1] && v.β[1] == e_aapl.β[1] && v.σ_ε[1] == e_aapl.σ_ε[1]
    @test v.α[5] == 0.0 && v.β[5] == 0.0 && v.σ_ε[5] == 0.0
    G = paper_estimates.σ_ε[paper_estimates.ticker .== "_market"][1]
    signals = market_signals(collect(v.history[:, 2]), G)
    @test v.g̃_M == signals.g̃_M && v.ξ == signals.ξ
    @test_throws ArgumentError splice_view(stored, paper_universe, paper_estimates, paper_tbill, ["AAPL", "NOPE"],
        paper_trades, paper_bars, paper_spy_chain)

    # The estimates mode is checked before any request -
    offline = Alpaca.AlpacaClient("http://127.0.0.1:9/v2", "http://127.0.0.1:9/v2", "TEST", "TEST")
    if _TRACK != "advanced"
        message = try paper_view(offline, _SETTINGS, "updated", ["AAPL"]); "" catch e; sprint(showerror, e) end
        @test occursin("only the Advanced track", message)
    end
    @test_throws ArgumentError paper_view(offline, load_config(joinpath(_ROOT, "config", "defaults.toml")), "frozen", ["AAPL"])
end

@testset "paper book" begin
    ledger = DataFrame(date = [Date(2026, 12, 2), Date(2026, 12, 2), Date(2026, 12, 3), Date(2026, 12, 3)],
        kind = ["distribution", "usdg reward", "dividend owed", "margin interest"], symbol = ["SGOV", "USDG", "AAPL", ""],
        amount = [175.0, 0.02, -3.0, 0.9])
    b = alpaca_book(paper_account, paper_positions, ledger, paper_universe.ticker)
    @test b.cash == 28468.25
    @test b.shares == Dict("AAPL" => 100.0, "SPY" => 50.0, "BRK.B" => 1.0)
    @test b.usdg == 10.0
    @test length(b.options) == 3
    p1 = b.options[1]; p2 = b.options[2]; p3 = b.options[3]
    @test (p1.underlying, p1.kind, p1.strike, p1.expiration, p1.contracts) == ("SPY", :put, 575.0, Date(2026, 12, 18), -1)
    @test (p2.underlying, p2.kind, p2.strike, p2.expiration, p2.contracts) == ("AAPL", :call, 360.0, Date(2026, 12, 18), -1)
    @test (p3.underlying, p3.kind, p3.strike, p3.expiration, p3.contracts) == ("BRK.B", :put, 550.0, Date(2026, 12, 18), 2)
    @test b.income ≈ 172.02 && b.interest ≈ 0.9 && b.margin_calls == 0

    # An empty ledger gives zero income and zero interest -
    for empty ∈ (DataFrame(), DataFrame(date = Date[], kind = String[], symbol = String[], amount = Float64[]))
        b0 = alpaca_book(paper_account, paper_positions, empty, paper_universe.ticker)
        @test b0.income == 0.0 && b0.interest == 0.0
    end

    # A crypto position other than USDG cannot be in the books -
    btc = Alpaca._default_handler(Alpaca.MyPositionsEndpointModel, """[{"asset_id":"00000000-0000-0000-0000-000000000000","symbol":"BTCUSD","exchange":"CRYPTO","asset_class":"crypto","qty":"0.01","side":"long"}]""")
    @test_throws ArgumentError alpaca_book(paper_account, btc, DataFrame(), paper_universe.ticker)
end

# ---------------------------------------------------------------------------------------------------------
# The sender, against a local mock of the Alpaca orders endpoint.
# ---------------------------------------------------------------------------------------------------------

@testset "send ticket" begin
    HTTP = Alpaca.HTTP
    JSON3 = Alpaca.JSON3
    template = read(joinpath(paper_fixtures, "order.json"), String)
    bodies = Dict{String,Any}[]
    seen = Set{String}()

    # The mock answers each order with the order fixture, and refuses a client_order_id it has seen, as Alpaca does -
    server = with_logger(NullLogger()) do
        HTTP.serve!("127.0.0.1", 0; listenany = true) do request
            body = JSON3.read(String(request.body), Dict{String,Any})
            push!(bodies, body)
            tag = body["client_order_id"]
            if tag ∈ seen
                return HTTP.Response(422, """{"code":40010001,"message":"client_order_id must be unique"}""")
            end
            push!(seen, tag)
            return HTTP.Response(200, replace(template, "CLIENT_ORDER_ID" => tag, "SYMBOL" => string(get(body, "symbol", ""))))
        end
    end
    try
        port = HTTP.port(server)
        client = Alpaca.AlpacaClient("http://127.0.0.1:$(port)/v2", "http://127.0.0.1:$(port)/v2", "TEST", "TEST")

        # A ticket of one stock, one cash-secured put, one spread, one USDG order, and one buy-back of the short put
        # that the books hold -
        dir = mktempdir()
        book = new_book(100_000.0); push!(book.options, OptionPosition("SPY", :put, 575.0, Date(2026, 12, 18), -1))
        quotes = quote_table(paper_quotes, paper_trades, paper_snapshots)
        orders = [Order(:stock, "SPY", :buy, 1.0, Leg[], "", "equity sleeve"),
            Order(:option, "SPY", :sell, 1.0, [Leg("SPY", :put, 575.0, Date(2026, 12, 18), :sell, 1)], "", "cash-secured put"),
            Order(:option, "AAPL", :sell, 2.0, [Leg("AAPL", :call, 355.0, Date(2026, 12, 18), :sell, 1),
                Leg("AAPL", :call, 360.0, Date(2026, 12, 18), :buy, 1)], "", "bear call spread"),
            Order(:crypto, "USDG/USD", :buy, 10.0, Leg[], "", "fixed income sleeve"),
            Order(:option, "SPY", :buy, 1.0, [Leg("SPY", :put, 575.0, Date(2026, 12, 18), :buy, 1)], "", "buy back the put")]
        (toml_path, md_path) = write_ticket(orders, Date(2026, 11, 25), dir, book, quotes)
        entries = TOML.parsefile(toml_path)["orders"]
        @test [e["intent"] for e ∈ entries[[2, 3, 5]]] == ["open", "open", "close"]
        @test occursin("\"position_intent\": \"buy_to_close\"", read(md_path, String))

        # Send without the prompt: one request for each order, with the exact fields Alpaca reads -
        sent = redirect_stdout(devnull) do
            send_ticket(client, toml_path; confirm = false)
        end
        @test nrow(sent) == 5 && all(sent.status .== "accepted")
        @test sent.tag == ["prac-20261125-0$(k)" for k ∈ 1:5]
        @test length(bodies) == 5
        stock = bodies[1]
        @test stock["symbol"] == "SPY" && stock["side"] == "buy" && stock["qty"] == "1" && stock["type"] == "limit"
        @test stock["limit_price"] == "716.89" && stock["time_in_force"] == "day" && stock["client_order_id"] == "prac-20261125-01"
        put = bodies[2]
        @test put["symbol"] == "SPY261218P00575000" && put["side"] == "sell" && put["position_intent"] == "sell_to_open"
        @test put["qty"] == "1" && put["limit_price"] == "1.11" && put["time_in_force"] == "day"
        spread = bodies[3]
        @test spread["order_class"] == "mleg" && spread["qty"] == "2" && spread["limit_price"] == "-2.84"
        @test [leg["symbol"] for leg ∈ spread["legs"]] == ["AAPL261218C00355000", "AAPL261218C00360000"]
        @test [leg["position_intent"] for leg ∈ spread["legs"]] == ["sell_to_open", "buy_to_open"]
        usdg = bodies[4]
        @test usdg["symbol"] == "USDG/USD" && usdg["qty"] == "10" && usdg["limit_price"] == "1.0"
        @test usdg["time_in_force"] == "gtc" && usdg["type"] == "limit"
        buy_back = bodies[5]
        @test buy_back["symbol"] == "SPY261218P00575000" && buy_back["side"] == "buy" && buy_back["qty"] == "1"
        @test buy_back["position_intent"] == "buy_to_close" && buy_back["limit_price"] == "1.11"

        # A second send repeats every tag, and Alpaca refuses each order without a crash -
        again = redirect_stdout(devnull) do
            send_ticket(client, toml_path; confirm = false)
        end
        @test all(again.status .== "rejected") && occursin("unique", again.message[1])

        # With the prompt, an answer other than y sends nothing -
        answers = joinpath(dir, "answers.txt")
        write(answers, "n\nno\n\nN\nx\n")
        skipped = open(answers) do io
            redirect_stdin(io) do
                redirect_stdout(devnull) do
                    send_ticket(client, toml_path; confirm = true)
                end
            end
        end
        @test all(skipped.status .== "skipped") && length(bodies) == 10

        # A spread that closes both legs: the MCP tool closes it with the position_intent of each leg, and the
        # sender closes it with one mleg order at the net mid -
        spread_book = new_book(100_000.0)
        push!(spread_book.options, OptionPosition("AAPL", :call, 355.0, Date(2026, 12, 18), -2))
        push!(spread_book.options, OptionPosition("AAPL", :call, 360.0, Date(2026, 12, 18), 2))
        closing = [Order(:option, "AAPL", :buy, 2.0, [Leg("AAPL", :call, 360.0, Date(2026, 12, 18), :sell, 1),
            Leg("AAPL", :call, 355.0, Date(2026, 12, 18), :buy, 1)], "", "close the bear call spread")]
        (close_toml, close_md) = write_ticket(closing, Date(2026, 11, 27), dir, spread_book, quotes)
        close_entry = TOML.parsefile(close_toml)["orders"][1]
        @test close_entry["intent"] == "close" && close_entry["tool"] == "submit_option_order" && close_entry["limit_price"] == 2.84
        @test occursin("\"position_intent\": \"sell_to_close\"", read(close_md, String)) && !occursin("--send", read(close_md, String))
        closed = redirect_stdout(devnull) do
            send_ticket(client, close_toml; confirm = false)
        end
        @test closed.status == ["accepted"] && length(bodies) == 11
        mleg = bodies[11]
        @test mleg["order_class"] == "mleg" && mleg["qty"] == "2" && mleg["limit_price"] == "2.84"
        @test [leg["symbol"] for leg ∈ mleg["legs"]] == ["AAPL261218C00360000", "AAPL261218C00355000"]
        @test [leg["side"] for leg ∈ mleg["legs"]] == ["sell", "buy"]
        @test [leg["position_intent"] for leg ∈ mleg["legs"]] == ["sell_to_close", "buy_to_close"]
    finally
        with_logger(NullLogger()) do
            close(server)
        end
    end
end

# ---------------------------------------------------------------------------------------------------------
# An Alpaca call that fails never shows the keys, and the client never shows them.
# ---------------------------------------------------------------------------------------------------------

# Planted fake keys. No real key is in this file -
paper_planted_key = "PLANTED_KEY_ID_7Q";
paper_planted_secret = "PLANTED_SECRET_9Z";

# A request error of HTTP.jl, which shows the request and its headers when it is printed -
paper_leaky_error = Alpaca.HTTP.RequestError(Alpaca.HTTP.Request("GET", "/v2/account",
    ["APCA-API-KEY-ID" => paper_planted_key, "APCA-API-SECRET-KEY" => paper_planted_secret]), EOFError());
function paper_throw_request_error(arguments...; options...)
    throw(paper_leaky_error);
end

# The full text Julia prints for an uncaught error of f(arguments...), with every "caused by" error in the chain -
function paper_error_text(f::Function, arguments...)::String
    text = "";
    try
        f(arguments...);
    catch
        text = sprint(Base.display_error, Base.current_exceptions());
    end
    return text;
end

# A server that reads each request and then drops the connection, as a reset part-way through a request does -
function paper_drop_connections(server)
    while isopen(server)
        socket = nothing;
        try
            socket = Sockets.accept(server);
        catch
            return nothing;
        end
        readavailable(socket);
        close(socket);
    end
    return nothing;
end

@testset "alpaca errors" begin

    # The client never shows its keys -
    shown = Alpaca.AlpacaClient("https://paper-api.alpaca.markets/v2", "https://data.alpaca.markets/v2",
        paper_planted_key, paper_planted_secret)
    for text ∈ [sprint(show, shown), repr(shown), string(shown), sprint(show, MIME"text/plain"(), shown)]
        @test occursin("paper-api.alpaca.markets", text) && !occursin(paper_planted_key, text) &&
            !occursin(paper_planted_secret, text)
    end

    # A connection that drops part-way through a request, for every function that calls Alpaca -
    (port, drop) = Sockets.listenany(Sockets.localhost, 20000)
    drop_task = @async paper_drop_connections(drop)
    try
        dropped = Alpaca.AlpacaClient("http://127.0.0.1:$(port)/v2", "http://127.0.0.1:$(port)/v2",
            paper_planted_key, paper_planted_secret)
        put = Order(:option, "SPY", :sell, 1.0, [Leg("SPY", :put, 575.0, Date(2026, 12, 18), :sell, 1)], "", "cash-secured put")
        calls = [(paper_book, (dropped, DataFrame()), "MyAccountEndpointModel"),
            (paper_view, (dropped, _SETTINGS, "fixed", ["AAPL"]), "MyStockLatestTradesEndpointModel"),
            (snap_orders, (dropped, [put], Date(2026, 11, 25)), "MyOptionContractsEndpointModel"),
            (ticket_quotes, (dropped, [Order(:stock, "SPY", :buy, 1.0, Leg[], "", "")]), "MyStockLatestQuotesEndpointModel")]
        for (f, arguments, endpoint) ∈ calls
            text = paper_error_text(f, arguments...)
            @test occursin("PaperRequestError", text) && occursin(endpoint, text)
            @test !occursin(paper_planted_secret, text) && !occursin(paper_planted_key, text) && !occursin("caused by", text)
        end

        # The sender records the failed order without the keys, and prints no key -
        dir = mktempdir()
        (toml_path, md_path) = write_ticket([Order(:stock, "SPY", :buy, 1.0, Leg[], "", "equity sleeve")],
            Date(2026, 11, 25), dir, new_book(100_000.0), quote_table(paper_quotes, paper_trades, paper_snapshots))
        printed_path = joinpath(dir, "printed.txt")
        sent = open(printed_path, "w") do io
            redirect_stdout(io) do
                send_ticket(dropped, toml_path; confirm = false)
            end
        end
        @test sent.status == ["error"] && occursin("RequestError", sent.message[1])
        @test !occursin(paper_planted_secret, sent.message[1]) && !occursin(paper_planted_secret, read(printed_path, String))
    finally
        close(drop)
    end

    # HTTP.jl shows the secret in a request error. alpaca_call keeps only the type, and throws after its try block -
    @test occursin(paper_planted_secret, sprint(showerror, paper_leaky_error))
    text = paper_error_text(alpaca_call, paper_throw_request_error, "the account (MyAccountEndpointModel)")
    @test occursin("PaperRequestError", text) && occursin("RequestError", text) && occursin("MyAccountEndpointModel", text)
    @test occursin("run the command again", text)
    @test !occursin(paper_planted_secret, text) && !occursin(paper_planted_key, text) && !occursin("caused by", text)

    # A credentials file that TOML cannot read: the parse error would show the line that holds the secret -
    saved = get(ENV, "ALPACA_CREDENTIALS", nothing)
    try
        path = joinpath(mktempdir(), "apidata.toml")
        write(path, "[Credentials]\nendpoint = \"https://paper-api.alpaca.markets/v2\"\nkey = \"$(paper_planted_key)\"\n" *
            "secret = $(paper_planted_secret)\n")
        ENV["ALPACA_CREDENTIALS"] = path
        text = paper_error_text(paper_client)
        @test occursin("PaperRequestError", text) && occursin("credentials file", text)
        @test !occursin(paper_planted_secret, text) && !occursin(paper_planted_key, text) && !occursin("caused by", text)
    finally
        if saved === nothing
            delete!(ENV, "ALPACA_CREDENTIALS")
        else
            ENV["ALPACA_CREDENTIALS"] = saved
        end
    end
end

# ---------------------------------------------------------------------------------------------------------
# paper_book and snap_orders against a mock server (the reviewer's Minors).
# ---------------------------------------------------------------------------------------------------------

@testset "mock requests" begin
    HTTP = Alpaca.HTTP
    account_text = read(joinpath(paper_fixtures, "account.json"), String)
    positions_text = read(joinpath(paper_fixtures, "positions.json"), String)
    aapl_text = read(joinpath(paper_fixtures, "aapl_contracts.json"), String)
    untradable_text = replace(replace(aapl_text, "AAPL" => "MSFT"), "\"tradable\":true" => "\"tradable\":false")
    empty_text = """{"option_contracts":[],"next_page_token":null}"""
    targets = String[]

    # The mock answers the account, the positions, and the contracts of AAPL (as recorded), MSFT (none tradable),
    # and any other underlying (none listed). A request with the key BAD_KEY gets Alpaca's 401 -
    server = with_logger(NullLogger()) do
        HTTP.serve!("127.0.0.1", 0; listenany = true) do request
            push!(targets, request.target)
            if HTTP.header(request, "APCA-API-KEY-ID") == "BAD_KEY"
                return HTTP.Response(401, """{"code":40110000,"message":"request is not authorized"}""")
            end
            path = split(request.target, "?")[1]
            if path == "/v2/account"
                return HTTP.Response(200, account_text)
            elseif path == "/v2/positions"
                return HTTP.Response(200, positions_text)
            elseif path == "/v2/options/contracts" && occursin("underlying_symbols=AAPL", request.target)
                return HTTP.Response(200, aapl_text)
            elseif path == "/v2/options/contracts" && occursin("underlying_symbols=MSFT", request.target)
                return HTTP.Response(200, untradable_text)
            elseif path == "/v2/options/contracts"
                return HTTP.Response(200, empty_text)
            end
            return HTTP.Response(404, """{"code":40410000,"message":"endpoint not found"}""")
        end
    end
    try
        url = "http://127.0.0.1:$(HTTP.port(server))/v2"
        client = Alpaca.AlpacaClient(url, url, "TEST", "TEST")

        # paper_book reads the account and the positions, and builds the same books as alpaca_book -
        book = paper_book(client, DataFrame())
        expected = alpaca_book(paper_account, paper_positions, DataFrame(), paper_universe.ticker)
        @test book.cash == expected.cash && book.shares == expected.shares && book.usdg == expected.usdg
        @test [(p.underlying, p.kind, p.strike, p.expiration, p.contracts) for p ∈ book.options] ==
            [(p.underlying, p.kind, p.strike, p.expiration, p.contracts) for p ∈ expected.options]
        @test any(t -> startswith(t, "/v2/account"), targets) && any(t -> startswith(t, "/v2/positions"), targets)

        # Alpaca's 401 becomes a short error with the status, Alpaca's message, and what to fix -
        caught = nothing
        try
            paper_book(Alpaca.AlpacaClient(url, url, "BAD_KEY", "BAD_SECRET"), DataFrame())
        catch e
            caught = e
        end
        @test caught isa PaperRequestError && caught.status == 401
        @test occursin("401", caught.msg) && occursin("not authorized", caught.msg) && occursin("credentials file", caught.msg)
        @test !occursin("BAD_SECRET", caught.msg)

        # snap_orders: a stock order stays, a holiday leg snaps, and a listed spread stays. A structure whose legs
        # snap onto one contract or onto two expirations is left out, and so is an order on a chain with no tradable
        # contract or no contract at all. Each order left out gets a note, and the run goes on -
        d18 = Date(2026, 12, 18)
        d24 = Date(2026, 12, 24)
        stock = Order(:stock, "SPY", :buy, 1.0, Leg[], "", "equity sleeve")
        holiday_put = Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :put, 352.5, Date(2026, 12, 25), :sell, 1)], "", "cash-secured put")
        one_contract = Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :call, 351.0, d24, :sell, 1),
            Leg("AAPL", :call, 352.0, d24, :buy, 1)], "", "narrow call spread")
        two_expirations = Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :put, 350.0, d18, :sell, 1),
            Leg("AAPL", :put, 345.0, Date(2026, 12, 31), :buy, 1)], "", "put spread")
        untradable = Order(:option, "MSFT", :sell, 1.0, [Leg("MSFT", :call, 355.0, d18, :sell, 1)], "", "covered call")
        unlisted = Order(:option, "KO", :sell, 1.0, [Leg("KO", :put, 60.0, d18, :sell, 1)], "", "cash-secured put")
        spread = Order(:option, "AAPL", :sell, 1.0, [Leg("AAPL", :call, 355.0, d18, :sell, 1),
            Leg("AAPL", :call, 360.0, d18, :buy, 1)], "", "bear call spread")
        (snapped, notes) = snap_orders(client, [stock, holiday_put, one_contract, two_expirations, untradable, unlisted, spread],
            Date(2026, 11, 25))
        @test [o.reason for o ∈ snapped] == ["equity sleeve", "cash-secured put", "bear call spread"]
        @test snapped[1] == stock && snapped[3].legs == spread.legs
        @test snapped[2].legs[1].strike == 350.0 && snapped[2].legs[1].expiration == d24
        @test length(notes) == 5
        @test occursin("352.5", notes[1]) && occursin("2026-12-24", notes[1])
        @test any(n -> occursin("narrow call spread", n) && occursin("AAPL261224C00350000", n), notes)
        @test any(n -> occursin("put spread", n) && occursin("2026-12-18", n) && occursin("2026-12-31", n), notes)
        @test any(n -> occursin("MSFT", n) && occursin("tradable", n), notes)
        @test any(n -> occursin("KO", n) && occursin("cash-secured put", n), notes)
        @test any(t -> occursin("underlying_symbols=AAPL", t) && occursin("type=put", t), targets)
    finally
        with_logger(NullLogger()) do
            close(server)
        end
    end
end
