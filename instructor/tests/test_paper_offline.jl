# Offline tests of the paper mode, part 1 (src/Paper.jl and market_signals in src/Estimates.jl): OCC symbols, snapping
# a leg to the listed chain, the paper market view, the book read from Alpaca, the ticket, and the REST sender.
#
# The tests need no network and no credentials. The market-data fixtures in fixtures/ are Alpaca's response bodies,
# recorded with fixtures/record_market_data.jl on 2026-11-25 at 19:25 UTC. The account, position, and order fixtures
# are hand-written in Alpaca's format. Every identifier in a fixture is zeros. Each fixture becomes the same DataFrame
# that api returns, through Alpaca.jl's own response handler. The sender posts to a local mock server, so the tests
# check the exact request bodies that Alpaca would receive.
import Alpaca, VLQuantitativeFinancePackage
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
# The brief's tests.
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
    # The brief's case: the leg asks for 252.5, and the chain lists 250 and 255 (a hand-written chain) -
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
    (toml_path, md_path) = write_ticket(orders, Date(2026, 11, 25), dir, book, quotes)
    @test basename(toml_path) == "ticket-2026-11-25.toml" && basename(md_path) == "ticket-2026-11-25.md"
    @test isfile(toml_path) && isfile(md_path)
    ticket = TOML.parsefile(toml_path)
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
# Ruling 1: a second ticket on the same date continues the day's tags.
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
# Ruling 2: whole shares. A buy is floored, a sale of the whole position sells all of it, and a 0 is dropped.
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
# Ruling 5: limit prices and time in force.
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

    # The books are short the AAPL 360 call, so a spread that buys it would close one leg and open the other.
    # Alpaca sends the legs of one order all to open or all to close, so the ticket leaves the order out, with a note -
    short_book = alpaca_book(paper_account, paper_positions, DataFrame(), paper_universe.ticker)
    @test leg_intent(long_call, short_book) == "close" && leg_intent(short_call, short_book) == "open"
    @test leg_intent(Leg("SPY", :put, 575.0, Date(2026, 12, 18), :sell, 1), short_book) == "open"   # adds to the short
    (toml_path, md_path) = write_ticket(orders[3:3], Date(2026, 11, 25), mktempdir(), short_book, quotes)
    @test isempty(get(TOML.parsefile(toml_path), "orders", []))
    @test occursin("bear call spread", read(md_path, String))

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
    @test v.expirations == sort(unique(paper_spy_chain.expiration_date)) && v.expirations[1] >= v.date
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
    message = try paper_view(offline, load_config(joinpath(_ROOT, "config", "defaults.toml")), "updated", ["AAPL"]); "" catch e; sprint(showerror, e) end
    @test occursin("not supported in the paper view yet", message)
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
        @test occursin("closes", read(md_path, String))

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

        # A spread that closes both legs has no MCP tool, and the sender closes it with one mleg order at the net mid -
        spread_book = new_book(100_000.0)
        push!(spread_book.options, OptionPosition("AAPL", :call, 355.0, Date(2026, 12, 18), -2))
        push!(spread_book.options, OptionPosition("AAPL", :call, 360.0, Date(2026, 12, 18), 2))
        closing = [Order(:option, "AAPL", :buy, 2.0, [Leg("AAPL", :call, 360.0, Date(2026, 12, 18), :sell, 1),
            Leg("AAPL", :call, 355.0, Date(2026, 12, 18), :buy, 1)], "", "close the bear call spread")]
        (close_toml, close_md) = write_ticket(closing, Date(2026, 11, 27), dir, spread_book, quotes)
        close_entry = TOML.parsefile(close_toml)["orders"][1]
        @test close_entry["intent"] == "close" && close_entry["tool"] == "none" && close_entry["limit_price"] == 2.84
        @test occursin("--send", read(close_md, String)) && !occursin("```json", read(close_md, String))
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
