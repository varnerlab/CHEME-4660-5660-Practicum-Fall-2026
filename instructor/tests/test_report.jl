# Tests of the fund report (src/Svg.jl and src/Report.jl): the charts are well-formed SVG, and the report is one
# self-contained HTML file with the five gates and one chart per backtest, stress test, and paper test.
#
# The results come from the hand-built fixture in fixtures/report_results.jl, in the shapes that backtest,
# benchmarks_real, stress, and gates return. The paper log is written in the format of src/Paper.jl. The XML checks
# use the strict parser of Python's standard library.
using DataFrames, Dates

include(joinpath(@__DIR__, "fixtures", "report_results.jl"))
include(joinpath(_ROOT, "test", "paper_log_checks.jl"))

# Is the text well-formed XML? The report and its charts must pass the strict parser of Python's standard library -
function report_parses_as_xml(text::String)::Bool
    path = joinpath(mktempdir(), "check.xml")
    write(path, text)
    code = "import sys, xml.etree.ElementTree as ET; ET.parse(sys.argv[1])"
    return success(pipeline(`python3 -I -c $code $path`; stderr = devnull))
end

# The five gate names, with the comparison of the Standard track -
report_gate_names = ["Median Sharpe", "Median maximum drawdown", "Failure rate", "Median terminal wealth versus 60/40",
    "CVaR of the loss"]

@testset "svg_lines" begin
    series = [[100_000.0, 101_500.0, 99_800.0, 104_250.0], [100_000.0, 100_900.0, 101_200.0, 102_000.0]]
    svg = svg_lines(series, ["fund_a", "SPY"], ["#2a78d6", "var(--s2, #eb6834)"]; title = "Wealth of A & B <test>",
        ylabel = "Wealth (USD)")
    @test startswith(svg, "<svg")
    @test count("<svg", svg) == 1
    @test report_parses_as_xml(svg)
    @test occursin("Wealth of A &amp; B &lt;test&gt;", svg)

    # A date axis, and a chart of one point -
    dates = [Date(2025, 1, 2), Date(2025, 1, 3), Date(2025, 1, 6), Date(2025, 1, 7)]
    @test report_parses_as_xml(svg_lines(series, ["fund_a", "SPY"], ["#2a78d6", "#eb6834"]; title = "Dated",
        ylabel = "Wealth (USD)", dates = dates))
    @test report_parses_as_xml(svg_lines([[100_000.0]], ["fund_a"], ["#2a78d6"]; title = "One day",
        ylabel = "Wealth (USD)"))

    # A NaN breaks the line instead of breaking the file -
    @test report_parses_as_xml(svg_lines([[1.0, NaN, 3.0]], ["x"], ["#2a78d6"]; title = "Gap", ylabel = "USD"))

    # Lists of different lengths are refused -
    @test_throws ArgumentError svg_lines([[1.0, 2.0]], ["a", "b"], ["#000000"]; title = "x", ylabel = "y")
    @test_throws ArgumentError svg_lines([[1.0, 2.0], [1.0]], ["a", "b"], ["#000000", "#111111"]; title = "x",
        ylabel = "y")
    @test_throws ArgumentError svg_lines([[1.0, 2.0]], ["a"], ["#000000"]; title = "x", ylabel = "y",
        dates = [Date(2025, 1, 2)])
end

@testset "nice_ticks" begin
    # A round step that ends the axis closer to the values replaces the first round step: 10,000 ends at 50,000, and
    # 20,000 would end at 60,000 -
    @test nice_ticks(-15799.0, 45619.0, 5) == [-20000.0, -10000.0, 0.0, 10000.0, 20000.0, 30000.0, 40000.0, 50000.0]
    # A step that spans the same keeps the first round step -
    @test nice_ticks(-17159.0, 37645.0, 5) == [-20000.0, 0.0, 20000.0, 40000.0]
    @test nice_ticks(0.0, 1.0, 5) ≈ [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]
    # The ticks cover the range -
    ticks = nice_ticks(90000.0, 135000.0, 5)
    @test ticks[1] <= 90000.0 && ticks[end] >= 135000.0
end

@testset "svg_fan" begin
    dir = mktempdir()
    results = report_results(joinpath(dir, "paper"))
    percentiles = results.funds[1].stress.percentiles
    svg = svg_fan(percentiles; title = "Stress test of fund_a")
    @test startswith(svg, "<svg")
    @test report_parses_as_xml(svg)
    @test report_parses_as_xml(svg_fan(percentiles; title = "With the start", reference = 100_000.0))

    # The columns must match the percentile levels, and every value must be a number -
    @test_throws ArgumentError svg_fan(zeros(10, 4); title = "x")
    with_nan = copy(percentiles)
    with_nan[10, 3] = NaN
    @test_throws ArgumentError svg_fan(with_nan; title = "x")

    # An overlay draws SPY as a solid median and two dotted lines, with its own legend entries and its median in the
    # readout. It must have the size of the percentiles -
    spy = results.funds[1].stress.spy_percentiles
    with_spy = svg_fan(percentiles; title = "With SPY", overlay = spy, overlay_label = "SPY")
    @test report_parses_as_xml(with_spy)
    @test occursin(">SPY median<", with_spy) && occursin(">SPY 25th to 75th percentile<", with_spy)
    @test count("stroke-dasharray=\"2 3\"", with_spy) == 3
    @test occursin("; SPY median ", with_spy)
    @test !occursin("SPY", svg)
    @test_throws ArgumentError svg_fan(percentiles; title = "x", overlay = spy[1:(end - 1), :], overlay_label = "SPY")

    # The y axis covers the lines of the overlay that the chart draws, not its 5th and 95th percentiles. So an overlay
    # with far outer columns draws the same chart as one with outer columns on its dotted lines -
    narrow = copy(spy)
    narrow[:, 1] = spy[:, 2]
    narrow[:, 5] = spy[:, 4]
    wide = copy(spy)
    wide[:, 1] = spy[:, 2] .- 1.0e6
    wide[:, 5] = spy[:, 4] .+ 1.0e6
    @test svg_fan(percentiles; title = "x", overlay = wide, overlay_label = "SPY") ==
        svg_fan(percentiles; title = "x", overlay = narrow, overlay_label = "SPY")
end

@testset "count_text and exact_text" begin
    @test count_text(1, "note", "notes") == "1 note"
    @test count_text(0, "note", "notes") == "0 notes"
    @test count_text(2, "order is", "orders are") == "2 orders are"
    @test exact_text(398.0, 0, 6) == "398"
    @test exact_text(1500.25, 0, 6) == "1,500.25"
    @test exact_text(812.5, 0, 6) == "812.5"
    @test exact_text(0.9998, 2, 4) == "0.9998"
    @test exact_text(342.1, 2, 4) == "342.10"
    @test exact_text(141.0612345, 2, 4) == "141.0612"
end

@testset "write_report" begin
    dir = mktempdir()
    results = report_results(joinpath(dir, "paper"))
    path = joinpath(dir, "results", "FundReport.html")
    @test write_report(path, results) == path
    @test isfile(path)
    html = read(path, String)

    # One file with no outside resource. Plain hyperlinks are allowed -
    @test !occursin("src=\"http", html)
    @test !occursin(r"<link[^>]*http"i, html)
    @test !occursin("<script src=", html)
    @test !occursin("@import", html)
    @test !occursin("url(", html)

    # The five gates, one chart per backtest and stress test of each fund and one for the paper test -
    for name ∈ report_gate_names
        @test occursin(name, html)
    end
    @test count("<svg", html) == 5

    # The report and every chart are well-formed, so that an unescaped note cannot break the page -
    @test report_parses_as_xml(html)
    @test occursin("150 (&lt; 200)", html)

    # Light and dark mode, and print -
    @test occursin("prefers-color-scheme: dark", html)
    @test occursin("@media print", html)

    # The cover names both funds, the track, and the deployed fund -
    @test occursin("fund_a", html) && occursin("fund_b", html)
    @test occursin("Standard track", html)
    @test occursin("Deployed", html)

    # Each section that the fixture needs: fund_b borrows, so the margin calls show, and both funds trade options -
    for id ∈ ["backtest", "stress", "margin", "options", "paper", "settings"]
        @test occursin("<section id=\"$(id)\">", html)
    end
    @test occursin("Black–Scholes formula", html)
    @test !occursin("not in the archive", html) && !occursin("Contract quotes", html)
    @test occursin("No option of fund_a reached its expiration in the backtest.", html)
    @test occursin("Equal weight puts the same dollar amount in each stock of the fund's <code>tickers</code> setting",
        html)

    # One table holds the backtest measures of both funds, so each measure has one row. The backtest table and the
    # stress table each give the NPV of SPY on the last day, and T-bills, at zero, gets no row -
    @test count("Maximum drawdown (share of the peak wealth)", html) == 1
    @test count("NPV of SPY on the last day", html) == 2
    @test !occursin("NPV of T-bills", html)

    # The NPV of fund_a on the last day of the backtest discounts its wealth with the T-bills benchmark -
    entry_a = results.funds[1]
    w0 = Float64(results.settings.start_capital)
    tbills = entry_a.benchmarks["T-bills"]
    backtest_npv = Float64(entry_a.backtest.records[end].equity) * w0 / Float64(tbills[end]) - w0
    spy_npv = Float64(entry_a.benchmarks["SPY"][end]) * w0 / Float64(tbills[end]) - w0
    @test occursin("NPV on the last day</td><td class=\"num\">" * money_text(backtest_npv, 0), html)
    @test occursin("NPV of SPY on the last day</td><td class=\"num\">" * money_text(spy_npv, 0), html)

    # The paper test counts the 8 ticket orders and leaves out the order without a practicum tag (KO) -
    @test occursin("The tickets hold 8 orders: 3 filled in full, 2 filled in part, 2 not filled, and 1 not placed. " *
        "The table leaves out 1 order in the account without a practicum tag, such as an order placed before the " *
        "paper test.", html)
    @test !occursin(">KO<", html)
    @test count("<span class=\"pill warn\">! Partly filled</span>", html) == 2
    @test occursin("<span class=\"pill bad\">✗ Not filled (expired)</span>", html)
    @test occursin("<span class=\"pill bad\">✗ Not filled (canceled)</span>", html)
    @test occursin("<span class=\"pill bad\">✗ Not placed</span>", html)
    @test !occursin("Not matched", html)
    @test count("<span class=\"pill good\">✓ Filled</span>", html) == 3
    @test occursin("14.62", html)

    # A fractional USDG order shows its quantities, its limit, and its average fill with the decimals they need -
    @test occursin(">1,500.25<", html)
    @test occursin(">812.5<", html)
    @test occursin(">0.9998<", html)
    @test occursin(">0.9997<", html)

    # The stress table gives the median NPV of the fund on the last day. 60/40 is the comparison fund of both funds, so
    # its row holds the median NPV of comparison_terminal, not of the 60/40 benchmark, and the table has no separate
    # comparison row -
    stress_a = results.funds[1].stress
    last_discount = stress_a.discount[end]
    @test occursin("<td>NPV on the last day</td><td class=\"num\">" * money_text(median(stress_a.npv), 0), html)
    @test occursin("NPV of 60/40 on the last day (the comparison fund of the fourth gate)</td><td class=\"num\">" *
        money_text(median(stress_a.comparison_terminal) * last_discount - w0, 0), html)
    @test !occursin(money_text(median(stress_a.benchmarks["60/40"]) * last_discount - w0, 0), html)
    @test !occursin("NPV of the comparison fund of the fourth gate", html)
    @test count("The SPY benchmark buys the S&amp;P 500 ETF on the first day and holds it.", html) == 2

    # The fund settings: one row per setting, and a label on each setting that differs -
    @test occursin("<code>equity</code> <span class=\"pill neutral\">· Differs</span>", html)
    @test occursin("<code>&quot;utility_basket&quot;</code>", html)
    @test occursin("<code>basket_per_sector</code>", html)
    @test !occursin("<code>put_kind</code>", html)
    @test occursin("<code>design</code></td>", html)

    # A count takes the plural for two -
    @test occursin("The backtest of fund_a recorded 2 notes:", html)

    # Growth rates, never the other name -
    @test !occursin("log return", lowercase(html))
end

@testset "write_report with missing results" begin
    dir = mktempdir()
    results = report_results(joinpath(dir, "paper"); partial = true)
    path = joinpath(dir, "FundReport.html")
    write_report(path, results)
    html = read(path, String)

    # Two backtest charts and one fan; fund_b has no stress test, and there is no paper log -
    @test count("<svg", html) == 3
    @test occursin("<code>julia --project=. --startup-file=no run.jl stress</code>", html)
    @test occursin("<code>julia --project=. --startup-file=no run.jl paper</code>", html)
    @test report_parses_as_xml(html)
end

@testset "write_report with bad inputs" begin
    dir = mktempdir()
    results = report_results(joinpath(dir, "paper"))
    entry_a = results.funds[1]
    entry_b = results.funds[2]

    # fund_a: a percentile that is not a number, an SPY benchmark one day short, and one note -
    percentiles = copy(entry_a.stress.percentiles)
    percentiles[10, 3] = NaN
    benchmarks = copy(entry_a.benchmarks)
    benchmarks["SPY"] = benchmarks["SPY"][1:(end - 1)]
    backtest_a = merge(entry_a.backtest, (notes = entry_a.backtest.notes[1:1],))
    entry_a = merge(entry_a, (stress = merge(entry_a.stress, (percentiles = percentiles,)), benchmarks = benchmarks,
        backtest = backtest_a))

    # fund_b: stress results with an empty list of margin calls -
    entry_b = merge(entry_b, (stress = merge(entry_b.stress, (margin_calls = Int[],)),))
    path = joinpath(dir, "FundReport.html")
    write_report(path, merge(results, (funds = [entry_a, entry_b],)))
    html = read(path, String)
    @test report_parses_as_xml(html)

    # Each bad input leaves out its chart, series, or columns with one plain line, and the rest of the report stays -
    @test count("<svg", html) == 4
    @test occursin("The percentile table of the wealth of fund_a holds a value that is not a number, so the report " *
        "leaves out the fan chart.", html)
    days = length(entry_a.backtest.records)
    @test occursin("The benchmark SPY of fund_a holds $(days - 1) daily values for the $(days) days of the backtest, " *
        "so the chart and the table leave it out.", html)
    @test occursin("NPV of SPY on the last day</td><td class=\"num\">none</td>", html)
    @test occursin("The stress results of fund_b hold no count of margin calls per path, so the table leaves the " *
        "stress columns of fund_b blank.", html)

    # A count takes the singular for one -
    @test occursin("The backtest of fund_a recorded 1 note:", html)
end

@testset "notes, sections, and settings" begin
    # The notes of the options that ended at their expiration leave the list, and the option section counts them -
    @test is_settlement_note("2025-01-31: the short SMCI call with strike 37.0 (contracts: -3) expired worthless.")
    @test is_settlement_note("2025-02-28: the short SMCI call with strike 32.0 (contracts: -3) was called away, so " *
        "the fund delivered 300 shares at the strike.")
    @test is_settlement_note("2025-01-31: the long SMCI put with strike 29.0 (contracts: 3) settled in cash at its " *
        "intrinsic value of USD 0.48 a share, a cash flow of USD 144.0.")
    @test !is_settlement_note("2025-03-03: dropped the order \"collar\" on SMCI: the fund holds no shares.")
    @test run_notes_html("The backtest of fund_a", ["2025-01-31: the long SMCI put with strike 29.0 (contracts: 3) " *
        "expired worthless."]) == ""
    @test occursin("recorded 1 note:", run_notes_html("The backtest of fund_a", ["error: 2025-01-02: stopped.",
        "2025-01-31: the long SMCI put with strike 29.0 (contracts: 3) expired worthless."]))

    # The margin calls show only when a fund borrows or has a margin call, and the option trades only when a fund
    # trades options -
    results = report_results(joinpath(mktempdir(), "paper"))
    entry_a = results.funds[1]
    @test shows_margin(results)
    @test !shows_margin(merge(results, (funds = [entry_a],)))
    @test shows_options(results)
    stock_trades = entry_a.backtest.trades[string.(entry_a.backtest.trades.asset) .!= "option", :]
    no_options = merge(entry_a, (backtest = merge(entry_a.backtest, (trades = stock_trades,)),))
    @test !shows_options(merge(results, (funds = [no_options],)))
    html = options_html(merge(results, (funds = [no_options],)))
    @test html == ""

    # The option trades name each way that an option ended, with its count -
    settled = merge(entry_a, (backtest = merge(entry_a.backtest, (notes = ["2025-01-31: the long SMCI put with " *
        "strike 29.0 (contracts: 3) expired worthless.", "2025-02-28: the short SMCI call with strike 32.0 " *
        "(contracts: -3) was called away, so the fund delivered 300 shares at the strike."],)),))
    @test occursin("At their expiration, 1 option expired worthless, and 1 call was called away.",
        option_summary_html(settled))

    # A changed order that does not match its ticket order gets the Not matched label and its sentence -
    fills = copy(results.paper.fills)
    fills.matched[1] = false
    html = paper_html(merge(results, (paper = merge(results.paper, (fills = fills,)),)))
    @test count("Not matched", html) == 2
    @test occursin("An order marked Not matched does not count toward its ticket order, because its symbol, side, or " *
        "quantity differs from that order, or its fill would go past the ticket's quantity.", html)

    # A value that rounds to its limit gets more decimals -
    @test gate_precise_text("Median Sharpe", 0.2993) == "0.2993"
    @test gate_precise_text("CVaR of the loss", 0.20004) == "20.004%"

    # The values of the settings read as config/funds.toml writes them, and an Expert fund lists its expert_settings -
    @test setting_text(["SMCI", "INTC"]) == "[\"SMCI\", \"INTC\"]"
    @test setting_text(String[]) == "[]"
    @test setting_text(0.1) == "0.1"
    @test setting_text(Dict{String,Any}("b" => 2, "a" => "x")) == "{a = \"x\", b = 2}"
    expert = merge(entry_a.fund, (design = "expert", expert_settings = Dict{String,Any}("weights" => [0.6, 0.4])))
    values = fund_settings(expert)
    @test sort(collect(keys(values))) == ["design", "expert_settings.weights"]
    @test values["expert_settings.weights"] == "[0.6, 0.4]"

    # The paper section counts tickets, one per row of books.csv, and the trading days they cover -
    paper = paper_html(results)
    @test occursin("<p class=\"tile-label\">Tickets</p><p class=\"tile-value\">6</p>", paper)
    @test occursin("on 6 trading days, at least the 5 that the paper test needs", paper)
    @test occursin("Wealth at the last ticket", paper) && !occursin("run</p>", paper)
    @test occursin("<p class=\"ticket-name\"><code>ticket-2026-11-30</code></p>", paper)
    @test results.paper.tickets.ticket[1] == "ticket-2026-11-30"
    @test results.paper.tickets.symbol[4] == "AAPL261231C00360000" && results.paper.tickets.ordered[4] == 1.0

    # The log of an earlier release has no times: the tiles show the trading days, and the captions only the file -
    @test occursin("<p class=\"tile-note\">2026-11-30</p>", paper) && results.paper.tickets.written[1] == ""

    # A log of this release shows the time each ticket was written and the time of each fill -
    timed_books = copy(results.paper.books)
    timed_books.written = ["2026-11-30 10:42:13", "", "", "", "", "2026-12-07 10:05:00"]
    timed_tickets = copy(results.paper.tickets)
    timed_tickets.written .= "2026-11-30 10:42:13"
    timed_fills = copy(results.paper.fills)
    timed_fills.received = fill("2026-11-30 10:43:00", nrow(timed_fills))
    timed_fills.filled_at = vcat(["2026-11-30 10:43:02"], fill("", nrow(timed_fills) - 1))
    timed = paper_html(merge(results, (paper = merge(results.paper, (books = timed_books, tickets = timed_tickets,
        fills = timed_fills)),)))
    @test occursin("<p class=\"ticket-name\"><code>ticket-2026-11-30</code>, written 2026-11-30 10:42:13 ET</p>", timed)
    @test occursin("<th>Filled at (ET)</th>", timed) && occursin("2026-11-30 10:43:02", timed)
    @test occursin("<p class=\"tile-note\">2026-11-30 10:42:13 ET</p>", timed)
    @test occursin("<p class=\"tile-note\">2026-12-07 10:05:00 ET, up ", timed)

    # A second ticket whose fills are not recorded yet: an order replaced by the AI assistant, its replacement, an
    # order skipped at the prompt, and an order with no row in sent.csv. Each ticket gets its own table -
    dir = mktempdir()
    log = report_paper(joinpath(dir, "paper"))
    day = Date(2026, 12, 7)
    second = Dict{String,Any}("date" => day, "number" => 1, "notes" => String[], "orders" => [
        Dict{String,Any}("tag" => "prac-20261207-01", "asset" => "stock", "symbol" => "AAPL", "side" => "buy",
            "qty" => 5, "type" => "limit", "limit_price" => 340.0, "time_in_force" => "day", "tool" => "submit_order",
            "reason" => "equity sleeve"),
        Dict{String,Any}("tag" => "prac-20261207-02", "asset" => "stock", "symbol" => "XOM", "side" => "sell",
            "qty" => 3, "type" => "limit", "limit_price" => 110.0, "time_in_force" => "day", "tool" => "submit_order",
            "reason" => "equity sleeve"),
        Dict{String,Any}("tag" => "prac-20261207-03", "asset" => "stock", "symbol" => "TLT", "side" => "buy",
            "qty" => 2, "type" => "limit", "limit_price" => 86.0, "time_in_force" => "day", "tool" => "submit_order",
            "reason" => "fixed income sleeve")])
    open(joinpath(dir, "paper", "ticket-2026-12-07.toml"), "w") do io
        TOML.print(io, second; sorted = true)
    end
    write(joinpath(dir, "paper", "sent.csv"), "date,time,tag,symbol,side,qty,type,limit_price,route,status,message\n" *
        "2026-12-07,10:01:00,prac-20261207-01,AAPL,buy,5,limit,340.0,assistant,sent,pending_new\n" *
        "2026-12-07,10:05:00,prac-20261207-01-1,AAPL,buy,5,market,,assistant,sent,pending_new\n" *
        "2026-12-07,10:01:00,prac-20261207-02,XOM,sell,3,limit,110.0,paper,skipped,\n")
    pending = paper_html(merge(results, (paper = read_paper_log(joinpath(dir, "paper")),)))
    @test occursin("The tickets hold 11 orders: 3 filled in full, 2 filled in part, 2 not filled, 1 not placed, and 3 " *
        "not recorded yet. The paper command records the fill of an order the next time you run it.", pending)
    @test count("<p class=\"ticket-name\">", pending) == 2
    later = split(pending, "<code>ticket-2026-12-07</code>")[2]
    row_of(tag) = split(split(later, "<code>$(tag)</code>")[2], "</tr>")[1]
    @test occursin("Replaced", row_of("prac-20261207-01")) && occursin("340.00", row_of("prac-20261207-01"))
    @test occursin("Sent, fill not recorded yet", row_of("prac-20261207-01-1")) && occursin("market", row_of("prac-20261207-01-1"))
    @test occursin("Not sent (skipped)", row_of("prac-20261207-02"))
    @test occursin("Fill not recorded yet", row_of("prac-20261207-03")) && occursin("86.00", row_of("prac-20261207-03"))

    # The stress fan draws the NPV: zero on day 0, and the median NPV of the paths on the last day -
    npv = npv_percentiles(entry_a.stress, 100_000.0)
    @test size(npv) == size(entry_a.stress.percentiles)
    @test all(abs.(npv[1, :]) .< 1e-6)
    @test npv[end, 3] ≈ median(entry_a.stress.npv) rtol = 1e-9
    fan = fan_html(entry_a, results.settings)
    @test occursin("NPV of fund_a across the paths", fan) && occursin("Cash at the T-bill rate: NPV 0", fan)

    # The fan draws SPY on the same paths. Its NPV is zero on day 0 -
    spy_npv = npv_percentiles(entry_a.stress, 100_000.0; spy = true)
    @test size(spy_npv) == size(entry_a.stress.spy_percentiles)
    @test all(abs.(spy_npv[1, :]) .< 1e-6)
    @test occursin(">SPY median<", fan)
    without_spy = (terminal = entry_a.stress.terminal, npv = entry_a.stress.npv,
        percentiles = entry_a.stress.percentiles, discount = entry_a.stress.discount)
    @test size(npv_percentiles(without_spy, 100_000.0; spy = true), 1) == 0
    fan_without_spy = fan_html(merge(entry_a, (stress = without_spy,)), results.settings)
    @test occursin("NPV of fund_a across the paths", fan_without_spy) && !occursin("SPY", fan_without_spy)

    # Stress results of an earlier release hold no discount, so the report names the command that makes them again -
    old_stress = (terminal = entry_a.stress.terminal, npv = entry_a.stress.npv,
        percentiles = entry_a.stress.percentiles)
    @test size(npv_percentiles(old_stress, 100_000.0), 1) == 0
    old_fan = fan_html(merge(entry_a, (stress = old_stress,)), results.settings)
    @test occursin("come from an earlier release of the practicum, so the report leaves out the fan chart. Run " *
        "<code>julia --project=. --startup-file=no run.jl stress</code> to make them again.", old_fan)

    # The backtest charts draw the NPV, with T-bills at zero on every day. Without T-bills, the chart is left out -
    backtest = backtest_html(results)
    @test occursin("NPV of fund_a and the benchmarks", backtest) && occursin("NPV at the close (USD)", backtest)
    readout = split(split(backtest, "<g class=\"chart-hover\"><title>")[end], "</title>")[1]
    @test occursin("T-bills 0;", readout)
    no_tbills = copy(entry_a.benchmarks)
    delete!(no_tbills, "T-bills")
    without = backtest_html(merge(results, (funds = [merge(entry_a, (benchmarks = no_tbills,)), results.funds[2]],)))
    @test occursin("The backtest of fund_a has no T-bills benchmark with one value for each day, so the report " *
        "leaves out its chart and its NPV.", without)
    @test occursin("<td>NPV on the last day</td><td class=\"num\">none</td>", without)
    @test count("<figure class=\"chart\">", without) == 1
end

@testset "read_paper_log" begin
    # A folder without runs has no paper log -
    @test isnothing(read_paper_log(mktempdir()))

    # The fixture's log: six runs, nine fills, one ledger row, and the limit prices of the ticket -
    dir = joinpath(mktempdir(), "paper")
    log = report_paper(dir)
    @test nrow(log.books) == 6
    @test nrow(log.fills) == 9
    @test nrow(log.ledger) == 1
    @test nrow(log.sent) == 0
    @test nrow(log.tickets) == 8
    @test log.tickets.limit_price[log.tickets.tag .== "prac-20261130-04"] == [4.35]
    @test log.tickets.limit_price[log.tickets.tag .== "prac-20261130-06"] == [0.9998]

    # Every matched fill of the fixture's log is an order of its ticket, so the checker's paper check passes -
    @test check_paper_fills(dir)
end
